// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Environment shaders (renderer-spec section 6): the stage, floor and props of a Tilt Brush
// environment, its gradient sky and its dust motes.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Support/GlTFShaders/Generators/EnvironmentDiffuse(LightMap)-*-v1.0-fragment.glsl   fs_env
//   Support/GlTFShaders/include/SurfaceShader.glsl                                     envSurfaceDiffuse, envShLight
//   Support/GlTFShaders/include/Fog.glsl                                               envFog
//   Assets/Shaders/LinearGradient.shader                                               fs_env_sky
//   Assets/Shaders/ParticleDustBokeh.shader                                            vs/fs_env_dust
//
// The glTF export shaders are what the project owner asked for (renderer-spec 6.1); in-app Unity used
// "TiltBrush/Standard (Specular setup)" with baked light, so the look is close but not identical.
// Specular is zero there (`specColor = 0, gloss = 0`), so surfaces are Disney diffuse + one SH light.
//
// Space and colour: meshes arrive already placed in TB room space (Unity left-handed, decimetres,
// Tools/import_content.py), the same space the strokes use. Colour is gamma space throughout (ADR 0006):
// textures are sampled raw, lighting and fog act on gamma values.
//
// Bindings (the engine binds frame, view and draw params once per scene encoder):
//   PLBindVertices  device const uchar*   mesh vertices, 44 bytes each (PLEnvVertex)
//   PLBindFrame     PLFrameUniforms       lights, ambient, fog, time
//   PLBindView      PLViewUniforms[2]
//   PLBindMaterial  EnvMaterial | EnvSky | EnvDust   (setVertexBytes / setFragmentBytes per draw)
//   PLBindDraw      PLDrawParams
// Each constant block below is made only of float4s so its Swift mirror has an unambiguous layout
// (EnvironmentRenderer.swift: EnvMaterialUniforms, EnvSkyUniforms, EnvDustUniforms).

#include <metal_stdlib>
#include "../../PlumeShaderTypes/include/PlumeShaderTypes.h"
using namespace metal;

// Declared once even when the runtime-compile fallback concatenates every .metal file into one
// translation unit (a second declaration would reuse function-constant index 14).
#ifndef PL_FC_AMPLIFIED_DECLARED
#define PL_FC_AMPLIFIED_DECLARED
constant bool FC_AMPLIFIED [[function_constant(PLFCAmplified)]];
#endif

// Depth the sky is drawn at. Reverse-Z: larger = nearer, 0 = infinitely far, which the compositor
// clips. The farthest environment geometry is about 100 m away (depth near/100: 1e-3 at near 0.1 m,
// 5e-4 at 0.05 m), and star particles reach 75 m. The sky sits behind all of it, at about 500 m, but
// well away from 0 so the compositor's far-plane clip never takes it.
constant float kEnvSkyDepth = 2e-4;
constant float kEnvLn2 = 0.69314718;

// ---------------------------------------------------------------------------------------------
// Constant blocks (all float4, mirrored in Swift)
// ---------------------------------------------------------------------------------------------
struct EnvMaterial {
  float4 color;      // _Color (u_BaseColorFactor)
  float4 uvAdjust;   // scale xy, offset zw (u_UvAdjust)
  float4 params;     // x kind: 0 diffuse, 1 diffuse x lightmap, 2 flat colour, 3 emissive; y fog (1 = on); z fade 0...1
  float4 spec;       // rgb specular colour, a gloss: carried for the Standard upgrade, unused by the glTF port
};

struct EnvSky {
  float4 colorA;     // LinearGradient _ColorA
  float4 colorB;     // _ColorB
  float4 direction;  // xyz gradient direction (TB room), w fade 0...1
};

struct EnvPanoSky {
  float4 tint;       // rgb: _Tint * _Exposure (Skybox.shader), w fade 0...1
};

struct EnvDust {
  float4 center;     // xyz centre of the emission box (TB room dm), w start lifetime (s)
  float4 box;        // xyz box size (dm), w particle count
  float4 look;       // x particle size (dm), y unused, z bokeh distance, w near plane (dm)
  float4 color;      // rgb start colour * _TintColor, w fade 0...1
  float4 curveT;     // size over lifetime: key times
  float4 curveV;     // key values
  float4 drift;      // xyz emission direction (unit), w speed (dm/s)
};

