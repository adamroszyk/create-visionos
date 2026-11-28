// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Bespoke surfaces: Toon and TubeToonInverted (inverted-hull outlines, two passes), Faceted, Disco,
// Hypercolor (double and single sided), WigglyGraphite (double and single sided), DiamondHull
// (thin-film interference) and LightWire. Entry points are `vs_<name>` / `fs_<name>`; the catalog
// entries live in ShaderCatalog+Surface.swift.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0), desktop
// SubShader only:
//   Assets/Resources/Brushes/Basic/Toon/Toon.shader
//   Assets/Resources/Brushes/Basic/TubeToonInverted/TubeToonInverted.shader
//   Assets/Resources/Brushes/Shared/Shaders/Special/Faceted.shader
//   Assets/Resources/Brushes/Basic/Disco/Disco.shader
//   Assets/Resources/Brushes/Basic/Hypercolor/Hypercolor{Double,Single}Sided.shader
//   Assets/Resources/Brushes/Basic/WigglyGraphite/WigglyGraphite{Double,Single}Sided.shader
//   Assets/Resources/Brushes/Basic/DiamondHull/DiamondHull.shader
//   Assets/Resources/Brushes/Basic/LightWire/LightWire.shader
//
// Most of these are Unity surface shaders (`#pragma surface surf StandardSpecular`). `surfStandardSpecular`
// below is a compact equivalent of Unity's Standard (specular setup) lighting in a Gamma colour space project
// (UNITY_BRDF_PBS = BRDF1 with the gamma-tuned specular term, Disney diffuse, Schlick Fresnel) driven by the
// scene's two directional lights and flat ambient. The reflection probe is approximated by the ambient colour
// scaled with the environment's reflection intensity; there are no shadows (upstream: `noshadow`/`addshadow`
// only affect the shadow caster).

#include "PlumeBrushCommon.h"

constant float kSurfPi = 3.14159265359;

// ---------------------------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------------------------

static inline float surfPow5(float x) {
  const float x2 = x * x;
  return x2 * x2 * x;
}

static inline float3 surfFresnel(float3 f0, float cosA) {
  return f0 + (float3(1.0) - f0) * surfPow5(1.0 - cosA);
}

/// Unity's StandardSpecular lighting. `n` and `v` are unit vectors in TB room space (normal, surface -> eye).
/// Returns lit colour + emission (the surface shader's final colour).
static inline float3 surfStandardSpecular(float3 albedo, float3 specular, float smoothness, float3 emission,
                                          float3 n, float3 v, constant PLFrameUniforms& frame)
{
  // EnergyConservationBetweenDiffuseAndSpecular
  const float oneMinusReflectivity = 1.0 - max(specular.r, max(specular.g, specular.b));
  const float3 diffColor = albedo * oneMinusReflectivity;
  const float perceptualRoughness = 1.0 - smoothness;
  const float roughness = max(perceptualRoughness * perceptualRoughness, 0.002);

  // Unity bends a normal that faces away from the viewer back to the visible hemisphere.
  const float shift = dot(n, v);
  if (shift < 0.0) { n = n + v * (-shift + 1e-5); }
  const float nv = saturate(dot(n, v));

  float3 color = diffColor * frame.ambientColor.rgb;
  const float3 lightDirs[2] = {frame.light0Dir.xyz, frame.light1Dir.xyz};
  const float3 lightColors[2] = {frame.light0Color.rgb, frame.light1Color.rgb};
  for (int i = 0; i < 2; ++i) {
    const float3 l = lightDirs[i];
    const float3 h = normalize(l + v);
    const float nl = saturate(dot(n, l));
    const float nh = saturate(dot(n, h));
    const float lh = saturate(dot(l, h));

    const float fd90 = 0.5 + 2.0 * lh * lh * perceptualRoughness;
    const float diffuseTerm = (1.0 + (fd90 - 1.0) * surfPow5(1.0 - nl)) * (1.0 + (fd90 - 1.0) * surfPow5(1.0 - nv)) * nl;

    const float a2 = roughness * roughness;
    const float d = nh * nh * (a2 - 1.0) + 1.00001;
    // "Tighter approximation for Gamma only rendering mode" (UnityStandardBRDF.cginc).
    float specularTerm = roughness / (max(0.32, lh) * (1.5 + roughness) * d);
    specularTerm = max(0.0, specularTerm * nl);
    // "To provide true Lambert lighting, we need to be able to kill specular completely."
    specularTerm *= any(specular != float3(0.0)) ? 1.0 : 0.0;

    color += lightColors[i] * (diffColor * diffuseTerm + specularTerm * surfFresnel(specular, lh));
  }

  const float surfaceReduction = 1.0 - 0.28 * roughness * perceptualRoughness;   // gamma space
  const float grazingTerm = saturate(smoothness + (1.0 - oneMinusReflectivity));
  const float3 indirectSpecular = frame.ambientColor.rgb * frame.reflection.x;
  color += surfaceReduction * indirectSpecular * mix(specular, float3(grazingTerm), surfPow5(1.0 - nv));
  return color + emission;
}

