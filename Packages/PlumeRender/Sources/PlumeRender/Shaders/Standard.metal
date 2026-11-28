// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// StandardDoubleSided / StandardSingleSided: the lit, normal-mapped, specular cut-out brushes (Ink, OilPaint,
// ThickPaint, WetPaint, DuctTape, Paper, Felt, Icing, ShinyHull, Leaves, ...). The catalog entries live in
// ShaderCatalog+Lighting.swift; both shaders use the stock `vs_brush_ex` vertex stage (Brush.metal).
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Assets/Resources/Brushes/Shared/Shaders/StandardDoubleSided.shader   desktop SubShader (LOD 400, `surf`)
//   Assets/Resources/Brushes/Shared/Shaders/StandardSingleSided.shader   the same with `Cull Back`, no VFACE
// and, for the lighting model those surface shaders compile to, Unity's built-in StandardSpecular path
// (UnityStandardBRDF.cginc `BRDF1_Unity_PBS` with `UNITY_COLORSPACE_GAMMA`, UnityPBSLighting.cginc
// `LightingStandardSpecular`), cross-checked against Tilt Brush's own dependency-free port of it,
// Support/GlTFShaders/include/SurfaceShader.glsl.
//
// What the surface shader does, in order:
//   albedo = tex.rgb * _Color.rgb * vertex.rgb;  alpha = tex.a * vertex.a;  discard when alpha < _Cutoff
//   Smoothness = _Shininess, Specular = _SpecColor, Normal = UnpackNormal(_BumpMap) (DS: Normal.z *= VFACE)
//   StandardSpecular: diffuse = albedo * (1 - max(spec)); Disney diffuse + GGX + Smith + Schlick, all in
//   GAMMA space (the specular term is square-rooted, the reflection fade is 1 - 0.28 r^3)
//   + ambient + SH light 1 + reflection probe, then fog.
//
// Deviations (each one is a stand-in for something Plume has not got yet):
//   * Reflection probe: upstream samples `threelight_reflection.exr` (not shipped). A sky-like gradient built from
//     the scene's ambient colour stands in for it (`stdEnvironment`), scaled by `frame.reflection.x`.
//   * Light 0 casts a hard shadow upstream (Standard environment); there are no shadows here.
//   * Light 1 is a "not important" per-vertex light, which Unity folds into spherical harmonics (diffuse only,
//     no specular): shaded with `SurfaceShader.glsl ShShaderWithSpec`'s model, N.L x (1 - luma(spec))^2.
//   * Single-sample scene pass: the cut-out is a `discard` at _Cutoff. The mobile LOD 201 mip sharpening
//     (`(a - cutoff) / max(2 fwidth(a), 1e-4) + 0.5`) is for alpha-to-coverage and `_MipScale` is never set upstream.
//   * `PrepForOds`, `TbVertToNative`, selection tint: identity here (see the porting guide).

#include "PlumeBrushCommon.h"

// ---------------------------------------------------------------------------------------------
// Standard BRDF pieces (UnityStandardBRDF.cginc / UnityStandardUtils.cginc)
// ---------------------------------------------------------------------------------------------

static inline float stdPow5(float x) { const float x2 = x * x; return x2 * x2 * x; }

// Disney diffuse: two Schlick Fresnel terms (UnityStandardBRDF.cginc DisneyDiffuse).
static inline float stdDisneyDiffuse(float nv, float nl, float lh, float perceptualRoughness) {
  const float fd90 = 0.5 + 2.0 * lh * lh * perceptualRoughness;
  const float lightScatter = 1.0 + (fd90 - 1.0) * stdPow5(1.0 - nl);
  const float viewScatter = 1.0 + (fd90 - 1.0) * stdPow5(1.0 - nv);
  return lightScatter * viewScatter;
}

// Joint Smith visibility for GGX, the cheap form Unity ships (includes the 1 / (4 nl nv) divisor).
static inline float stdSmithJointGGXVisibility(float nl, float nv, float roughness) {
  const float lambdaV = nl * (nv * (1.0 - roughness) + roughness);
  const float lambdaL = nv * (nl * (1.0 - roughness) + roughness);
  return 0.5 / (lambdaV + lambdaL + 1e-5);
}

static inline float stdGGX(float nh, float roughness) {
  const float a2 = roughness * roughness;
  const float d = (nh * a2 - nh) * nh + 1.0;
  return 0.31830988618 * a2 / (d * d + 1e-7);
}