// Generic additive particles (snow, stars): the legacy `Particles/Additive` shader.
struct EnvParticle {
  float4 center;     // xyz emitter centre (TB room dm), w start lifetime (s)
  float4 shape;      // x 0 box / 1 sphere shell / 2 sphere volume, y particle count, z radius (dm), w spin (rad/s)
  float4 box;        // xyz box size along the world axes (dm), w random start roll (rad)
  float4 motion;     // x fall speed (dm/s), y sway amplitude (dm), z sway period (s)
  float4 size;       // x min size, y max size (dm), z _TintColor alpha
  float4 colorA;     // start colour, random between A and B
  float4 colorB;
  float4 tint;       // rgb _TintColor, w fade 0...1
  float4 curveT;     // size over lifetime keys
  float4 curveV;
};

struct EnvVarying {
  float4 position [[position]];
  float3 posTb;
  float3 normalTb;
  float2 uv0;
  float2 uv1;
  uint   eye [[flat]];
};

static inline uint envEye(constant PLDrawParams& dp, uint amp) {
  return FC_AMPLIFIED ? amp : dp.eyeBase;
}

// ---------------------------------------------------------------------------------------------
// Lighting: SurfaceShader.glsl with specularColor = 0 and gloss = 0
// ---------------------------------------------------------------------------------------------
static inline float envPow5(float x) { return x * x * x * x * x; }

// DisneyDiffuseTerm
static inline float envDisneyDiffuse(float NdotV, float NdotL, float LdotH, float perceptualRoughness) {
  const float fd90 = 0.5 + 2.0 * LdotH * LdotH * perceptualRoughness;
  const float lightScatter = 1.0 + (fd90 - 1.0) * envPow5(1.0 - NdotL);
  const float viewScatter = 1.0 + (fd90 - 1.0) * envPow5(1.0 - NdotV);
  return lightScatter * viewScatter;
}

// computeLighting(normal, albedo): SurfaceShaderSpecularGloss for light 0, ShShaderWithSpec for light 1
// (the per-vertex SH light upstream), albedo * ambient.
static inline float3 envComputeLighting(float3 n, float3 albedo, float3 eyeDir, constant PLFrameUniforms& frame) {
  const float3 l0 = normalize(frame.light0Dir.xyz);
  const float3 l1 = normalize(frame.light1Dir.xyz);

  const float NdotL = saturate(dot(n, l0));
  const float NdotV = abs(dot(n, eyeDir));
  const float3 h = normalize(l0 + eyeDir);
  const float LdotH = saturate(dot(l0, h));
  // gloss 0 -> perceptualRoughness 1; specularColor 0 -> the early-out diffuse branch.
  const float diffuseTerm = NdotL * envDisneyDiffuse(NdotV, NdotL, LdotH, 1.0);
  const float3 lightOut0 = albedo * (frame.light0Color.rgb * diffuseTerm);
  const float3 lightOut1 = albedo * frame.light1Color.rgb * saturate(dot(n, l1));
  return lightOut0 + lightOut1 + albedo * frame.ambientColor.rgb;
}

// ApplyFog: exp2(-(density / ln 2) * depth). Density and depth are both in TB units (decimetres).
static inline float3 envFog(float3 color, float depthDm, constant PLFrameUniforms& frame) {
  const float f = saturate(exp2(-(frame.fogParams.x / kEnvLn2) * depthDm));
  return mix(frame.fogColor.rgb, color, f);
}

// ---------------------------------------------------------------------------------------------
// Mesh: stage, floor, props
// ---------------------------------------------------------------------------------------------
vertex EnvVarying vs_env(uint vid [[vertex_id]],
                         uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                         device const uchar* verts [[buffer(PLBindVertices)]],
                         constant PLViewUniforms* views [[buffer(PLBindView)]],
                         constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  device const uchar* v = verts + ulong(vid) * 44ul;
  const float3 pos = float3(*reinterpret_cast<device const packed_float3*>(v));
  const float3 nrm = float3(*reinterpret_cast<device const packed_float3*>(v + 12));
  const float2 uv0 = float2(*reinterpret_cast<device const packed_float2*>(v + 24));
  const float2 uv1 = float2(*reinterpret_cast<device const packed_float2*>(v + 32));
  const uint eye = envEye(dp, amp);

  EnvVarying o;
  o.position = views[eye].clipFromTbRoom * float4(pos, 1.0);
  o.posTb = pos;
  o.normalTb = nrm;
  o.uv0 = float2(uv0.x, 1.0 - uv0.y);   // Unity UV origin is bottom left, Metal's is top left
  o.uv1 = float2(uv1.x, 1.0 - uv1.y);
  o.eye = eye;
  return o;
}