/// Unit vector from the surface point to the eye of this fragment.
static inline float3 surfViewDir(constant PLViewUniforms* views, BrushVaryingEx in) {
  return normalize(views[in.eye].eyePosTbRoom.xyz - in.posTb);
}

/// `normalize(cross(ddy(worldPos), ddx(worldPos)))` of upstream (Disco.shader:81, Faceted.shader:62). Upstream's
/// eye targets are flipped render textures, so there `ddy` points up the screen and the cross product faces the
/// viewer; Metal's `dfdy` points down the screen, hence the swapped operands. A flat quad facing the camera gets a
/// normal that points at the camera.
static inline float3 surfFacetNormal(float3 posTb) {
  const float3 c = cross(dfdx(posTb), dfdy(posTb));
  const float len = length(c);
  return len > 1e-12 ? c / len : float3(0.0, 0.0, -1.0);
}

/// A tangent-space normal in TB room space: the vertex frame T, B = cross(N, T) * w, N (the surface shader's
/// `tSpace` matrix; Unity does not renormalise the interpolated frame, here it is, which only matters under scaling).
static inline float3 surfTangentToTb(float3 nTangent, float3 normalTb, float4 tangentTb) {
  const float3 n = normalize(normalTb);
  const float tl = length(tangentTb.xyz);
  const float3 t = tl > 1e-6 ? tangentTb.xyz / tl : float3(0.0);
  const float3 b = cross(n, t) * tangentTb.w;
  return normalize(t * nTangent.x + b * nTangent.y + n * nTangent.z);
}

/// The vertex shader tail every shader here shares: the vertex stage of `vs_brush_ex` with the position already
/// displaced in canvas space.
static inline BrushVaryingEx surfVarying(BrushVertex v, float3 positionCanvas, float4 color,
                                         constant PLCanvasUniforms& canvas, constant PLViewUniforms* views, uint eye) {
  return brushMakeVarying(v, brushToTb(canvas, positionCanvas), color, canvas, views, eye);
}

// ---------------------------------------------------------------------------------------------
// Toon.shader: pass 1 (Cull Back) fills with the vertex colour brightened by 0.2 * normal.y, pass 2 (Cull Front)
// draws the same tube inflated along its normals in black. The inflation is clamped in screen space
// (`_OutlineMax`, NDC units), so a thick tube far away gets a thin outline and a thin tube close up a thick one.
// With AUDIO_REACTIVE the tube bulges along its normal with the FFT.
// ---------------------------------------------------------------------------------------------

/// `vertInflate`: `inflate` is 0 for the fill pass and 1 for the outline pass (`outlineEnabled`).
static inline BrushVaryingEx toonVertex(BrushVertex v, float inflate, float outlineMax,
                                        constant PLFrameUniforms& frame, constant PLViewUniforms* views,
                                        constant PLCanvasUniforms& canvas, uint eye,
                                        texture2d<float> fftTex, sampler audioSampler)
{
  const float outlineEnabled = inflate;
  const float radius = v.uv0.z;   // TubeBrush stores the radius in texcoord0.z
  inflate *= radius * 0.4;
  float bulge = 0.0;
  const float3 worldNormal = normalize(brushDirToTb(canvas, v.normal));

  if (tbAudioReactive(frame)) {
    const float fft = fftTex.sample(audioSampler, float2(frame.beatOutputAccum.z * 0.25 + v.uv0.x, 0.0), level(0)).g;
    bulge = fft * radius * 10.0;
  }

  // Careful: perspective projection is non-affine (upstream). `pos` is in [-w, w], `disp` in NDC.
  float4 pos = views[eye].clipFromTbRoom * float4(brushToTb(canvas, v.position + v.normal * bulge), 1.0);
  if (outlineEnabled > 0.0) {
    const float4 outlineClip = views[eye].clipFromTbRoom * float4(brushToTb(canvas, v.position + v.normal * inflate), 1.0);
    const float3 disp = outlineClip.xyz / outlineClip.w - pos.xyz / pos.w;
    // Scale large outlines down to a maximum width in NDC xy (upstream divides by zero when the two coincide).
    const float len = max(length(disp.xy), 1e-9);
    const float mag = min(outlineMax, len) / len;
    // Multiplying w back in puts both sides of += in the same space.
    pos.xyz += float3(disp.xy * mag, disp.z) * pos.w * outlineEnabled;
    // "Push Z back to avoid z-fighting when scaled very small" (upstream; it exactly cancels the z term above).
    pos.z -= disp.z * pos.w * outlineEnabled;
  }

  float4 color = v.color;
  color.a = 1.0;
  color.xyz += worldNormal.y * 0.2;
  color.xyz = max(float3(0.0), color.xyz);

  BrushVaryingEx o = surfVarying(v, v.position, color, canvas, views, eye);
  o.position = pos;
  o.viewDepth = pos.w;
  return o;
}

