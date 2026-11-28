// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Experimental brushes, first half (Assets/Resources/X/Brushes): Digital, Drafting, Fairy, Fire 2,
// Keijiro Tube, Lacewing, Leaky Pen, Lofted (Hue Shift), Marbled Rainbow, Mylar Tube. Entry points
// are `vs_<name>` / `fs_<name>`; the catalog entries live in ShaderCatalog+Experimental.swift.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Assets/Resources/X/Brushes/Digital/Digital.shader
//   Assets/Resources/X/Brushes/Drafting/Drafting.shader
//   Assets/Resources/X/Brushes/Fairy/Fairy.shader
//   Assets/Resources/X/Brushes/Fire 2/Fire2.shader
//   Assets/Resources/X/Brushes/KeijiroTube/KeijiroTube.shader
//   Assets/Resources/X/Brushes/Lacewing/Lacewing.shader
//   Assets/Resources/X/Brushes/LeakyPen/LeakyPen.shader
//   Assets/Resources/X/Brushes/LoftedHueShift/LoftedHueShift.shader
//   Assets/Resources/X/Brushes/MarbledRainbow/MarbledRainbow.shader
//   Assets/Resources/X/Brushes/MylarTube/MylarTube.shader
//   Assets/ThirdParty/Shaders/Noise.cginc (`random`, `random2`), Assets/Shaders/Include/ColorSpace.cginc
//
// The first four are additive vertex/fragment shaders. The other six are Unity surface shaders
// (`#pragma surface surf StandardSpecular`): the surface function is ported line by line and lit by
// `exp1ShadeStandardSpecular`, a gamma-space port of Unity's Standard BRDF (Disney diffuse, GGX,
// Smith, Schlick) with the scene's two directional lights and ambient, the same model as Standard.metal.
// The reflection probe is approximated by a sky gradient of the ambient colour, scaled by the environment's
// reflection intensity.

#include "PlumeBrushCommon.h"

// ---------------------------------------------------------------------------------------------
// Helpers (prefix `exp1`: every .metal file shares one namespace in the runtime-compile fallback)
// ---------------------------------------------------------------------------------------------

// Noise.cginc `random`: range 0..1. precise::sin keeps the hash stable for the large arguments the grid
// brushes feed it.
static inline float exp1Random(float2 st) {
  return fract(precise::sin(dot(st, float2(12.9898, 78.233))) * 43758.5453123);
}

static inline float2 exp1Random2(float2 st) {
  return float2(exp1Random(float2(st.x, st.x)), exp1Random(float2(st.y, st.y)));
}

// HLSL smoothstep accepts edge0 > edge1 (a falling ramp); MSL's is undefined there.
static inline float exp1Smoothstep(float a, float b, float x) {
  const float d = b - a;
  const float t = saturate((x - a) / (abs(d) < 1e-6 ? (d < 0.0 ? -1e-6 : 1e-6) : d));
  return t * t * (3.0 - 2.0 * t);
}

// tex2D with Unity's v (v up): Metal texture rows run down.
static inline float4 exp1Sample(texture2d<float> t, sampler s, float2 uvUnity) {
  return t.sample(s, float2(uvUnity.x, 1.0 - uvUnity.y));
}

// ColorSpace.cginc hue06_to_base_rgb: hue06 in [0, 6].
static inline float3 exp1Hue06ToRgb(float hue06) {
  const float r = -1.0 + abs(hue06 - 3.0);
  const float g = 2.0 - abs(hue06 - 2.0);
  const float b = 2.0 - abs(hue06 - 4.0);
  return saturate(float3(r, g, b));
}

// Unity imported the Lacewing and Marbled Rainbow normal maps from a height map (`convertToNormalMap`,
// Sobel filter, bumpiness 0.015); the PNG Plume ships is that height field. Converting in the shader:
// a 3x3 Sobel of the grey height, tilt = gradient * bumpiness * kExp1BumpGain. Unity does not publish
// its exact scale; this gain makes the crispest cell walls of the Lacewing map tilt the normal by about 55 degrees.
constant float kExp1BumpGain = 40.0;