fragment float4 fs_env(EnvVarying in [[stage_in]],
                       constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                       constant PLViewUniforms* views [[buffer(PLBindView)]],
                       constant EnvMaterial& mat [[buffer(PLBindMaterial)]],
                       texture2d<float> baseTex [[texture(PLTexMain)]],
                       sampler baseSampler [[sampler(PLSamplerMain)]],
                       texture2d<float> lightTex [[texture(PLTexBump)]],
                       sampler lightSampler [[sampler(PLSamplerBump)]])
{
  const uint kind = uint(mat.params.x + 0.5);
  if (kind == 2u) { return float4(mat.color.rgb * mat.params.z, 1.0); }   // black, no fog
  if (kind == 3u) {   // emissive (the sun): unlit, no fog
    const float4 e = baseTex.sample(baseSampler, mat.uvAdjust.xy * in.uv0 + mat.uvAdjust.zw);
    return float4(e.rgb * mat.color.rgb * mat.params.z, 1.0);
  }

  const float4 tex = baseTex.sample(baseSampler, mat.uvAdjust.xy * in.uv0 + mat.uvAdjust.zw);
  const float3 albedo = tex.rgb * mat.color.rgb;

  const float3 eyePos = views[in.eye].eyePosTbRoom.xyz;
  const float3 eyeDir = normalize(eyePos - in.posTb);
  const float3 n = normalize(in.normalTb);
  float3 c = envComputeLighting(n, albedo, eyeDir, frame);
  if (kind == 1u) { c *= 2.0 * lightTex.sample(lightSampler, in.uv1).rgb; }   // _DETAIL_MULX2 bake

  if (mat.params.y > 0.5 && frame.fogColor.w > 0.5) {
    const float3 fwd = normalize(views[in.eye].eyeForwardTbRoom.xyz);
    c = envFog(c, max(dot(in.posTb - eyePos, fwd), 0.0), frame);
  }
  return float4(c * mat.params.z, 1.0);
}

// ---------------------------------------------------------------------------------------------
// Sky: LinearGradient.shader on a cube around the eye
// ---------------------------------------------------------------------------------------------
struct EnvSkyVarying {
  float4 position [[position]];
  float3 direction;
};

constant float3 kEnvCube[36] = {
  float3(-1, -1,  1), float3( 1, -1,  1), float3( 1,  1,  1), float3(-1, -1,  1), float3( 1,  1,  1), float3(-1,  1,  1),
  float3( 1, -1, -1), float3(-1, -1, -1), float3(-1,  1, -1), float3( 1, -1, -1), float3(-1,  1, -1), float3( 1,  1, -1),
  float3(-1, -1, -1), float3(-1, -1,  1), float3(-1,  1,  1), float3(-1, -1, -1), float3(-1,  1,  1), float3(-1,  1, -1),
  float3( 1, -1,  1), float3( 1, -1, -1), float3( 1,  1, -1), float3( 1, -1,  1), float3( 1,  1, -1), float3( 1,  1,  1),
  float3(-1,  1,  1), float3( 1,  1,  1), float3( 1,  1, -1), float3(-1,  1,  1), float3( 1,  1, -1), float3(-1,  1, -1),
  float3(-1, -1, -1), float3( 1, -1, -1), float3( 1, -1,  1), float3(-1, -1, -1), float3( 1, -1,  1), float3(-1, -1,  1),
};

vertex EnvSkyVarying vs_env_sky(uint vid [[vertex_id]],
                                uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                constant PLViewUniforms* views [[buffer(PLBindView)]],
                                constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint eye = envEye(dp, amp);
  const float3 corner = kEnvCube[vid];
  EnvSkyVarying o;
  // A large cube centred on the eye: the sky has no parallax. z is forced so every pixel lands at
  // the same far depth (the compositor needs valid, non-zero depth).
  float4 p = views[eye].clipFromTbRoom * float4(views[eye].eyePosTbRoom.xyz + corner * 1.0e5, 1.0);
  p.z = p.w * kEnvSkyDepth;
  o.position = p;
  o.direction = corner;
  return o;
}

