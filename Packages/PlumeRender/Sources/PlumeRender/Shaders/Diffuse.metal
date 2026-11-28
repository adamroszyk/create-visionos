// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Lambert surfaces and the shaders that share their plumbing: Diffuse (double and single sided,
// cut-out and opaque), FlatLit, the width-pinched markers (DoubleTaperedMarker, DoubleTaperedFlat),
// Petal, Blocks (Basic, Gem, Glass), Poly (Pbr opaque and blend), and the unlit cut-outs (Unlit,
// CelVinyl) whose only extra is fog. Entry points are `vs_diffuse*` / `fs_*`; the catalog entries
// live in ShaderCatalog+Diffuse.swift.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0; Poly
// Toolkit Copyright 2017 Google Inc., Apache-2.0):
//   Assets/Resources/Brushes/Shared/Shaders/DiffuseDoubleSided.shader, DiffuseSingleSided.shader,
//     DiffuseOpaqueDoubleSided.shader, DiffuseOpaqueSingleSided.shader, Unlit.shader
//   Assets/Resources/Brushes/Basic/DoubleTaperedMarker/DoubleTaperedMarker.shader
//   Assets/Resources/Brushes/Basic/DoubleTaperedFlat/DiffuseNoTextureDoubleSided.shader
//   Assets/Resources/Brushes/Basic/CelVinyl/CelVinyl.shader, Basic/Petal/Petal.shader
//   Assets/Resources/Brushes/Blocks/{BlocksPaper,BlocksGem,BlocksGlass}/*.shader
//   Assets/ThirdParty/TiltBrushToolkit/Materials/PbrOpaqueDoubleSided.shader, PbrBlendDoubleSided.shader
//   Assets/Shaders/FlatLit.shader
//   Support/GlTFShaders/include/SurfaceShader.glsl (Tilt Brush's own emulation of Unity's Standard
//     lighting, minus global illumination: the Standard-lit shaders here use it)
//
// LIGHTING
//   Lambert surfaces (`#pragma surface surf Lambert`) are albedo * tbLambertLight(n): ambient plus
//   light 0 and light 1 (Unity renders light 1 through spherical harmonics, which for a Lambert
//   surface is the same N.L). Double-sided shaders flip the normal on back faces (`o.Normal =
//   (0,0,vface)`), single-sided ones are drawn with `cull: .back`. Fog is applied to every lit
//   shader whose upstream has no `nofog`.
//   Standard-lit shaders (Petal, Blocks, Poly) need a specular term: `diffuseSurface*` below is
//   SurfaceShader.glsl. There is no reflection cube in Plume yet, so indirect specular is missing
//   (as in the glTF previews upstream).

#include "PlumeBrushCommon.h"

// ---------------------------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------------------------

/// normalize() that survives a zero vector (hull and tube caps can carry degenerate normals).
static inline float3 diffuseUnit(float3 v) { return v * rsqrt(max(dot(v, v), 1e-12)); }

static inline float diffusePow5(float x) { return x * x * x * x * x; }

/// UNITY_APPLY_FOG with the scene fog (a no-op when the environment has none).
static inline float3 diffuseFog(float3 rgb, float viewDepth, constant PLFrameUniforms& frame) {
  return tbApplyFog(rgb, frame.fogColor.rgb, viewDepth, frame);
}

/// The unit vector from the shaded point to the eye of this fragment, TB room.
static inline float3 diffuseEyeDir(constant PLViewUniforms* views, uint eye, float3 posTb) {
  return diffuseUnit(views[eye].eyePosTbRoom.xyz - posTb);
}

/// `#pragma surface ... Lambert`: albedo * (ambient + light0 * N.L0 + light1 * N.L1).
static inline float3 diffuseLambert(float3 albedo, float3 nTb, constant PLFrameUniforms& frame) {
  return albedo * tbLambertLight(nTb, frame);
}