static inline float3 exp1HeightToTangentNormal(texture2d<float> bump, sampler s, float2 uvUnity, float bumpiness) {
  const float2 texel = float2(1.0 / float(bump.get_width()), 1.0 / float(bump.get_height()));
  float h[3][3];   // [row][column], row 0 = v - 1 texel
  for (int j = 0; j < 3; j++) {
    for (int i = 0; i < 3; i++) {
      h[j][i] = exp1Sample(bump, s, uvUnity + float2(float(i - 1), float(j - 1)) * texel).r;
    }
  }
  const float dx = (h[0][2] + 2.0 * h[1][2] + h[2][2]) - (h[0][0] + 2.0 * h[1][0] + h[2][0]);
  const float dy = (h[2][0] + 2.0 * h[2][1] + h[2][2]) - (h[0][0] + 2.0 * h[0][1] + h[0][2]);
  const float k = bumpiness * kExp1BumpGain;
  return normalize(float3(-dx * k, -dy * k, 1.0));
}

// Tangent space -> TB room with the interpolated tangent frame (zero tangent = no frame: keep the normal).
static inline float3 exp1TangentToTb(float3 n, float3 normalTb, float4 tangentTb) {
  const float3 nrm = normalize(normalTb);
  if (dot(tangentTb.xyz, tangentTb.xyz) < 1e-8) { return nrm; }
  const float3 t = normalize(tangentTb.xyz - dot(tangentTb.xyz, nrm) * nrm);
  const float3 b = cross(nrm, t) * tangentTb.w;
  return normalize(t * n.x + b * n.y + nrm * n.z);
}

// What a StandardSpecular surface function writes.
struct Exp1Surface {
  float3 albedo;
  float3 specular;
  float  smoothness;
  float3 normal;     // unit, TB room
  float3 emission;
};

static inline float exp1Pow5(float x) { const float x2 = x * x; return x2 * x2 * x; }

// Unity `LightingStandardSpecular` (UnityPBSLighting.cginc) with UNITY_BRDF_PBS = BRDF1 (Unity 2018) and a gamma
// colour space (UnityStandardBRDF.cginc: `sqrt` on the specular term, the gamma `surfaceReduction`). The same
// model Standard.metal (`stdShade`) uses for the Standard brushes, kept in step with it: light 0 is the main
// light, light 1 a spherical-harmonics diffuse light (Unity folds a "not important" light into the SH), and the
// reflection probe is a sky gradient of the ambient colour. `viewDir` is the unit vector from the surface to the eye.
static inline float3 exp1ShadeStandardSpecular(Exp1Surface s, float3 viewDir, constant PLFrameUniforms& frame) {
  // EnergyConservationBetweenDiffuseAndSpecular (monochrome)
  const float oneMinusReflectivity = 1.0 - max(s.specular.r, max(s.specular.g, s.specular.b));
  const float3 diffColor = s.albedo * oneMinusReflectivity;
  const float perceptualRoughness = 1.0 - s.smoothness;
  const float roughness = max(perceptualRoughness * perceptualRoughness, 0.002);

  // A bump-mapped normal can face away from the eye: shift it back to visible (BRDF1_Unity_PBS).
  const float3 n = s.normal;
  const float shiftAmount = dot(n, viewDir);
  const float3 nb = shiftAmount < 0.0 ? n + viewDir * (-shiftAmount + 1e-5) : n;

  const float3 l = frame.light0Dir.xyz;
  const float3 lightColor = frame.light0Color.rgb;
  const float3 lightPlusView = l + viewDir;
  const float3 halfDir = lightPlusView * rsqrt(max(0.001, dot(lightPlusView, lightPlusView)));   // Unity_SafeNormalize
  const float nv = saturate(dot(nb, viewDir));
  const float nl = saturate(dot(nb, l));
  const float nh = saturate(dot(nb, halfDir));
  const float lh = saturate(dot(l, halfDir));

  // DisneyDiffuse
  const float fd90 = 0.5 + 2.0 * lh * lh * perceptualRoughness;
  const float diffuseTerm = (1.0 + (fd90 - 1.0) * exp1Pow5(1.0 - nl)) * (1.0 + (fd90 - 1.0) * exp1Pow5(1.0 - nv)) * nl;

  // SmithJointGGXVisibilityTerm (the approximation Unity uses for shader target 3.0) and GGXTerm
  const float lambdaV = nl * (nv * (1.0 - roughness) + roughness);
  const float lambdaL = nv * (nl * (1.0 - roughness) + roughness);
  const float V = 0.5 / (lambdaV + lambdaL + 1e-5);
  const float a2 = roughness * roughness;
  const float d = (nh * a2 - nh) * nh + 1.0;
  const float D = (1.0 / M_PI_F) * a2 / (d * d + 1e-7);
  float specularTerm = sqrt(max(1e-4, V * D * M_PI_F));   // gamma colour space
  specularTerm = max(0.0, specularTerm * nl);
  specularTerm *= (s.specular.r + s.specular.g + s.specular.b) > 0.0 ? 1.0 : 0.0;   // true Lambert when there is no specular
  const float3 fresnel = s.specular + (1.0 - s.specular) * exp1Pow5(1.0 - lh);       // FresnelTerm(specColor, lh)

  // Light 1: spherical-harmonics diffuse, scaled down by the specular like SurfaceShader.glsl ShShaderWithSpec.
  const float specGray = dot(s.specular, float3(0.3, 0.59, 0.11));
  const float3 sh = frame.light1Color.rgb * (saturate(dot(n, frame.light1Dir.xyz)) * (1.0 - specGray));

  // Reflection probe stand-in: ground, horizon and sky from the ambient colour, blurred as the surface gets rougher.
  const float3 r = reflect(-viewDir, n);
  const float3 ambient = frame.ambientColor.rgb;
  const float3 envColor = r.y > 0.0 ? mix(ambient * 0.6, ambient, r.y) : mix(ambient * 0.6, ambient * 0.3, -r.y);
  const float blur = saturate(perceptualRoughness * (1.7 - 0.7 * perceptualRoughness));
  const float3 probe = mix(envColor, ambient * 0.6, blur) * frame.reflection.x;
  const float surfaceReduction = 1.0 - 0.28 * roughness * perceptualRoughness;   // gamma colour space
  const float grazing = saturate(s.smoothness + (1.0 - oneMinusReflectivity));
  const float3 fresnelGrazing = mix(s.specular, float3(grazing), exp1Pow5(1.0 - nv));   // FresnelLerp

  return diffColor * (ambient + sh + lightColor * diffuseTerm) + specularTerm * lightColor * fresnel
       + surfaceReduction * probe * fresnelGrazing + s.emission;
}