vertex BrushVaryingEx vs_toon_fill(uint vid [[vertex_id]],
                                   uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                   device const uchar* verts [[buffer(PLBindVertices)]],
                                   constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                   constant PLViewUniforms* views [[buffer(PLBindView)]],
                                   constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                   constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                   constant PLDrawParams& dp [[buffer(PLBindDraw)]],
                                   texture2d<float> fftTex [[texture(PLTexFFT)]],
                                   sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  return toonVertex(v, 0.0, matF(mat, 0), frame, views, canvas, brushEye(dp, amp), fftTex, audioSampler);
}

vertex BrushVaryingEx vs_toon_outline(uint vid [[vertex_id]],
                                      uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                      device const uchar* verts [[buffer(PLBindVertices)]],
                                      constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                      constant PLViewUniforms* views [[buffer(PLBindView)]],
                                      constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                      constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                      constant PLDrawParams& dp [[buffer(PLBindDraw)]],
                                      texture2d<float> fftTex [[texture(PLTexFFT)]],
                                      sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  return toonVertex(v, 1.0, matF(mat, 0), frame, views, canvas, brushEye(dp, amp), fftTex, audioSampler);
}

// fragColor: UNITY_APPLY_FOG(i.fogCoord, i.color).
fragment BrushOut fs_toon_fill(BrushVaryingEx in [[stage_in]],
                               constant PLFrameUniforms& frame [[buffer(PLBindFrame)]])
{
  const float3 rgb = tbApplyFog(in.color.rgb, frame.fogColor.rgb, in.viewDepth, frame);
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// fragBlack
fragment BrushOut fs_toon_outline(BrushVaryingEx in [[stage_in]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]])
{
  const float3 rgb = tbApplyFog(float3(0.0), frame.fogColor.rgb, in.viewDepth, frame);
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// TubeToonInverted.shader: the opposite arrangement. Pass 1 (Cull Back) draws the tube black, pass 2 (Cull Front)
// draws an inflated hull in the vertex colour (+ 0.2 * the object-space normal.y) behind it, so only a rim of
// colour is left around a black tube. The inflation is a constant 0.05 decimetres in world space (upstream
// divides by the scene scale: `length(mul(xf_I_CS, float3(0.05, 0, 0)))`), not a screen-space width.
// ---------------------------------------------------------------------------------------------

static inline BrushVaryingEx tubeToonVertex(BrushVertex v, bool edge, constant PLFrameUniforms& frame,
                                            constant PLViewUniforms* views, constant PLCanvasUniforms& canvas, uint eye)
{
  float inflate = 0.0;
  if (edge) { inflate = length((frame.xf_I_CS * float4(0.05, 0.0, 0.0, 0.0)).xyz); }
  float4 color = v.color;
  color.a = 1.0;
  color.xyz += v.normal.y * 0.2;
  return surfVarying(v, v.position + v.normal * inflate, color, canvas, views, eye);
}

vertex BrushVaryingEx vs_tubetoon(uint vid [[vertex_id]],
                                  uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                  device const uchar* verts [[buffer(PLBindVertices)]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                  constant PLViewUniforms* views [[buffer(PLBindView)]],
                                  constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                  constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  return tubeToonVertex(v, false, frame, views, canvas, brushEye(dp, amp));
}

vertex BrushVaryingEx vs_tubetoon_edge(uint vid [[vertex_id]],
                                       uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                       device const uchar* verts [[buffer(PLBindVertices)]],
                                       constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                       constant PLViewUniforms* views [[buffer(PLBindView)]],
                                       constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                       constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  return tubeToonVertex(v, true, frame, views, canvas, brushEye(dp, amp));
}

fragment BrushOut fs_tubetoon_black(BrushVaryingEx in [[stage_in]])
{
  return brushOut(float4(0.0, 0.0, 0.0, 1.0), in.viewDepth);
}

fragment BrushOut fs_tubetoon_color(BrushVaryingEx in [[stage_in]])
{
  return brushOut(float4(max(in.color.rgb, float3(0.0)), 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Faceted.shader (FacetedTube): the flat-shading normal from screen-space derivatives of the world position,
// written as the colour. Negative components clamp to 0 (upstream writes into an unsigned target).
// The vertex stage is `vs_brush_ex`.
// ---------------------------------------------------------------------------------------------

fragment BrushOut fs_faceted(BrushVaryingEx in [[stage_in]])
{
  const float3 n = surfFacetNormal(in.posTb);
  return brushOut(float4(max(n, float3(0.0)), 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Disco.shader: tube whose vertices are pushed out along the normal by travelling sin^2 waves, flat-shaded
// facets (derivative normals) and a fake overhead "disco ball" hot spot. Albedo is black in the material, so what
// you see is the coloured specular and the emissive hot spot.
// With AUDIO_REACTIVE the waves follow the accumulated beat, the peak band level and the waveform.
// ---------------------------------------------------------------------------------------------

vertex BrushVaryingEx vs_disco(uint vid [[vertex_id]],
                               uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                               device const uchar* verts [[buffer(PLBindVertices)]],
                               constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                               constant PLViewUniforms* views [[buffer(PLBindView)]],
                               constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                               constant PLDrawParams& dp [[buffer(PLBindDraw)]],
                               texture2d<float> waveTex [[texture(PLTexWaveform)]],
                               sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  float3 position = v.position;
  const float radius = v.uv0.z;

  float t, uTileRate, waveIntensity;
  if (tbAudioReactive(frame)) {
    t = frame.beatOutputAccum.z * 5.0;
    uTileRate = 5.0;
    waveIntensity = frame.peakBandLevels.y * 0.8 + 0.5;
    const float waveform = waveTex.sample(audioSampler, float2(v.uv0.x * 2.0, 0.0), level(0)).b - 0.5;
    position += waveform * v.normal * 0.2;
  } else {
    t = frame.time.z;
    uTileRate = 10.0;
    waveIntensity = 0.6;
  }
  // Ensure the t parameter wraps (1.0 becomes 0.0) to avoid cracks at the seam.
  const float theta = fmod(v.uv0.y, 1.0);
  // pow(1 - (sin(x) + 1), 2) is sin(x)^2; written out because pow() of a negative base is NaN in MSL.
  const float s = sin(t + v.uv0.x * uTileRate + theta * 10.0);
  position += s * s * v.normal * waveIntensity * radius;

  return surfVarying(v, position, v.color, canvas, views, brushEye(dp, amp));
}

fragment BrushOut fs_disco(BrushVaryingEx in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLViewUniforms* views [[buffer(PLBindView)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                           texture2d<float> mainTex [[texture(PLTexMain)]],
                           sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 tex = mainTex.sample(mainSampler, in.uv);
  const float3 albedo = tex.rgb * mat.color.rgb * in.color.rgb;
  const float3 specular = mat.specColor.rgb * in.color.rgb;

  const float3 worldNormal = surfFacetNormal(in.posTb);
  // "XXX need to convert world normal to tangent space normal somehow..." (upstream): kept as is.
  float3 nTangent = -cross(cross(float3(0.0, 0.0, 1.0), worldNormal), worldNormal);
  const float nl = length(nTangent);
  nTangent = nl > 1e-6 ? nTangent / nl : float3(0.0, 0.0, 1.0);
  const float3 n = surfTangentToTb(nTangent, in.normalTb, in.tangentTb);

  // Add a fake "disco ball" hot spot
  const float fakeLight = pow(abs(dot(worldNormal, float3(0.0, 1.0, 0.0))), 100.0);
  const float3 emission = in.color.rgb * fakeLight * 200.0;

  const float3 rgb = surfStandardSpecular(albedo, specular, mat.shininess, emission, n, surfViewDir(views, in), frame);
  return brushOut(float4(min(rgb, float3(kHdrMax)), 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Hypercolor{Double,Single}Sided.shader: the texture's red channel is a phase for three sines of time (a
// rainbow that shimmers through the stroke), lit as StandardSpecular with a normal map. `_Cutoff` cuts the
// texture alpha. With AUDIO_REACTIVE the stroke wobbles sideways with the beat, the colours run with the
// accumulated beat in distance from the scene origin, and the lit colour becomes emission.
// ---------------------------------------------------------------------------------------------

vertex BrushVaryingEx vs_hypercolor(uint vid [[vertex_id]],
                                    uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                    device const uchar* verts [[buffer(PLBindVertices)]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                    constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  float3 position = v.position;
  if (tbAudioReactive(frame)) {
    const float strokeWidth = abs(v.uv0.z) * 1.2;   // QuadStripBrush stores the width in texcoord0.z
    const float t = frame.beatOutputAccum.z * 5.0;
    const float waveIntensity = frame.beatOutput.z * 0.1 * strokeWidth;
    const float s = sin(t + v.uv0.x * 5.0 + v.uv0.y * 10.0);
    position += s * s * cross(v.tangent.xyz, v.normal) * waveIntensity;
  }
  return surfVarying(v, position, v.color, canvas, views, brushEye(dp, amp));
}

/// A tangent-space normal from a height map (Hypercolor's `normal.png` is one: Unity's importer converts it with
/// `convertToNormalMap`, Sobel filter, `heightScale` 0.066, which Plume does not do yet): Sobel gradient of the red
/// channel, z = 1 / heightScale. A flat 1x1 map gives (0, 0, 1). `uv` is in Metal texture space (v down).
static inline float3 surfHeightNormal(texture2d<float> bump, sampler s, float2 uv, float heightScale) {
  const float2 texel = 1.0 / float2(float(bump.get_width()), float(bump.get_height()));
  float h[3][3];
  for (int j = 0; j < 3; ++j) {
    for (int i = 0; i < 3; ++i) {
      h[i][j] = bump.sample(s, uv + float2(float(i - 1), float(j - 1)) * texel).r;
    }
  }
  const float dx = (h[2][0] + 2.0 * h[2][1] + h[2][2]) - (h[0][0] + 2.0 * h[0][1] + h[0][2]);   // towards +u
  const float dy = (h[0][2] + 2.0 * h[1][2] + h[2][2]) - (h[0][0] + 2.0 * h[1][0] + h[2][0]);   // towards image rows (down = -v)
  return normalize(float3(-dx, dy, 1.0 / max(heightScale, 1e-4)));
}

static inline BrushOut hypercolorFragment(BrushVaryingEx in, bool doubleSided, bool frontFacing,
                                          constant PLFrameUniforms& frame, constant PLViewUniforms* views,
                                          constant PLMaterialUniforms& mat,
                                          texture2d<float> mainTex, sampler mainSampler,
                                          texture2d<float> bumpMap, sampler bumpSampler)
{
  float4 tex = mainTex.sample(mainSampler, in.uv);

  float scroll = frame.time.z;
  if (tbAudioReactive(frame)) {
    const float3 localPos = (frame.xf_I_CS * float4(in.posTb, 1.0)).xyz;
    const float t = length(localPos) * 0.5;
    scroll = frame.beatOutputAccum.y * 30.0;
    tex.rgb = float3(1.0, 0.0, 0.0) * (sin(tex.r * 2.0 + scroll * 0.5 - t) + 1.0);
    tex.rgb += float3(0.0, 1.0, 0.0) * (sin(tex.r * 3.0 + scroll * 1.0 - t) + 1.0);
    tex.rgb += float3(0.0, 0.0, 1.0) * (sin(tex.r * 4.0 + scroll * 0.25 - t) + 1.0);
  } else {
    tex.rgb = float3(1.0, 0.0, 0.0) * (sin(tex.r * 2.0 + scroll * 0.5 - in.uv0.x) + 1.0) * 2.0;
    tex.rgb += float3(0.0, 1.0, 0.0) * (sin(tex.r * 3.3 + scroll * 1.0 - in.uv0.x) + 1.0) * 2.0;
    tex.rgb += float3(0.0, 0.0, 1.0) * (sin(tex.r * 4.66 + scroll * 0.25 - in.uv0.x) + 1.0) * 2.0;
  }

  float3 albedo = tex.rgb * in.color.rgb;
  float3 specular = mat.specColor.rgb * tex.rgb;
  float3 emission = float3(0.0);
  const float alpha = tex.a * in.color.a;
  if (alpha < mat.cutoff) { discard_fragment(); }

  if (tbAudioReactive(frame)) {
    emission = albedo;
    albedo = float3(0.2);
    specular *= 0.5;
  }

  float3 nTangent = surfHeightNormal(bumpMap, bumpSampler, in.uv, matF(mat, 0));
  if (doubleSided && !frontFacing) { nTangent.z = -nTangent.z; }
  const float3 n = surfTangentToTb(nTangent, in.normalTb, in.tangentTb);
  const float3 rgb = surfStandardSpecular(albedo, specular, mat.shininess, emission, n, surfViewDir(views, in), frame);
  return brushOut(float4(min(rgb, float3(kHdrMax)), 1.0), in.viewDepth);
}

fragment BrushOut fs_hypercolor_double(BrushVaryingEx in [[stage_in]], bool frontFacing [[front_facing]],
                                       constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                       constant PLViewUniforms* views [[buffer(PLBindView)]],
                                       constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                       texture2d<float> mainTex [[texture(PLTexMain)]], sampler mainSampler [[sampler(PLSamplerMain)]],
                                       texture2d<float> bumpMap [[texture(PLTexBump)]], sampler bumpSampler [[sampler(PLSamplerBump)]])
{
  return hypercolorFragment(in, true, frontFacing, frame, views, mat, mainTex, mainSampler, bumpMap, bumpSampler);
}

fragment BrushOut fs_hypercolor_single(BrushVaryingEx in [[stage_in]],
                                       constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                       constant PLViewUniforms* views [[buffer(PLBindView)]],
                                       constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                       texture2d<float> mainTex [[texture(PLTexMain)]], sampler mainSampler [[sampler(PLSamplerMain)]],
                                       texture2d<float> bumpMap [[texture(PLTexBump)]], sampler bumpSampler [[sampler(PLSamplerBump)]])
{
  return hypercolorFragment(in, false, true, frame, views, mat, mainTex, mainSampler, bumpMap, bumpSampler);
}

// ---------------------------------------------------------------------------------------------
// WigglyGraphite{Double,Single}Sided.shader: the pencil texture is a flip-book. The frame index steps 12 times a
// second (`ceil(fmod(_Time.y * 12, 6))`), each frame shifting u by one unit and the whole lookup scaled by 1.1,
// so the graphite grain jumps around like a hand-drawn line. Albedo is the vertex colour, lit as StandardSpecular
// with zero specular and smoothness (effectively Lambert). With AUDIO_REACTIVE the frame follows the beat instead.
// The vertex stage is `vs_brush_ex`.
// ---------------------------------------------------------------------------------------------

static inline float2 wigglyFlipbookUV(float2 uv, constant PLFrameUniforms& frame) {
  float anim;
  if (tbAudioReactive(frame)) {
    anim = ceil(fmod(frame.time.y * 3.0 + frame.beatOutput.x * 3.0, 6.0));
  } else {
    anim = ceil(fmod(frame.time.y * 12.0, 6.0));
  }
  uv.x += anim;
  uv.x *= 1.1;
  return uv;
}

fragment BrushOut fs_wigglygraphite_double(BrushVaryingEx in [[stage_in]], bool frontFacing [[front_facing]],
                                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                           constant PLViewUniforms* views [[buffer(PLBindView)]],
                                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                           texture2d<float> mainTex [[texture(PLTexMain)]],
                                           sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float alpha = mainTex.sample(mainSampler, wigglyFlipbookUV(in.uv, frame)).w * in.color.a;
  if (alpha < mat.cutoff) { discard_fragment(); }
  // `o.Normal.z *= IN.vface`: the normal of a back face is flipped.
  const float3 n = normalize(in.normalTb) * (frontFacing ? 1.0 : -1.0);
  const float3 rgb = surfStandardSpecular(in.color.rgb, float3(0.0), 0.0, float3(0.0), n, surfViewDir(views, in), frame);
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

fragment BrushOut fs_wigglygraphite_single(BrushVaryingEx in [[stage_in]],
                                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                           constant PLViewUniforms* views [[buffer(PLBindView)]],
                                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                           texture2d<float> mainTex [[texture(PLTexMain)]],
                                           sampler mainSampler [[sampler(PLSamplerMain)]])
{
  // The single-sided variant has no audio branch and no vface, and its "diffuse" map is `_MainTex` again: the
  // alpha is secondary.r * flip-book alpha * vertex alpha (`o.Alpha = tex * IN.color.a` truncates the float3 to .x).
  float2 scrollUV = in.uv;
  const float anim = ceil(fmod(frame.time.y * 12.0, 6.0));
  scrollUV.x += anim;
  scrollUV.x *= 1.1;
  const float3 secondary = mainTex.sample(mainSampler, in.uv).rgb;
  const float primary = mainTex.sample(mainSampler, scrollUV).w;
  const float alpha = (secondary * primary).x * in.color.a;
  if (alpha < mat.cutoff) { discard_fragment(); }
  const float3 n = normalize(in.normalTb);
  const float3 rgb = surfStandardSpecular(in.color.rgb, float3(0.0), 0.0, float3(0.0), n, surfViewDir(views, in), frame);
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// DiamondHull.shader (hull family): thin-film interference. The texture is a thickness map looked up by the rim
// term; the film (n = 1.3, 250..400 nm) reflects red, green and blue differently depending on the viewing
// angle, which tints the specular and the emissive rim. `Blend One One`, ZWrite Off, Cull Off, no fog.
// The material's SqueezeAmount, DisplacementAmount/Exponent and StretchDistortionExponent are not properties of this
// shader (DiamondHull.mat carries them as orphans), so there is no vertex displacement. The vertex stage is `vs_brush_ex`.
// ---------------------------------------------------------------------------------------------

// Amplitude reflection coefficient (s-polarized)
static inline float surfFilmRs(float n1, float n2, float cosI, float cosT) {
  return (n1 * cosI - n2 * cosT) / (n1 * cosI + n2 * cosT);
}
// Amplitude reflection coefficient (p-polarized)
static inline float surfFilmRp(float n1, float n2, float cosI, float cosT) {
  return (n2 * cosI - n1 * cosT) / (n1 * cosT + n2 * cosI);
}
// Amplitude transmission coefficient (s-polarized)
static inline float surfFilmTs(float n1, float n2, float cosI, float cosT) {
  return 2.0 * n1 * cosI / (n1 * cosI + n2 * cosT);
}
// Amplitude transmission coefficient (p-polarized)
static inline float surfFilmTp(float n1, float n2, float cosI, float cosT) {
  return 2.0 * n1 * cosI / (n1 * cosT + n2 * cosI);
}

// cos0 is the cosine of the incident angle, lambda the wavelength of the incident light in nm.
// http://www.gamedev.net/page/resources/_/technical/graphics-programming-and-theory/thin-film-interference-for-computer-graphics-r2962
static inline float surfThinFilmReflectance(float cos0, float lambda, float thickness, float n0, float n1, float n2) {
  // Phase change terms.
  const float d10 = n1 > n0 ? 0.0 : kSurfPi;
  const float d12 = n1 > n2 ? 0.0 : kSurfPi;
  const float delta = d10 + d12;

  // Cosine of the reflected angle.
  const float sin1 = (n0 / n1) * (n0 / n1) * (1.0 - cos0 * cos0);
  // Total internal reflection.
  if (sin1 > 1.0) { return 1.0; }
  const float cos1 = sqrt(1.0 - sin1);

  // Cosine of the final transmitted angle, i.e. cos(theta_2); the angle of the Fresnel term at the bottom interface.
  const float sin2 = (n0 / n2) * (n0 / n2) * (1.0 - cos0 * cos0);
  if (sin2 > 1.0) { return 1.0; }
  const float cos2 = sqrt(1.0 - sin2);

  // Reflection transmission amplitude Fresnel coefficients.
  const float alpha_s = surfFilmRs(n1, n0, cos1, cos0) * surfFilmRs(n1, n2, cos1, cos2);   // rho_10 * rho_12 (s)
  const float alpha_p = surfFilmRp(n1, n0, cos1, cos0) * surfFilmRp(n1, n2, cos1, cos2);   // rho_10 * rho_12 (p)
  const float beta_s = surfFilmTs(n0, n1, cos0, cos1) * surfFilmTs(n1, n2, cos1, cos2);    // tau_01 * tau_12 (s)
  const float beta_p = surfFilmTp(n0, n1, cos0, cos1) * surfFilmTp(n1, n2, cos1, cos2);    // tau_01 * tau_12 (p)

  // The phase term (phi).
  const float phi = (2.0 * kSurfPi / lambda) * (2.0 * n1 * thickness * cos1) + delta;

  // Transmitted intensity for the two polarizations.
  const float ts = beta_s * beta_s / (alpha_s * alpha_s - 2.0 * alpha_s * cos(phi) + 1.0);
  const float tp = beta_p * beta_p / (alpha_p * alpha_p - 2.0 * alpha_p * cos(phi) + 1.0);

  // Conservation of energy for transmission.
  const float beamRatio = (n2 * cos2) / (n0 * cos0);

  // Average over the polarizations (50% / 50%), then the reflected intensity.
  const float t = beamRatio * (ts + tp) / 2.0;
  return 1.0 - t;
}

/// `I` is the surface normal and `N` the view direction (upstream passes them in this order; only |I . N| is used).
static inline float3 surfGetDiffraction(float3 thickTex, float3 I, float3 N) {
  const float thicknessMin = 250.0;
  const float thicknessMax = 400.0;
  const float nmedium = 1.0;
  const float nfilm = 1.3;
  const float ninternal = 1.0;

  // Grazing views would divide by zero in the beam ratio.
  const float cos0 = max(abs(dot(I, N)), 1e-4);
  const float t = (thickTex[0] + thickTex[1] + thickTex[2]) / 3.0;
  const float thick = thicknessMin * (1.0 - t) + thicknessMax * t;

  const float red = surfThinFilmReflectance(cos0, 650.0, thick, nmedium, nfilm, ninternal);
  const float green = surfThinFilmReflectance(cos0, 510.0, thick, nmedium, nfilm, ninternal);
  const float blue = surfThinFilmReflectance(cos0, 475.0, thick, nmedium, nfilm, ninternal);
  return float3(red, green, blue);
}

fragment BrushOut fs_diamondhull(BrushVaryingEx in [[stage_in]],
                                 constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                 constant PLViewUniforms* views [[buffer(PLBindView)]],
                                 texture2d<float> mainTex [[texture(PLTexMain)]],
                                 sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float3 n = normalize(in.normalTb);
  const float3 v = surfViewDir(views, in);

  // Hardcode some shiny specular values
  const float smoothness = 0.8;
  const float3 albedo = in.color.rgb * 0.2;

  // Calculate rim
  float rim = 1.0 - abs(dot(v, n));
  rim *= 1.0 - pow(rim, 5.0);
  // Silhouettes (|n . v| < 0.1) are pushed to a rim of 150.
  rim = mix(rim, 150.0, 1.0 - saturate(abs(dot(v, n)) / 0.1));

  // The tangent-space normal of a surface shader starts at (0, 0, 1), so its x and y are 0 here. Unity v is up, the
  // texture rows run down.
  float3 diffraction = mainTex.sample(mainSampler, float2(rim + frame.time.x * 0.3, 1.0 - rim)).xyz;
  diffraction = surfGetDiffraction(diffraction, n, v);

  const float3 emission = rim * in.color.rgb * diffraction * 0.5 + rim * diffraction * 0.25;
  const float3 specular = in.color.rgb * clamp(diffraction, 0.0, 1.0);
  const float3 rgb = max(surfStandardSpecular(albedo, specular, smoothness, emission, n, v, frame), float3(0.0));

  const float3 added = min(rgb, float3(kHdrMax));
  if (brushAddsNothing(added)) { discard_fragment(); }
  return brushOut(float4(added, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// LightWire.shader: a tube with a bulb every half unit of u (the bulb vertices are pushed out along the normal, the
// surface there is emissive), three colours cycling blue, red, green and a light that chases along the wire
// (`bloomColor` at gain 0.7, so a lit bulb blows out to white). The rest of the wire is dark grey with a faint
// specular. With AUDIO_REACTIVE the chase follows the accumulated beat and the bulbs pulse with the kick.
// ---------------------------------------------------------------------------------------------

vertex BrushVaryingEx vs_lightwire(uint vid [[vertex_id]],
                                   uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                   device const uchar* verts [[buffer(PLBindVertices)]],
                                   constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                   constant PLViewUniforms* views [[buffer(PLBindView)]],
                                   constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                   constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  // Radius is stored in texcoord (used to be tangent.w)
  float radius = v.uv0.z;
  const float envelope = sin(fmod(v.uv0.x * 2.0, 1.0) * 3.14159);
  const float lights = envelope < 0.15 ? 1.0 : 0.0;
  radius *= 0.9;
  return surfVarying(v, v.position + v.normal * lights * radius, v.color, canvas, views, brushEye(dp, amp));
}

fragment BrushOut fs_lightwire(BrushVaryingEx in [[stage_in]],
                               constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                               constant PLViewUniforms* views [[buffer(PLBindView)]])
{
  const float u = in.uv0.x;
  const float envelope = sin(fmod(u * 2.0, 1.0) * 3.14159);
  const float lights = envelope < 0.1 ? 1.0 : 0.0;
  const float border = abs(envelope - 0.1) < 0.01 ? 0.0 : 1.0;
  float specular = 0.3 - lights * 0.15;
  const float smoothness = 0.3 + lights * 0.3;

  const bool audio = tbAudioReactive(frame);
  const float t = audio ? frame.beatOutputAccum.x * 10.0 : frame.time.w;

  float4 color = in.color;
  if (lights > 0.5) {
    const int colorindex = int(fmod(u * 2.0 + 0.5, 3.0));
    if (colorindex == 0) { color.rgb = color.rgb * float3(0.2, 0.2, 1.0); }
    else if (colorindex == 1) { color.rgb = color.rgb * float3(1.0, 0.2, 0.2); }
    else { color.rgb = color.rgb * float3(0.2, 1.0, 0.2); }

    const float lightindex = fmod(u * 2.0 + 0.5, 7.0);
    const float timeindex = fmod(t, 7.0);
    const float delta = abs(lightindex - timeindex);
    const float on = 1.0 - saturate(delta * 1.5);
    color = bloomColor(color * on, 0.7);
  }

  float3 albedo = (1.0 - lights) * color.rgb * 0.2;
  albedo *= border;
  specular *= border;

  if (audio) { color.rgb = color.rgb * 0.25 + color.rgb * frame.beatOutput.x * 0.75; }
  const float3 emission = lights * color.rgb;

  const float3 rgb = surfStandardSpecular(albedo, float3(specular), smoothness, emission,
                                          normalize(in.normalTb), surfViewDir(views, in), frame);
  return brushOut(float4(min(rgb, float3(kHdrMax)), 1.0), in.viewDepth);
}