// Schlick: F0 at normal incidence up to white at grazing; FresnelLerp fades to `f90` instead (the reflection term).
static inline float3 stdFresnel(float3 f0, float cosA) { return f0 + (1.0 - f0) * stdPow5(1.0 - cosA); }
static inline float3 stdFresnelLerp(float3 f0, float f90, float cosA) { return mix(f0, float3(f90), stdPow5(1.0 - cosA)); }

// Stand-in for the reflection probe: a gradient from a dark ground through a horizon to a sky, all derived from the
// scene's flat ambient colour, blurred towards the horizon colour as the surface gets rougher (Unity picks a higher
// mip of the cube: `perceptualRoughness * (1.7 - 0.7 * perceptualRoughness)`), scaled by the reflection intensity.
// `r` is the reflection vector in TB room space (y up).
static inline float3 stdEnvironment(float3 r, float perceptualRoughness, constant PLFrameUniforms& frame) {
  const float3 ambient = frame.ambientColor.rgb;
  const float3 sky = ambient * 1.0;
  const float3 horizon = ambient * 0.6;
  const float3 ground = ambient * 0.3;
  const float3 c = r.y > 0.0 ? mix(horizon, sky, r.y) : mix(horizon, ground, -r.y);
  const float blur = saturate(perceptualRoughness * (1.7 - 0.7 * perceptualRoughness));
  return mix(c, horizon, blur) * frame.reflection.x;
}

// ---------------------------------------------------------------------------------------------
// The shading of one fragment (shared by the DS and SS entry points)
// ---------------------------------------------------------------------------------------------

/// `BRDF1_Unity_PBS` for the main light + the flat ambient + the reflection probe, plus light 1 as spherical-harmonics
/// diffuse. `n` is the unit shading normal, `v` the unit direction towards the eye (both TB room).
static inline float3 stdShade(float3 n, float3 v, float3 albedo, float3 specColor, float smoothness,
                              constant PLFrameUniforms& frame) {
  // EnergyConservationBetweenDiffuseAndSpecular (monochrome): the diffuse colour loses what the specular takes.
  const float specStrength = max(specColor.r, max(specColor.g, specColor.b));
  const float oneMinusReflectivity = 1.0 - specStrength;
  const float3 diffColor = albedo * oneMinusReflectivity;

  const float perceptualRoughness = 1.0 - smoothness;
  const float roughness = max(perceptualRoughness * perceptualRoughness, 0.002);   // GGX at 0 would mean no specular

  const float3 l = frame.light0Dir.xyz;
  const float3 lightColor = frame.light0Color.rgb;
  const float3 ambient = frame.ambientColor.rgb;

  // A bump-mapped normal can face away from the eye: shift it back to visible (BRDF1_Unity_PBS).
  const float3 reflUVW = reflect(-v, n);
  const float shiftAmount = dot(n, v);
  const float3 nb = shiftAmount < 0.0 ? n + v * (-shiftAmount + 1e-5) : n;

  const float3 lightPlusView = l + v;
  const float3 halfDir = lightPlusView * rsqrt(max(0.001, dot(lightPlusView, lightPlusView)));   // Unity_SafeNormalize
  const float nv = saturate(dot(nb, v));
  const float nl = saturate(dot(nb, l));
  const float nh = saturate(dot(nb, halfDir));
  const float lh = saturate(dot(l, halfDir));

  const float diffuseTerm = stdDisneyDiffuse(nv, nl, lh, perceptualRoughness) * nl;

  // Torrance-Sparrow without the Fresnel (applied below). "Gamma space": the specular term is square-rooted.
  const float vis = stdSmithJointGGXVisibility(nl, nv, roughness);
  const float d = stdGGX(nh, roughness);
  float specularTerm = vis * d * 3.14159265359;
  specularTerm = sqrt(max(1e-4, specularTerm));
  specularTerm = max(0.0, specularTerm * nl);
  specularTerm *= (specColor.r + specColor.g + specColor.b) > 0.0 ? 1.0 : 0.0;   // true Lambert when there is no specular

  // 1 - 0.28 x^3 approximates (1 / (x^4 + 1))^(1 / 2.2) on [0, 1]: the gamma-space fade of the reflection.
  const float surfaceReduction = 1.0 - 0.28 * roughness * perceptualRoughness;
  const float grazingTerm = saturate(smoothness + (1.0 - oneMinusReflectivity));

  // Light 1 (spherical harmonics): diffuse only, scaled down by the specular like SurfaceShader.glsl ShShaderWithSpec.
  const float specGray = dot(specColor, float3(0.3, 0.59, 0.11));
  const float l1 = saturate(dot(n, frame.light1Dir.xyz)) * (1.0 - specGray);
  const float3 sh = frame.light1Color.rgb * l1;

  return diffColor * (ambient + sh + lightColor * diffuseTerm)
       + specularTerm * lightColor * stdFresnel(specColor, lh)
       + surfaceReduction * stdEnvironment(reflUVW, perceptualRoughness, frame) * stdFresnelLerp(specColor, grazingTerm, nv);
}