// --- SurfaceShader.glsl: Unity's Standard BRDF, per light, gamma colour space -----------------

static inline float3 diffuseSurfaceInternal(float3 n, float3 l, float3 v, float3 lightColor, float3 diffuseColor,
                                            float3 specularColor, float perceptualRoughness) {
  const float nl = saturate(dot(n, l));
  const float nv = abs(dot(n, v));
  const float3 h = diffuseUnit(l + v);
  const float nh = saturate(dot(n, h));
  const float lh = saturate(dot(l, h));

  // DisneyDiffuseTerm
  const float fd90 = 0.5 + 2.0 * lh * lh * perceptualRoughness;
  const float lightScatter = 1.0 + (fd90 - 1.0) * diffusePow5(1.0 - nl);
  const float viewScatter = 1.0 + (fd90 - 1.0) * diffusePow5(1.0 - nv);
  const float diffuseTerm = nl * lightScatter * viewScatter;

  if (length(specularColor) < 1e-5) { return diffuseColor * (lightColor * diffuseTerm); }

  const float roughness = perceptualRoughness * perceptualRoughness;
  // SmithJointVisibilityTerm and GgxDistributionTerm (the reference names them the other way round).
  const float lambdaV = nl * mix(nv, 1.0, roughness);
  const float lambdaL = nv * mix(nl, 1.0, roughness);
  const float visibility = 0.5 / (lambdaV + lambdaL + 1e-5);
  const float a2 = roughness * roughness;
  const float d = (nh * a2 - nh) * nh + 1.0;
  const float distribution = (1.0 / M_PI_F) * a2 / (d * d + 1e-7);
  float specularTerm = visibility * distribution * M_PI_F;
  specularTerm = sqrt(max(1e-4, specularTerm));   // gamma-space rendering
  specularTerm *= nl;

  const float3 fresnel = specularColor + (float3(1.0) - specularColor) * diffusePow5(1.0 - lh);
  return lightColor * (diffuseTerm * diffuseColor + specularTerm * fresnel);
}

/// StandardSpecular setup: albedo is scaled by one minus the strongest specular channel.
static inline float3 diffuseSurfaceSpecGloss(float3 n, float3 l, float3 v, float3 lightColor, float3 albedo,
                                             float3 specularColor, float gloss) {
  const float oneMinusSpecular = 1.0 - saturate(max(specularColor.r, max(specularColor.g, specularColor.b)));
  return diffuseSurfaceInternal(n, l, v, lightColor, albedo * oneMinusSpecular, specularColor, 1.0 - gloss);
}

/// Standard (metallic) setup. Gamma-space dielectric specular is 0.2209 (unity_ColorSpaceDielectricSpec).
static inline float3 diffuseSurfaceMetallic(float3 n, float3 l, float3 v, float3 lightColor, float3 albedo,
                                            float metallic, float perceptualRoughness) {
  const float3 specularColor = mix(float3(0.220916301), albedo, metallic);
  const float oneMinusReflectivity = (1.0 - 0.220916301) - metallic * (1.0 - 0.220916301);
  return diffuseSurfaceInternal(n, l, v, lightColor, albedo * oneMinusReflectivity, specularColor, perceptualRoughness);
}

/// ShShaderWithSpec: light 1 reaches Unity surfaces through SH, which is not energy preserving.
static inline float3 diffuseSurfaceSh(float3 n, float3 l, float3 lightColor, float3 diffuseColor, float3 specularColor) {
  const float specularGray = dot(specularColor, float3(0.3, 0.59, 0.11));
  const float shIntensity = (1.0 - specularGray) * (1.0 - specularGray);
  return diffuseColor * lightColor * saturate(dot(n, l)) * shIntensity;
}