// The output of every surface shader: unit alpha (opaque and cut-out), fog, HDR clamp.
static inline BrushOut exp1SurfaceOut(float3 rgb, BrushVaryingEx in, constant PLFrameUniforms& frame) {
  rgb = tbApplyFog(rgb, frame.fogColor.rgb, in.viewDepth, frame);
  return brushOut(float4(min(rgb, float3(kHdrMax)), 1.0), in.viewDepth);
}

static inline float3 exp1ViewDir(BrushVaryingEx in, constant PLViewUniforms* views) {
  return normalize(views[in.eye].eyePosTbRoom.xyz - in.posTb);
}

// ---------------------------------------------------------------------------------------------
// Vertex stages
// ---------------------------------------------------------------------------------------------

// Fire2: `o.color = bloomColor(v.color, _EmissionGain)` per vertex (a pressure alpha ramp interpolates
// pow(a, 2.2) per vertex like upstream).
vertex BrushVaryingEx vs_exp1_bloom(uint vid [[vertex_id]],
                                    uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                    device const uchar* verts [[buffer(PLBindVertices)]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                    constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                    constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  return brushMakeVarying(v, brushToTb(canvas, v.position), bloomColor(v.color, mat.emissionGain),
                          canvas, views, brushEye(dp, amp));
}

// Drafting: `o.color = v.color * _DraftingVisibility01`. Upstream sets that global from the Drafting
// visibility option (Visible 1, Transparent 0.5, Hidden 0); here it is the material float `Visibility01`.
vertex BrushVaryingEx vs_drafting(uint vid [[vertex_id]],
                                  uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                  device const uchar* verts [[buffer(PLBindVertices)]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                  constant PLViewUniforms* views [[buffer(PLBindView)]],
                                  constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                  constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                  constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  return brushMakeVarying(v, brushToTb(canvas, v.position), v.color * matF(mat, 0),
                          canvas, views, brushEye(dp, amp));
}

// KeijiroTube.shader vert: a wave travels along the tube (u - 2t) and where it crests the surface is
// pulled in by the radius (texcoord0.z), pinching the tube to its axis: a string of beads.
vertex BrushVaryingEx vs_keijirotube(uint vid [[vertex_id]],
                                     uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                     device const uchar* verts [[buffer(PLBindVertices)]],
                                     constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                     constant PLViewUniforms* views [[buffer(PLBindView)]],
                                     constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                     constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                     constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const float radius = v.uv0.z;
  const float wave = sin(v.uv0.x - frame.time.z);
  const float pulse = exp1Smoothstep(0.45, 0.5, saturate(wave));
  const float3 p = v.position - pulse * radius * v.normal;   // canvas space, like upstream's object space
  return brushMakeVarying(v, brushToTb(canvas, p), v.color, canvas, views, brushEye(dp, amp));
}

// Lacewing.shader / MarbledRainbow.shader vert: with AUDIO_REACTIVE the ribbon ripples sideways
// (sin^2 of a phase that follows the accumulated bass beat), scaled by the beat and the stroke width.
// Upstream's `strokeWidth` comes from texcoord0.z, which the DistanceUV ribbons these brushes use do not
// store (z = 0), so on a real stroke the displacement is zero; it is ported as written.
vertex BrushVaryingEx vs_wingwave(uint vid [[vertex_id]],
                                  uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                  device const uchar* verts [[buffer(PLBindVertices)]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                  constant PLViewUniforms* views [[buffer(PLBindView)]],
                                  constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                  constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                  constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  float3 p = v.position;
  if (tbAudioReactive(frame)) {
    const float t = frame.beatOutputAccum.z * 5.0;
    const float strokeWidth = abs(v.uv0.z) * 1.2;
    const float waveIntensity = frame.beatOutput.z * 0.1 * strokeWidth;
    const float s = sin(t + v.uv0.x * 5.0 + v.uv0.y * 10.0);
    // pow(1 - (sin + 1), 2) = sin^2 (HLSL folds the constant exponent; MSL's pow of a negative base is NaN)
    p += (s * s) * cross(v.tangent.xyz, v.normal) * waveIntensity;
  }
  return brushMakeVarying(v, brushToTb(canvas, p), v.color, canvas, views, brushEye(dp, amp));
}

// MylarTube.shader vert: the tube is squeezed towards its axis in the middle of the stroke
// (sin(u pi) * radius * _SqueezeAmount). Upstream also perturbs the normal along itself, which
// normalisation cancels; kept anyway. Float parameter 0 = SqueezeAmount.
vertex BrushVaryingEx vs_mylartube(uint vid [[vertex_id]],
                                   uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                   device const uchar* verts [[buffer(PLBindVertices)]],
                                   constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                   constant PLViewUniforms* views [[buffer(PLBindView)]],
                                   constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                   constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                   constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const float radius = v.uv0.z;
  const float squeeze = sin(v.uv0.x * 3.14159);
  const float3 squeezeDisplacement = radius * v.normal * squeeze;
  const float3 p = v.position - squeezeDisplacement * matF(mat, 0);
  v.normal = normalize(v.normal + squeezeDisplacement * 2.5);
  return brushMakeVarying(v, brushToTb(canvas, p), v.color, canvas, views, brushEye(dp, amp));
}

// ---------------------------------------------------------------------------------------------
// Digital.shader: a circuit-board grid of traces. Blend One One. Upstream has no AUDIO_REACTIVE code
// (only the multi_compile pragma), so it ignores the audio. Float parameter 0 = GridFix.
//
// UPSTREAM BUG. The fragment starts from `i.texcoord` instead of the scaled grid coordinates `i.st`
// the vertex stage computes (u * 5 * 5, v * 5: square tiles, five rows across the ribbon), declares
// `float tile_st = frac(st)` (a float2 truncated into a float) and then tests the trace rectangles
// against `st` itself instead of the tile-local coordinates. The rectangles therefore sit around the
// origin of uv space and never inside a tile that can connect (tile (0,0) has random(0,0) = 0, so
// random(a) + random(b) < 1): on any real stroke the brush draws nothing. GridFix = 0 keeps that
// literal behaviour. GridFix = 1 (the catalog default) applies the evident intent: st = i.st, the
// rectangles measured in tile coordinates (-1..1, so the antialias feather doubles), which draws
// the connected traces the comments describe.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_digital(BrushVaryingEx in [[stage_in]],
                             constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const int kRows = 5;   // BRUSHES_DIGITAL_ROWS
  const float strokeWidth = 0.1;
  const float antialiasFeatherPx = 4.0;
  const bool gridFix = matF(mat, 0) > 0.5;

  // i.st: fix the aspect ratio (x * 5), then scale up so we can make a grid
  const float2 st = gridFix ? in.uv0.xy * float2(5.0, 1.0) * float(kRows) : in.uv0.xy;
  const float2 stPerPx = fwidth(st);   // for antialiasing
  const float2 rc = floor(st);         // row, col; rc.x is the column
  // tile coordinates in [-1, 1] (upstream measures against st instead: see the bug note)
  const float2 p = gridFix ? (fract(st) - 0.5) * 2.0 : st;
  const float2 aa = stPerPx * antialiasFeatherPx * (gridFix ? 2.0 : 1.0);

  float lum = 0.0;
  for (int ii = -1; ii <= 1; ii++) {
    if (rc.x + float(ii) < 0.0) { continue; }
    for (int jj = -1; jj <= 1; jj++) {
      if (abs(ii) == abs(jj)) { continue; }
      if (rc.y + float(jj) < 0.0) { continue; }
      if (rc.y + float(jj) >= float(kRows)) { continue; }

      // Me and my neighbour decide whether to connect our tiles.
      if (exp1Random(rc) + exp1Random(rc + float2(float(ii), float(jj))) < 1.0) { continue; }

      // A rectangle of width strokeWidth through the centre of the tile towards the other tile.
      const float2 ij = float2(float(ii), float(jj));
      const float2 ijPerp = float2(float(-jj), float(ii));
      const float2 bound1 = strokeWidth * -ijPerp + strokeWidth * -ij;
      const float2 bound2 = ij + strokeWidth * ijPerp;
      const float2 minBound = min(bound1, bound2);
      const float2 maxBound = max(bound1, bound2);

      const float currentLum =
          exp1Smoothstep(minBound.x - aa.x, minBound.x, p.x) *
          exp1Smoothstep(maxBound.x + aa.x, maxBound.x, p.x) *
          exp1Smoothstep(minBound.y - aa.y, minBound.y, p.y) *
          exp1Smoothstep(maxBound.y + aa.y, maxBound.y, p.y);
      lum = max(lum, currentLum);
    }
  }
  const float3 rgb = min(lum * bloomColor(in.color, lum * mat.emissionGain).rgb, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Drafting.shader: unlit textured additive ribbon (c.rgb * c.a), faded by the Drafting visibility.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_drafting(BrushVaryingEx in [[stage_in]],
                              texture2d<float> mainTex [[texture(PLTexMain)]],
                              sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 c = in.color * mainTex.sample(mainSampler, in.uv);
  const float3 rgb = min(c.rgb * c.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Fairy.shader: nested random tiles, each a soft dot that fades in and out on its own clock
// (_Time.z). Blend One One. No AUDIO_REACTIVE code upstream (only the pragma).
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_fairy(BrushVaryingEx in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const float scale1 = 3.0;
  const float scale2 = 3.0;

  float2 st = in.uv0.xy;

  // fix aspect ratio
  st.x *= 5.0;

  // divide the space into tiles
  float2 scaler = floor(st);
  scaler = float2(exp1Random(scaler));
  scaler *= scale1;
  scaler = max(scaler, 1.0);
  scaler = floor(scaler);
  st *= scaler;

  // and again
  scaler = floor(st);
  scaler = float2(exp1Random(scaler + 234.4));
  scaler *= scale2;
  scaler = max(scaler, 1.0);
  scaler = floor(scaler);
  st *= scaler;

  // row,col (only used as random seed)
  const float2 rc = floor(st);

  // get the tile uv
  st = fract(st);
  st -= 0.5;
  st *= 2.0;

  // scale it a bit
  const float rscale = mix(0.2, 1.0, exp1Random(rc));
  st /= rscale;

  // move it a little bit
  const float2 offset = exp1Random2(rc + 5.0) * 0.1;
  st += offset;

  const float r = length(st);
  float lum = 1.0 - r;

  // make sure the dot fully fades by the time we get to the edge of the square
  lum -= max(offset.x, offset.y);
  lum = saturate(lum);

  // vary the radial brightness falloff (upstream's `if (powpow < 0)` can never run after max(.3, .))
  float powpow = exp1Random(rc);
  powpow = powpow * 2.0 - 1.0;
  powpow = max(0.3, powpow);
  lum *= 2.0;
  lum = pow(lum, powpow);

  // fade the dots in and out with variety
  const float fadespeed = mix(0.25, 1.25, exp1Random(rc));
  const float fadephase = exp1Random(rc) * 2.0 * 3.14;
  const float time = sin(frame.time.z * fadespeed + fadephase) / 2.0 + 0.5;
  lum *= time;

  const float3 rgb = min(lum * bloomColor(in.color, lum * mat.emissionGain).rgb, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Fire2.shader: two scrolling flame samples displaced by a second texture, masked by the texture's
// own green channel, and a flame length (`flame_fade`) that follows the hi-hat with AUDIO_REACTIVE.
// Float parameters: 0 FlameFadeMin, 1 FlameFadeMax. Extra texture 0: DisplaceTex.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_fire2(BrushVaryingEx in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                           texture2d<float> mainTex [[texture(PLTexMain)]],
                           sampler mainSampler [[sampler(PLSamplerMain)]],
                           texture2d<float> displaceTex [[texture(PLTexExtra0)]],
                           sampler displaceSampler [[sampler(PLSamplerExtra0)]])
{
  const float2 texcoord = in.uv0.xy;   // Unity v

  float2 displacement = exp1Sample(displaceTex, displaceSampler, texcoord).xy;
  displacement = displacement * 2.0 - 1.0;
  displacement *= mat.displacementIntensity;

  const float mask = exp1Sample(mainTex, mainSampler, texcoord).y;

  float flameFadeMix = 0.0;
  if (tbAudioReactive(frame)) { flameFadeMix = 1.0 - saturate(frame.beatOutput.w); }

  float2 uv = texcoord;
  uv += displacement;

  const float flame1 = exp1Sample(mainTex, mainSampler, uv * 0.7 + float2(-frame.time.x * mat.scroll1, 0.0)).x;
  const float flame2 = exp1Sample(mainTex, mainSampler, float2(uv.x, 1.0 - uv.y)
                                  + float2(-frame.time.x * mat.scroll2, -frame.time.x * mat.scroll2 / 4.0)).x;

  float flames = saturate(flame2 + flame1) / 2.0;
  flames = smoothstep(0.0, 0.8, mask * flames);
  flames *= mask;

  float4 tex = float4(flames, flames, flames, 1.0);
  const float flameFade = mix(matF(mat, 0), matF(mat, 1), flameFadeMix);

  tex.xyz *= pow(max(1.0 - texcoord.x, 0.0), flameFade) * (flameFade * 2.0);

  const float4 color = in.color * tex;
  const float3 rgb = min(color.rgb * color.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// KeijiroTube.shader surf: black albedo (the material's _Color), specular tinted by the stroke colour.
// Upstream declares `alphatest:_Cutoff` but writes no alpha and declares no `_Cutoff` property, so the
// cutoff is 0 and nothing is clipped; the material's `Cutoff` 0.5 is a leftover Standard-shader value.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_keijirotube(BrushVaryingEx in [[stage_in]],
                                 constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                 constant PLViewUniforms* views [[buffer(PLBindView)]],
                                 constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  Exp1Surface o;
  o.albedo = mat.color.rgb * in.color.rgb;
  o.smoothness = mat.shininess;
  o.specular = mat.specColor.rgb * in.color.rgb;
  o.normal = normalize(in.normalTb);
  o.emission = float3(0.0);
  return exp1SurfaceOut(exp1ShadeStandardSpecular(o, exp1ViewDir(in, views), frame), in, frame);
}

// ---------------------------------------------------------------------------------------------
// Lacewing.shader surf. The specular colour is a rainbow built from SpecTex's red channel and a scroll;
// with AUDIO_REACTIVE the scroll follows the accumulated mid beat, the phase radiates from the scene
// origin, the wing glows (emission = albedo) and the diffuse and specular drop.
// Extra texture 0: SpecTex. Alpha test at the material's Cutoff (0.9). (The `waveform` sample upstream
// computes in the audio branch is never used.)
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_lacewing(BrushVaryingEx in [[stage_in]],
                              constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                              constant PLViewUniforms* views [[buffer(PLBindView)]],
                              constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                              texture2d<float> mainTex [[texture(PLTexMain)]],
                              sampler mainSampler [[sampler(PLSamplerMain)]],
                              texture2d<float> bumpMap [[texture(PLTexBump)]],
                              sampler bumpSampler [[sampler(PLSamplerBump)]],
                              texture2d<float> specTex [[texture(PLTexExtra0)]],
                              sampler specSampler [[sampler(PLSamplerExtra0)]])
{
  const float2 uv = in.uv0.xy;   // Unity v
  const bool audio = tbAudioReactive(frame);

  float4 spectex = exp1Sample(specTex, specSampler, uv);
  const float4 tex = exp1Sample(mainTex, mainSampler, uv);

  float scroll = frame.time.z;
  if (audio) {
    const float3 localPos = (frame.xf_I_CS * float4(in.posTb, 1.0)).xyz;
    const float t = length(localPos) * 0.5;
    scroll = frame.beatOutputAccum.y * 30.0;
    // Each line reads spectex.r as the previous line left it, like upstream.
    spectex.rgb = float3(1, 0, 0) * (sin(spectex.r * 2.0 + scroll * 0.5 - t) + 1.0);
    spectex.rgb += float3(0, 1, 0) * (sin(spectex.r * 3.0 + scroll * 1.0 - t) + 1.0);
    spectex.rgb += float3(0, 0, 1) * (sin(spectex.r * 4.0 + scroll * 0.25 - t) + 1.0);
  } else {
    spectex.rgb = float3(1, 0, 0) * (sin(spectex.r * 2.0 + scroll * 0.5 - uv.x) + 1.0) * 1.0;
    spectex.rgb += float3(0, 1, 0) * (sin(spectex.r * 3.3 + scroll * 1.0 - uv.x) + 1.0) * 1.0;
    spectex.rgb += float3(0, 0, 1) * (sin(spectex.r * 4.66 + scroll * 0.25 - uv.x) + 1.0) * 1.0;
  }

  Exp1Surface o;
  o.albedo = (tex * in.color).rgb;
  o.smoothness = mat.shininess;
  o.specular = (mat.specColor * spectex).rgb;
  o.normal = exp1TangentToTb(exp1HeightToTangentNormal(bumpMap, bumpSampler, uv, 0.015), in.normalTb, in.tangentTb);
  o.emission = float3(0.0);
  const float alpha = tex.a * in.color.a;
  if (audio) {
    o.emission = o.albedo;
    o.albedo = float3(0.2);
    o.specular *= 0.5;
  }
  if (alpha < mat.cutoff) { discard_fragment(); }
  return exp1SurfaceOut(exp1ShadeStandardSpecular(o, exp1ViewDir(in, views), frame), in, frame);
}

// ---------------------------------------------------------------------------------------------
// LeakyPen.shader surf: a diffuse stroke colour with the alpha cut by two mask textures. Upstream reads
// `_MainTex` for both (the `_SecondaryTex` property is never sampled); the two shipped PNGs are
// byte-identical, so sampling `SecondaryTex` (extra texture 0) for the "diffuse tex" is the same image.
// `tex = secondary.rgb * primary.a` is assigned to o.Alpha, which keeps only its x.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_leakypen(BrushVaryingEx in [[stage_in]],
                              constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                              constant PLViewUniforms* views [[buffer(PLBindView)]],
                              constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                              texture2d<float> mainTex [[texture(PLTexMain)]],
                              sampler mainSampler [[sampler(PLSamplerMain)]],
                              texture2d<float> secondaryTex [[texture(PLTexExtra0)]],
                              sampler secondarySampler [[sampler(PLSamplerExtra0)]])
{
  const float2 uv = in.uv0.xy;
  const float3 secondary = exp1Sample(secondaryTex, secondarySampler, uv).rgb;
  // Apply the alpha mask
  const float primary = exp1Sample(mainTex, mainSampler, uv).w;
  // Combine the two texture elements
  const float tex = secondary.x * primary;

  Exp1Surface o;
  o.specular = float3(0.0);
  o.smoothness = 0.0;   // never written upstream: SurfaceOutputStandardSpecular starts at 0
  o.albedo = in.color.rgb;
  o.normal = normalize(in.normalTb);
  o.emission = float3(0.0);
  const float alpha = tex * in.color.a;
  if (alpha < mat.cutoff) { discard_fragment(); }
  return exp1SurfaceOut(exp1ShadeStandardSpecular(o, exp1ViewDir(in, views), frame), in, frame);
}

// ---------------------------------------------------------------------------------------------
// LoftedHueShift.shader surf: the stroke colour (times _MainTex) in the middle of the loft, a hue
// derived from the colour's red channel towards both ends (u = 0 and 1). Upstream has no AUDIO_REACTIVE
// code. Implicit HLSL truncations kept: `shift += IN.color`, `IN.color * shift` as hue06 and
// `pow(abs(uv - .5) * 2, 2)` assigned to a float all use only the first component (red, red, u).
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_loftedhueshift(BrushVaryingEx in [[stage_in]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                    texture2d<float> mainTex [[texture(PLTexMain)]],
                                    sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float2 uv = in.uv0.xy;
  const float4 tex = exp1Sample(mainTex, mainSampler, uv) * in.color;

  // Hijack colorspace to make a hue shift..this is probably awful and technically wrong?
  float shift = 5.0;
  shift += in.color.x;
  const float3 hueshift = exp1Hue06ToRgb(in.color.x * shift);
  const float3 colorShift = hueshift;
  const float huevignette = pow(abs(uv.x - 0.5) * 2.0, 2.0);

  Exp1Surface o;
  o.albedo = mix(tex.rgb, colorShift, saturate(huevignette));
  o.smoothness = mat.shininess;
  o.specular = mat.specColor.rgb;
  o.normal = normalize(in.normalTb);
  o.emission = float3(0.0);
  return exp1SurfaceOut(exp1ShadeStandardSpecular(o, exp1ViewDir(in, views), frame), in, frame);
}

// ---------------------------------------------------------------------------------------------
// MarbledRainbow.shader surf: marble albedo, a tinted specular map and the normal map; with
// AUDIO_REACTIVE the marble glows (emission = albedo) over a dark diffuse. Extra texture 0: SpecTex.
// Alpha test at the material's Cutoff (0.5).
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_marbledrainbow(BrushVaryingEx in [[stage_in]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                    texture2d<float> mainTex [[texture(PLTexMain)]],
                                    sampler mainSampler [[sampler(PLSamplerMain)]],
                                    texture2d<float> bumpMap [[texture(PLTexBump)]],
                                    sampler bumpSampler [[sampler(PLSamplerBump)]],
                                    texture2d<float> specTex [[texture(PLTexExtra0)]],
                                    sampler specSampler [[sampler(PLSamplerExtra0)]])
{
  const float2 uv = in.uv0.xy;
  const float4 spectex = exp1Sample(specTex, specSampler, uv);
  const float4 tex = exp1Sample(mainTex, mainSampler, uv);

  Exp1Surface o;
  o.albedo = (tex * in.color).rgb;
  o.smoothness = mat.shininess;
  o.specular = (mat.specColor * spectex).rgb;
  o.normal = exp1TangentToTb(exp1HeightToTangentNormal(bumpMap, bumpSampler, uv, 0.015), in.normalTb, in.tangentTb);
  o.emission = float3(0.0);
  const float alpha = tex.a * in.color.a;
  if (tbAudioReactive(frame)) {
    o.emission = o.albedo;
    o.albedo = float3(0.2);
    o.specular *= 0.5;
  }
  if (alpha < mat.cutoff) { discard_fragment(); }
  return exp1SurfaceOut(exp1ShadeStandardSpecular(o, exp1ViewDir(in, views), frame), in, frame);
}

// ---------------------------------------------------------------------------------------------
// MylarTube.shader surf: black albedo (_Color), colour-tinted specular, and an emissive thin-film rim:
// the rim looks up a diffraction ramp at (rim + _Time.x, rim), so the colours drift over time.
// The tangent-space normal upstream reads (`o.Normal`) is never written, so its y is 0.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_mylartube(BrushVaryingEx in [[stage_in]],
                               constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                               constant PLViewUniforms* views [[buffer(PLBindView)]],
                               constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                               texture2d<float> mainTex [[texture(PLTexMain)]],
                               sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float3 n = normalize(in.normalTb);
  const float3 viewDir = exp1ViewDir(in, views);

  Exp1Surface o;
  o.albedo = mat.color.rgb * in.color.rgb;
  o.smoothness = mat.shininess;
  o.specular = mat.specColor.rgb * in.color.rgb;
  o.normal = n;

  // Calculate rim
  float rim = 1.0 - abs(dot(viewDir, n));
  rim *= 1.0 - pow(rim, 5.0);

  // Thin slit diffraction texture ramp lookup
  const float3 diffraction = exp1Sample(mainTex, mainSampler, float2(rim + frame.time.x, rim)).xyz;
  o.emission = rim * (0.25 * diffraction * rim + 0.75 * diffraction * in.color.rgb);

  return exp1SurfaceOut(exp1ShadeStandardSpecular(o, viewDir, frame), in, frame);
}