/// UnpackNormal for a texture holding the tangent-space normal in rg (z is rebuilt, like DXT5nm / BC5 maps).
static inline float3 stdUnpackNormal(float4 packedNormal) {
  float3 n;
  n.xy = packedNormal.xy * 2.0 - 1.0;
  n.z = sqrt(1.0 - saturate(dot(n.xy, n.xy)));
  return n;
}

static inline BrushOut stdFragment(BrushVaryingEx in, bool frontFacing, bool doubleSided,
                                   constant PLFrameUniforms& frame,
                                   constant PLViewUniforms* views,
                                   constant PLMaterialUniforms& mat,
                                   texture2d<float> mainTex, sampler mainSampler,
                                   texture2d<float> bumpMap, sampler bumpSampler)
{
  const float4 tex = mainTex.sample(mainSampler, in.uv);
  const float4 bump = bumpMap.sample(bumpSampler, in.uv);   // before the discard: helper lanes still need the derivatives

  // surf(): o.Alpha = tex.a * IN.color.a; `alphatest:_Cutoff` clips alpha - _Cutoff < 0.
  const float alpha = tex.a * in.color.a;
  if (alpha - mat.cutoff < 0.0) { discard_fragment(); }

  const float3 albedo = tex.rgb * mat.color.rgb * in.color.rgb;

  // o.Normal = UnpackNormal(_BumpMap); DS: o.Normal.z *= IN.vface (the back face is lit as if it faced the other way).
  float3 nTs = stdUnpackNormal(bump);
  if (doubleSided && !frontFacing) { nTs.z = -nTs.z; }

  // Tangent space -> TB room: worldBinormal = cross(worldNormal, worldTangent) * tangent.w.
  const float3 normal = normalize(in.normalTb + float3(1e-9));
  float3 tangent = in.tangentTb.xyz;
  float handedness = in.tangentTb.w;
  if (dot(tangent, tangent) < 1e-10) {
    // A family that stores no tangent (hulls): any frame will do, those materials have no normal map.
    tangent = cross(normal, abs(normal.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0));
    handedness = 1.0;
  }
  tangent = normalize(tangent);
  const float3 binormal = cross(normal, tangent) * handedness;
  const float3 n = normalize(tangent * nTs.x + binormal * nTs.y + normal * nTs.z);

  const float3 eye = views[in.eye].eyePosTbRoom.xyz;
  const float3 v = normalize(eye - in.posTb + float3(1e-9));

  float3 rgb = stdShade(n, v, albedo, mat.specColor.rgb, mat.shininess, frame);
  rgb = tbApplyFog(rgb, frame.fogColor.rgb, in.viewDepth, frame);
  return brushOut(float4(rgb, 1.0), in.viewDepth);   // UNITY_OPAQUE_ALPHA
}

// StandardDoubleSided: `Cull Off`, the back face's normal is flipped.
fragment BrushOut fs_standard_double(BrushVaryingEx in [[stage_in]], bool frontFacing [[front_facing]],
                                     constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                     constant PLViewUniforms* views [[buffer(PLBindView)]],
                                     constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                     texture2d<float> mainTex [[texture(PLTexMain)]],
                                     sampler mainSampler [[sampler(PLSamplerMain)]],
                                     texture2d<float> bumpMap [[texture(PLTexBump)]],
                                     sampler bumpSampler [[sampler(PLSamplerBump)]])
{
  return stdFragment(in, frontFacing, true, frame, views, mat, mainTex, mainSampler, bumpMap, bumpSampler);
}

// StandardSingleSided: `Cull Back` (the catalog pass), no VFACE.
fragment BrushOut fs_standard_single(BrushVaryingEx in [[stage_in]],
                                     constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                     constant PLViewUniforms* views [[buffer(PLBindView)]],
                                     constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                     texture2d<float> mainTex [[texture(PLTexMain)]],
                                     sampler mainSampler [[sampler(PLSamplerMain)]],
                                     texture2d<float> bumpMap [[texture(PLTexBump)]],
                                     sampler bumpSampler [[sampler(PLSamplerBump)]])
{
  return stdFragment(in, true, false, frame, views, mat, mainTex, mainSampler, bumpMap, bumpSampler);
}