/// StandardSpecular surface lit by the scene rig (light 0 direct, light 1 SH, ambient).
static inline float3 diffuseStandardSpecular(float3 n, float3 v, float3 albedo, float3 specularColor, float gloss,
                                             constant PLFrameUniforms& frame) {
  return diffuseSurfaceSpecGloss(n, frame.light0Dir.xyz, v, frame.light0Color.rgb, albedo, specularColor, gloss)
       + diffuseSurfaceSh(n, frame.light1Dir.xyz, frame.light1Color.rgb, albedo, specularColor)
       + albedo * frame.ambientColor.rgb;
}

// ---------------------------------------------------------------------------------------------
// Vertex stages
// ---------------------------------------------------------------------------------------------

// The common stage: BrushVaryingEx with the vertex colour untouched (upstream `v.color = TbVertToNative(v.color)`).
vertex BrushVaryingEx vs_diffuse(uint vid [[vertex_id]],
                                 uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                 device const uchar* verts [[buffer(PLBindVertices)]],
                                 constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                 constant PLViewUniforms* views [[buffer(PLBindView)]],
                                 constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                 constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                 constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  return brushMakeVarying(v, brushToTb(canvas, v.position), v.color, canvas, views, brushEye(dp, amp));
}

// DoubleTaperedMarker.shader:60-68, DiffuseNoTextureDoubleSided.shader:55-65: the strip is generated at full
// width and this stage pinches it. `uv1` is the vector from the centre line to the vertex (FlatGeometryBrush,
// `m_bOffsetInTexcoord1`); `uv0.x` runs 0...1 along a segment, so both ends collapse to the centre line.
vertex BrushVaryingEx vs_diffuse_taper(uint vid [[vertex_id]],
                                       uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                       device const uchar* verts [[buffer(PLBindVertices)]],
                                       constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                       constant PLViewUniforms* views [[buffer(PLBindView)]],
                                       constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                       constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                       constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const float envelope = sin(v.uv0.x * 3.14159);
  const float widthMultiplier = 1.0 - envelope;
  const float3 pinched = v.position - v.uv1.xyz * widthMultiplier;
  return brushMakeVarying(v, brushToTb(canvas, pinched), v.color, canvas, views, brushEye(dp, amp));
}