fragment float4 fs_env_sky(EnvSkyVarying in [[stage_in]],
                           constant EnvSky& sky [[buffer(PLBindMaterial)]])
{
  // lerp(A, B, (dot(dir, g) + 1) / 2): the zenith takes colour B, the nadir colour A.
  const float t = (dot(normalize(in.direction), normalize(sky.direction.xyz)) + 1.0) * 0.5;
  return float4(mix(sky.colorA.rgb, sky.colorB.rgb, t) * sky.direction.w, 1.0);
}

// Cubemap skies (NightSky, Snowman, Space, Blue): upstream stores lat-long panoramas that Unity turns
// into skybox cubemaps. They are sampled directly: Skybox.shader is `texCUBE * _Tint * _Exposure`, and
// the direction maps to the panorama with Unity's Skybox/Panoramic convention (longitude atan2(z, x),
// latitude acos(y); the centre of the image faces +X).
fragment float4 fs_env_sky_pano(EnvSkyVarying in [[stage_in]],
                                constant EnvPanoSky& sky [[buffer(PLBindMaterial)]],
                                texture2d<float> pano [[texture(PLTexMain)]],
                                sampler panoSampler [[sampler(PLSamplerMain)]])
{
  const float3 d = normalize(in.direction);
  const float lon = atan2(d.z, d.x);
  const float lat = acos(clamp(d.y, -1.0, 1.0));
  const float2 uv = float2(0.5 - lon / (2.0 * M_PI_F), lat / M_PI_F);
  const float3 c = pano.sample(panoSampler, uv, level(0)).rgb * sky.tint.rgb;
  return float4(c * sky.tint.w, 1.0);
}

// ---------------------------------------------------------------------------------------------
// Dust motes: ParticleDustBokeh.shader, stateless
// ---------------------------------------------------------------------------------------------
// Particle `i` lives in cycles of `lifetime` seconds; its phase offsets the cycle so the population
// is steady from the first frame (Unity "prewarm"). Position, size and fade come from hashes of
// (i, cycle), so there is no simulation state.
static inline uint envHash(uint x) {
  x ^= x >> 16; x *= 0x7feb352du;
  x ^= x >> 15; x *= 0x846ca68bu;
  x ^= x >> 16;
  return x;
}

static inline float envRand(uint x) { return float(envHash(x) & 0xffffffu) / 16777216.0; }

struct EnvDustVarying {
  float4 position [[position]];
  float2 uv;
  float bokeh;
  float fade;
};

vertex EnvDustVarying vs_env_dust(uint vid [[vertex_id]],
                                  uint iid [[instance_id]],
                                  uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                  constant PLViewUniforms* views [[buffer(PLBindView)]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                  constant EnvDust& dust [[buffer(PLBindMaterial)]],
                                  constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint eye = envEye(dp, amp);
  const float lifetime = max(dust.center.w, 0.001);
  const float phase = envRand(iid * 4u + 1u);
  const float cycleF = frame.time.y / lifetime + phase;
  const float cycle = floor(cycleF);
  const float age01 = cycleF - cycle;
  const uint seed = iid * 7919u + uint(max(cycle, 0.0)) * 104729u;
  const float3 local = float3(envRand(seed * 4u + 11u), envRand(seed * 4u + 12u), envRand(seed * 4u + 13u)) - 0.5;
  // Unity's box emitter pushes particles along the shape's +Z (start speed 0.05 here: a slow drift).
  const float3 centerPos = dust.center.xyz + local * dust.box.xyz + dust.drift.xyz * (dust.drift.w * age01 * lifetime);

  // Size over lifetime: piecewise linear through four keys.
  float curve = 0.0;
  for (uint k = 0; k < 3; ++k) {
    if (age01 >= dust.curveT[k] && age01 <= dust.curveT[k + 1]) {
      const float span = max(dust.curveT[k + 1] - dust.curveT[k], 1e-5);
      curve = mix(dust.curveV[k], dust.curveV[k + 1], (age01 - dust.curveT[k]) / span);
    }
  }
  const float size = dust.look.x * curve;

  // Camera-facing quad, oriented to the centre eye so both eyes agree.
  const float3 centerEye = views[eye].centerEyePosTbRoom.xyz;
  const float3 toEye = normalize(centerEye - centerPos);
  float3 up = views[eye].centerEyeUpTbRoom.xyz;
  up = length(up) > 1e-4 ? normalize(up) : float3(0, 1, 0);
  const float3 right = normalize(cross(up, toEye));
  const float3 cameraUp = cross(toEye, right);

  const float2 corner = float2(float(vid & 1u), float((vid >> 1) & 1u));   // triangle strip order 0..3
  const float2 q = corner * 2.0 - 1.0;
  const float3 world = centerPos + (right * q.x + cameraUp * q.y) * (0.5 * size);

  EnvDustVarying o;
  o.position = views[eye].clipFromTbRoom * float4(world, 1.0);
  o.uv = float2(corner.x, 1.0 - corner.y);
  // Unity: (-viewPos.z - near) / _BokehDistance, in decimetres.
  const float3 fwd = normalize(views[eye].eyeForwardTbRoom.xyz);
  o.bokeh = (dot(world - views[eye].eyePosTbRoom.xyz, fwd) - dust.look.w) / max(dust.look.z, 1e-3);
  o.fade = float(iid) < dust.box.w ? 1.0 : 0.0;
  if (o.fade < 0.5) { o.position = float4(2, 2, 2, 1); }   // beyond the particle count: clipped
  return o;
}

fragment float4 fs_env_dust(EnvDustVarying in [[stage_in]],
                            constant EnvDust& dust [[buffer(PLBindMaterial)]],
                            texture2d<float> tex [[texture(PLTexMain)]],
                            sampler texSampler [[sampler(PLSamplerMain)]])
{
  // The atlas holds two bokeh discs side by side; nearer motes blend toward the first.
  const float2 uv1 = float2(in.uv.x * 0.5, in.uv.y);
  const float2 uv2 = float2(in.uv.x * 0.5 + 0.5, in.uv.y);
  const float t1 = tex.sample(texSampler, uv1).r;
  const float t2 = tex.sample(texSampler, uv2).r;
  const float3 c = dust.color.rgb * mix(t2, t1, saturate(in.bokeh)) * 2.0;
  return float4(c * dust.color.w, 1.0);
}

// ---------------------------------------------------------------------------------------------
// Additive particles: snow and stars, stateless
// ---------------------------------------------------------------------------------------------
struct EnvParticleVarying {
  float4 position [[position]];
  float2 uv;
  float4 color;
};

vertex EnvParticleVarying vs_env_particle(uint vid [[vertex_id]],
                                          uint iid [[instance_id]],
                                          uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                          constant PLViewUniforms* views [[buffer(PLBindView)]],
                                          constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                          constant EnvParticle& p [[buffer(PLBindMaterial)]],
                                          constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint eye = envEye(dp, amp);
  const float lifetime = max(p.center.w, 0.001);
  const float cycleF = frame.time.y / lifetime + envRand(iid * 4u + 1u);
  const float cycle = floor(cycleF);
  const float age01 = cycleF - cycle;
  const float age = age01 * lifetime;
  const uint seed = iid * 7919u + uint(max(cycle, 0.0)) * 104729u;

  // Spawn position: inside a box, or on / in a sphere.
  float3 spawn;
  if (p.shape.x < 0.5) {
    spawn = (float3(envRand(seed * 8u + 11u), envRand(seed * 8u + 12u), envRand(seed * 8u + 13u)) - 0.5) * p.box.xyz;
  } else {
    const float u = envRand(seed * 8u + 11u) * 2.0 - 1.0;
    const float phi = envRand(seed * 8u + 12u) * 6.2831853;
    const float r = sqrt(max(1.0 - u * u, 0.0));
    const float radius = p.shape.x < 1.5 ? p.shape.z : p.shape.z * pow(envRand(seed * 8u + 13u), 1.0 / 3.0);
    spawn = float3(r * cos(phi), u, r * sin(phi)) * radius;
  }
  float3 centerPos = p.center.xyz + spawn;
  // Closed-form motion: a fall at terminal speed and a slow sideways sway.
  centerPos.y -= p.motion.x * age;
  if (p.motion.z > 0.001) {
    const float s = p.motion.y * (1.0 - cos(6.2831853 * age / p.motion.z));
    centerPos.x += s * 0.7071;
    centerPos.z += s * 0.7071;
  }

  float curve = 1.0;
  if (p.curveT.w > 0.0) {
    curve = 0.0;
    for (uint k = 0; k < 3; ++k) {
      if (age01 >= p.curveT[k] && age01 <= p.curveT[k + 1]) {
        const float span = max(p.curveT[k + 1] - p.curveT[k], 1e-5);
        curve = mix(p.curveV[k], p.curveV[k + 1], (age01 - p.curveT[k]) / span);
      }
    }
  }
  const float size = mix(p.size.x, p.size.y, envRand(seed * 8u + 14u)) * curve;

  const float3 centerEye = views[eye].centerEyePosTbRoom.xyz;
  const float3 toEye = normalize(centerEye - centerPos);
  float3 up = views[eye].centerEyeUpTbRoom.xyz;
  up = length(up) > 1e-4 ? normalize(up) : float3(0, 1, 0);
  const float3 right = normalize(cross(up, toEye));
  const float3 cameraUp = cross(toEye, right);

  const float2 corner = float2(float(vid & 1u), float((vid >> 1) & 1u));
  float2 q = corner * 2.0 - 1.0;
  const float roll = (envRand(seed * 8u + 15u) * 2.0 - 1.0) * p.box.w + (envRand(seed * 8u + 16u) * 2.0 - 1.0) * p.shape.w * age;
  const float cs = cos(roll), sn = sin(roll);
  q = float2(q.x * cs - q.y * sn, q.x * sn + q.y * cs);
  const float3 world = centerPos + (right * q.x + cameraUp * q.y) * (0.5 * size);

  EnvParticleVarying o;
  o.position = views[eye].clipFromTbRoom * float4(world, 1.0);
  o.uv = float2(corner.x, 1.0 - corner.y);
  o.color = mix(p.colorA, p.colorB, envRand(seed * 8u + 17u));
  if (float(iid) >= p.shape.y) { o.position = float4(2, 2, 2, 1); }   // beyond the particle count: clipped
  return o;
}

// Particles/Additive: 2 * i.color * _TintColor * tex2D(_MainTex, uv), blended SrcAlpha One.
fragment float4 fs_env_particle(EnvParticleVarying in [[stage_in]],
                                constant EnvParticle& p [[buffer(PLBindMaterial)]],
                                texture2d<float> tex [[texture(PLTexMain)]],
                                sampler texSampler [[sampler(PLSamplerMain)]])
{
  const float4 t = tex.sample(texSampler, in.uv);
  const float4 c = 2.0 * in.color * float4(p.tint.rgb, p.size.z) * t;
  return float4(c.rgb * p.tint.w, c.a);
}

// ---------------------------------------------------------------------------------------------
// Contact shadow under floor-standing props (passthrough only: there is no baked light over the real floor)
// ---------------------------------------------------------------------------------------------
struct EnvShadow {
  float4 params;     // x centre x, y centre z, z radius (dm), w peak opacity * fade
};

struct EnvShadowVarying {
  float4 position [[position]];
  float2 local;
};

vertex EnvShadowVarying vs_env_shadow(uint vid [[vertex_id]],
                                      uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                      constant PLViewUniforms* views [[buffer(PLBindView)]],
                                      constant EnvShadow& sh [[buffer(PLBindMaterial)]],
                                      constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint eye = envEye(dp, amp);
  const float2 corner = float2(float(vid & 1u), float((vid >> 1) & 1u)) * 2.0 - 1.0;
  // A quad lying on the floor, a hair above it so it does not z-fight with a stage.
  const float3 world = float3(sh.params.x + corner.x * sh.params.z, 0.04, sh.params.y + corner.y * sh.params.z);
  EnvShadowVarying o;
  o.position = views[eye].clipFromTbRoom * float4(world, 1.0);
  o.local = corner;
  return o;
}

// Premultiplied black: it darkens the passthrough where it lands (alpha), and adds no light.
fragment float4 fs_env_shadow(EnvShadowVarying in [[stage_in]],
                              constant EnvShadow& sh [[buffer(PLBindMaterial)]])
{
  const float d = length(in.local);
  const float a = sh.params.w * pow(saturate(1.0 - d), 1.5);
  return float4(0.0, 0.0, 0.0, a);
}