// BlocksGem.shader:117-121: the voronoi cells are computed in the mesh's local space, so the stage hands
// the untransformed position to the fragment in uv1 (Blocks meshes carry no texcoord1).
vertex BrushVaryingEx vs_blocks_gem(uint vid [[vertex_id]],
                                    uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                    device const uchar* verts [[buffer(PLBindVertices)]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                    constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                    constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  BrushVaryingEx o = brushMakeVarying(v, brushToTb(canvas, v.position), v.color, canvas, views, brushEye(dp, amp));
  o.uv1 = float4(v.position, 0.0);
  return o;
}

// ---------------------------------------------------------------------------------------------
// Diffuse family
// ---------------------------------------------------------------------------------------------

// DiffuseDoubleSided / DiffuseSingleSided (cut-out, textured) and DiffuseOpaqueDoubleSided /
// DiffuseOpaqueSingleSided / DiffuseNoTextureDoubleSided (vertex colour only), one fragment:
//   c = tex2D(_MainTex, uv) * _Color; Albedo = c.rgb * vertexColor.rgb; Alpha = c.a * vertexColor.a;
//   cut-out: discard when Alpha < _Cutoff; output alpha 1; Lambert.
// Flags: PLMatCutout (alpha test), PLMatShaderFlag0 (double sided: `o.Normal = float3(0, 0, vface)`).
// The opaque shaders ignore the vertex alpha. A brush without a texture binds 1x1 white.
fragment BrushOut fs_diffuse(BrushVaryingEx in [[stage_in]],
                             bool frontFacing [[front_facing]],
                             constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                             constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                             texture2d<float> mainTex [[texture(PLTexMain)]],
                             sampler mainSampler [[sampler(PLSamplerMain)]])
{
  float4 c = mat.color;
  if (matFlag(mat, PLMatTextured)) { c *= mainTex.sample(mainSampler, in.uv); }
  const float3 albedo = c.rgb * in.color.rgb;
  if (matFlag(mat, PLMatCutout) && c.a * in.color.a < mat.cutoff) { discard_fragment(); }

  float3 n = diffuseUnit(in.normalTb);
  if (matFlag(mat, PLMatShaderFlag0) && !frontFacing) { n = -n; }
  const float3 rgb = diffuseFog(diffuseLambert(albedo, n, frame), in.viewDepth, frame);
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// FlatLit.shader ("3D Printing Brush"): the geometry shader gives every triangle its own normal; here it is
// the screen-space derivative of the position, which is the same flat normal for front faces (the pass is
// `Cull Back`). Blinn-Phong for light 0, SH for the rest (halved), tinted by the vertex colour.
// Upstream blends SrcAlpha/OneMinusSrcAlpha; the stroke alpha is always 1 and a printable solid must write
// depth, so the catalog draws it opaque.
fragment BrushOut fs_flatlit(BrushVaryingEx in [[stage_in]],
                             constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                             constant PLViewUniforms* views [[buffer(PLBindView)]],
                             constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                             texture2d<float> mainTex [[texture(PLTexMain)]],
                             sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float smoothness = matF(mat, 0);
  const float metallic = matF(mat, 1);
  const float3 n = diffuseUnit(cross(dfdx(in.posTb), dfdy(in.posTb)));
  const float3 l = diffuseUnit(frame.light0Dir.xyz);
  const float3 v = diffuseEyeDir(views, in.eye, in.posTb);
  const float3 h = diffuseUnit(l + v);
  const float nDotL = saturate(dot(n, l));

  const float3 albedo = mainTex.sample(mainSampler, in.uv).rgb * (1.0 - metallic);
  const float3 specularTint = albedo * metallic;
  const float3 lightColor = frame.light0Color.rgb;
  const float3 diffuse = albedo * lightColor * nDotL;
  const float3 specular = specularTint * lightColor * pow(saturate(dot(h, n)), smoothness * 100.0);
  // ShadeSH9(normal): ambient plus the second light, "reduced to minimize double counting".
  const float3 sh = frame.ambientColor.rgb + frame.light1Color.rgb * saturate(dot(n, diffuseUnit(frame.light1Dir.xyz)));
  const float3 lighting = diffuse + specular + sh * 0.5;
  return brushOut(float4(lighting * in.color.rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Unlit family
// ---------------------------------------------------------------------------------------------

// DoubleTaperedMarker.shader:73-80: vertex colour, fog, alpha 1 (the pinch is in vs_diffuse_taper).
fragment BrushOut fs_doubletaperedmarker(BrushVaryingEx in [[stage_in]],
                                         constant PLFrameUniforms& frame [[buffer(PLBindFrame)]])
{
  return brushOut(float4(diffuseFog(in.color.rgb, in.viewDepth, frame), 1.0), in.viewDepth);
}

// Unlit.shader:60-71: the fog mixes the vertex colour BEFORE the texture multiplies it, then the cut-out test
// on the result (`Cull Off`; `_Color` is not declared).
fragment BrushOut fs_unlit(BrushVaryingEx in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                           texture2d<float> mainTex [[texture(PLTexMain)]],
                           sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 fogged = float4(diffuseFog(in.color.rgb, in.viewDepth, frame), in.color.a);
  const float4 c = mainTex.sample(mainSampler, in.uv) * fogged;
  if (c.a < mat.cutoff) { discard_fragment(); }
  return brushOut(float4(c.rgb, 1.0), in.viewDepth);
}

// CelVinyl.shader:60-69: like Unlit, but the fog is applied to the textured colour. `_Color`, `_CelThreshold`
// and `_OutlineWidth` are not read by the shader (the .mat values are orphans), only `_Cutoff` (0.554).
fragment BrushOut fs_celvinyl(BrushVaryingEx in [[stage_in]],
                              constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                              constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                              texture2d<float> mainTex [[texture(PLTexMain)]],
                              sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 tex = mainTex.sample(mainSampler, in.uv) * in.color;
  if (tex.a < mat.cutoff) { discard_fragment(); }
  return brushOut(float4(diffuseFog(tex.rgb, in.viewDepth, frame), 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Petal
// ---------------------------------------------------------------------------------------------

// Petal.shader:36-54, StandardSpecular. The petal's displacement is CPU geometry (TubeBrush shape modifier 5);
// the shader only darkens towards the centre line (uv.x = 0) and, on the inside (back faces), by `fAO`.
// The normal is NOT flipped on back faces: the surface shader never writes `o.Normal`.
// Params: Shininess (0.3), SpecColor (0.5, 0.5, 0.5).
fragment BrushOut fs_petal(BrushVaryingEx in [[stage_in]],
                           bool frontFacing [[front_facing]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLViewUniforms* views [[buffer(PLBindView)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const float3 darker = in.color.rgb * 0.6;
  const float3 finalColor = mix(in.color.rgb, darker, 1.0 - in.uv0.x);
  const float fAO = frontFacing ? 1.0 : 0.5 * in.uv0.x;

  const float3 n = diffuseUnit(in.normalTb);
  const float3 v = diffuseEyeDir(views, in.eye, in.posTb);
  const float3 rgb = diffuseStandardSpecular(n, v, finalColor * fAO, matC(mat, 0).rgb * fAO, matF(mat, 0), frame);
  return brushOut(float4(diffuseFog(rgb, in.viewDepth, frame), 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Blocks
// ---------------------------------------------------------------------------------------------

// BlocksPaper.shader (Blocks/Basic): StandardSpecular, albedo = _Color * vertex colour, `Cull Back`.
fragment BrushOut fs_blocks_paper(BrushVaryingEx in [[stage_in]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                  constant PLViewUniforms* views [[buffer(PLBindView)]],
                                  constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const float3 n = diffuseUnit(in.normalTb);
  const float3 v = diffuseEyeDir(views, in.eye, in.posTb);
  const float3 rgb = diffuseStandardSpecular(n, v, mat.color.rgb * in.color.rgb, mat.specColor.rgb, mat.shininess, frame);
  return brushOut(float4(diffuseFog(rgb, in.viewDepth, frame), 1.0), in.viewDepth);
}

// BlocksGem.shader:46-113: Voronoi cells in local space (Scrawk's GPU-Voronoi-Noise, MIT) perturb the normal and
// colour a fake diffraction ramp on the specular colour. Albedo is 0: only specular and the rim emission remain.
static inline float3 diffuseMod3(float3 x, float y) { return x - y * floor(x / y); }
static inline float3 diffusePermutation(float3 x) { return diffuseMod3((34.0 * x + 1.0) * x, 289.0); }

static inline float2 diffuseVoronoi(float3 P, float jitter) {
  const float k = 0.142857142857;    // 1/7
  const float ko = 0.428571428571;   // 3/7
  const float3 Pi = diffuseMod3(floor(P), 289.0);
  const float3 Pf = fract(P);
  const float3 oi = float3(-1.0, 0.0, 1.0);
  const float3 offs = float3(-0.5, 0.5, 1.5);
  const float3 px = diffusePermutation(Pi.x + oi);
  const float3 py = diffusePermutation(Pi.y + oi);
  float2 F = float2(1e6);
  for (int i = 0; i < 3; i++) {
    for (int j = 0; j < 3; j++) {
      float3 p = diffusePermutation(px[i] + py[j] + Pi.z + oi);
      const float3 ox = fract(p * k) - ko;
      const float3 oy = diffuseMod3(floor(p * k), 7.0) * k - ko;
      p = diffusePermutation(p);
      const float3 oz = fract(p * k) - ko;
      const float3 dx = Pf.x - offs[i] + jitter * ox;
      const float3 dy = Pf.y - offs[j] + jitter * oy;
      const float3 dz = Pf.z - offs + jitter * oz;
      const float3 d = dx * dx + dy * dy + dz * dz;   // squared distances to three feature points
      for (int m = 0; m < 3; m++) {
        if (d[m] < F[0]) { F[1] = F[0]; F[0] = d[m]; }
        else if (d[m] < F[1]) { F[1] = d[m]; }
      }
    }
  }
  return F;
}

// `Blend One SrcAlpha`, but surface shaders force the final alpha to 1 (UNITY_OPAQUE_ALPHA), so the result is
// added to what is behind. `nofog`.
// Params: Frequency (1), Jitter (1), RimIntensity (0.2), RimPower (5), Shininess (0.8).
fragment BrushOut fs_blocks_gem(BrushVaryingEx in [[stage_in]],
                                constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                constant PLViewUniforms* views [[buffer(PLBindView)]],
                                constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const float kPerturbIntensity = 10.0;
  const float2 F = diffuseVoronoi(in.uv1.xyz * matF(mat, 0), matF(mat, 1)) * 0.5;
  const float gem = F.y - F.x;

  // o.Normal is tangent space: (0,0,1) plus the screen-space slope of the cells (upstream swaps x and y).
  const float3 nt = float3(0.0, 0.0, 1.0) + kPerturbIntensity * float3(dfdy(gem), dfdx(gem), 0.0);
  const float3 n0 = diffuseUnit(in.normalTb);
  const float3 t = in.tangentTb.xyz;
  const float3 b = cross(n0, t) * in.tangentTb.w;
  const float3 nPerturbed = t * nt.x + b * nt.y + n0 * nt.z;   // not normalised: the rim uses it as is
  const float3 n = diffuseUnit(nPerturbed);
  const float3 v = diffuseEyeDir(views, in.eye, in.posTb);

  // "Artificial diffraction highlights to simulate what I see in blocks."
  const float3 refl = clamp(reflect(-v, n) + gem, -1.0, 1.0);
  const float3 colorRamp = float3(1.0, 0.3, 0.0) * sin(refl.x * 30.0) + float3(0.0, 1.0, 0.5) * cos(refl.y * 37.77)
                         + float3(0.0, 0.0, 1.0) * sin(refl.z * 43.33);
  // Upstream scales the ramp by 0.1 because an environment map supplies the brightness; Plume has no
  // reflection cube yet, so the ramp is boosted to 0.5 like the glTF preview upstream does.
  const float3 specularColor = mat.color.rgb + colorRamp * 0.5;
  const float3 lit = diffuseSurfaceSpecGloss(n, frame.light0Dir.xyz, v, frame.light0Color.rgb, float3(0.0),
                                             specularColor, matF(mat, 4));
  const float rim = pow(1.0 - saturate(dot(v, nPerturbed)), matF(mat, 3)) * matF(mat, 2);
  return brushOut(float4(lit + rim, 1.0), in.viewDepth);
}

// BlocksGlass.shader:41-61: specular colour = _Color, rim emission, back faces dimmed to a quarter. `Blend One
// SrcAlpha` (alpha 1, see the Gem), `Cull Off`, `nofog`. Params: RimIntensity (0.2), RimPower (5), Shininess (0.8).
fragment BrushOut fs_blocks_glass(BrushVaryingEx in [[stage_in]],
                                  bool frontFacing [[front_facing]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                  constant PLViewUniforms* views [[buffer(PLBindView)]],
                                  constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  float3 n = diffuseUnit(in.normalTb);
  float backfaceDimming = 1.0;
  if (!frontFacing) { n = -n; backfaceDimming = 0.25; }
  const float3 v = diffuseEyeDir(views, in.eye, in.posTb);
  const float3 lit = diffuseSurfaceSpecGloss(n, frame.light0Dir.xyz, v, frame.light0Color.rgb, float3(0.0),
                                             mat.color.rgb * backfaceDimming, matF(mat, 2));
  const float rim = pow(1.0 - saturate(dot(v, n)), matF(mat, 1)) * matF(mat, 0) * backfaceDimming;
  return brushOut(float4(lit + rim, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Poly (glTF metallic-roughness)
// ---------------------------------------------------------------------------------------------

// PbrOpaqueDoubleSided.shader / PbrBlendDoubleSided.shader: albedo = BaseColorTex * BaseColorFactor * vertex
// colour, metallic and smoothness (1 - roughness) from the factors, normal flipped on back faces. Lit like the
// glTF reference (PbrTemplate fragment): both lights through the full BRDF, flat ambient on the albedo.
// PLMatShaderFlag0 = blend (`alpha:blend`: output alpha is the base colour alpha, otherwise 1).
// Params: MetallicFactor (1), RoughnessFactor (1), colour BaseColorFactor (1,1,1,1), texture BaseColorTex.
fragment BrushOut fs_pbr(BrushVaryingEx in [[stage_in]],
                         bool frontFacing [[front_facing]],
                         constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                         constant PLViewUniforms* views [[buffer(PLBindView)]],
                         constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                         texture2d<float> baseColorTex [[texture(PLTexExtra0)]],
                         sampler baseColorSampler [[sampler(PLSamplerExtra0)]])
{
  const float4 c = baseColorTex.sample(baseColorSampler, in.uv) * matC(mat, 0) * in.color;
  float3 n = diffuseUnit(in.normalTb);
  if (!frontFacing) { n = -n; }
  const float3 v = diffuseEyeDir(views, in.eye, in.posTb);
  const float metallic = matF(mat, 0);
  const float perceptualRoughness = matF(mat, 1);
  const float3 rgb = diffuseSurfaceMetallic(n, frame.light0Dir.xyz, v, frame.light0Color.rgb, c.rgb, metallic, perceptualRoughness)
                   + diffuseSurfaceMetallic(n, frame.light1Dir.xyz, v, frame.light1Color.rgb, c.rgb, metallic, perceptualRoughness)
                   + c.rgb * frame.ambientColor.rgb;
  const float alpha = matFlag(mat, PLMatShaderFlag0) ? c.a : 1.0;
  return brushOut(float4(diffuseFog(rgb, in.viewDepth, frame), alpha), in.viewDepth);
}

// Plume's procedural pieces ("Plume/Kit", StrokeKit/Castle): Lambert in the vertex colour plus a soft sky/ground
// fill, so faces turned away from both lights still read their colour, and lit windows. A vertex alpha below 1
// marks an emissive face (windows, lanterns): it glows warm by `1 - alpha` as the scene light dims, so windows stay
// dark by day and light up at dusk and night. Opaque, `Cull Back`; output alpha 1.
fragment BrushOut fs_kit(BrushVaryingEx in [[stage_in]],
                         constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                         constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const float3 albedo = mat.color.rgb * in.color.rgb;
  const float3 n = diffuseUnit(in.normalTb);
  const float3 light = tbLambertLight(n, frame);
  // Hemisphere fill from the ambient colour: a little more from above than from below.
  const float3 fill = frame.ambientColor.rgb * (0.18 + 0.14 * n.y);
  float3 rgb = albedo * (light + fill);
  const float emissive = saturate(1.0 - in.color.a);
  if (emissive > 0.0) {
    const float day = saturate(dot(frame.ambientColor.rgb + frame.light0Color.rgb, float3(0.3, 0.5, 0.2)) / 1.1);
    const float glow = emissive * saturate(1.15 - day);
    rgb = mix(rgb, float3(1.0, 0.76, 0.40) * 1.35, glow);
  }
  return brushOut(float4(diffuseFog(rgb, in.viewDepth, frame), 1.0), in.viewDepth);
}
