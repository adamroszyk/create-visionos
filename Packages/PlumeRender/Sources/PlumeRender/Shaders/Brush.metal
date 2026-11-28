// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Brush shaders: vertex pulling for every StrokeKit vertex family and one flag-driven fragment
// stage (renderer-spec section 2.1; this is the spec's `Fallback.metal` grown into the wave-0
// "textured fragment", docs/gap-analysis/01a-brush-materials-sprites.md section 4.3).
// Scene colour is gamma-space (ADR 0006): vertex colours and textures are sampled raw, lighting and
// blending act on gamma values like upstream (Assets/Shaders/Include/Brush.cginc `TbVertToNative`).
//
// What the fragment does per material (PLMaterialFlags, filled by BrushMaterialTable from the
// Unity shader of each brush, never from the blend mode):
//   textured   c = vertex colour * _MainTex            (Unlit, Diffuse, Standard, additive sprites)
//   tint       c *= _Color                              (Diffuse/Standard materials, e.g. DuctTape)
//   cutout     discard when c.a < _Cutoff               (Unlit.shader:73-77, DiffuseDoubleSided.shader:64-72,
//                                                        AdditiveCutout.shader; depth is written)
//   opaqueAlpha alpha = 1 after the test                 (cut-out and opaque materials)
//   lit        placeholder half-Lambert; unlit brushes (Marker, CelVinyl, Wire, ...) skip it
//   premultRGB rgb *= alpha                              (Bloom.shader:64, Additive.shader:76, `One One`)
//   skipEmpty  additive fragments that add nothing are discarded so they do not claim glow depth
//   bloom      c = bloomColor(vertex colour, _EmissionGain)  HDR emissive boost, values far above 1
//              (Brush.cginc:26-37; Bloom.shader:64). Upstream runs it in the vertex stage on the
//              vertex colour; here it runs per fragment on the interpolated colour, which is the
//              same for the constant-colour strokes it is used on (only a pressure alpha ramp
//              inside one quad interpolates pow(a, 2.2) differently from pow(interpolated a)).
//
// Cut-outs use `discard_fragment()` because the scene pass is single-sample. With MSAA (RND-17)
// switch them to alpha-to-coverage with the upstream LOD 201 sharpening
// (StandardDoubleSided.shader:147): a' = (a - _Cutoff) / max(2 * fwidth(a), 1e-4) + 0.5, and note
// that upstream's `_MipScale` is never declared, so it is 0 (01a section 4.4).
//
// Particles (family D, GeniusParticles) have their own vertex and fragment stage in Particles.metal
// (camera-facing billboards, spread, per-brush animation and sprite recipes); the pipeline factory
// picks vs_particle/fs_particle for that family. `vs_brush` still reads family D for completeness.

#include "PlumeBrushCommon.h"

vertex BrushVarying vs_brush(uint vid [[vertex_id]],
                             uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                             device const uchar* verts [[buffer(PLBindVertices)]],
                             constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                             constant PLViewUniforms* views [[buffer(PLBindView)]],
                             constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                             constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const uint eye = brushEye(dp, amp);

  const float3 posTb = brushToTb(canvas, v.position);

  BrushVarying o;
  o.position = views[eye].clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(v.color, canvas);
  o.normalTb = brushDirToTb(canvas, v.normal);
  o.uv = float2(v.uv0.x, 1.0 - v.uv0.y);
  o.viewDepth = o.position.w;
  o.eye = eye;
  return o;
}

// The same vertex stage with the superset varying (BrushVaryingEx): the starting point of every
// shader whose fragment needs more than colour, normal and uv, and whose vertex stage animates nothing.
vertex BrushVaryingEx vs_brush_ex(uint vid [[vertex_id]],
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

fragment BrushOut fs_brush(BrushVarying in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                           texture2d<float> mainTex [[texture(PLTexMain)]],
                           sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const uint flags = mat.flags;
  float4 c = in.color;
  if ((flags & PLMatBloom) != 0u) { c = bloomColor(c, mat.emissionGain); }
  if ((flags & PLMatTextured) != 0u) { c *= mainTex.sample(mainSampler, in.uv); }
  if ((flags & PLMatTint) != 0u) { c *= mat.color; }

  if ((flags & PLMatCutout) != 0u && c.a < mat.cutoff) { discard_fragment(); }
  if ((flags & PLMatOpaqueAlpha) != 0u) { c.a = 1.0; }

  float3 rgb = c.rgb;
  if ((flags & PLMatLit) != 0u) {
    // Gentle key light so lit strokes read as 3D until the real lighting port lands (BRR-07/08).
    const float3 n = normalize(in.normalTb + float3(1e-6));
    const float ndl = saturate(dot(n, normalize(frame.light0Dir.xyz)) * 0.5 + 0.5);
    rgb *= mix(0.55, 1.0, ndl);
  }
  if ((flags & PLMatPremultRGB) != 0u) { rgb *= c.a; }
  if ((flags & PLMatBloom) != 0u) { rgb = min(rgb, float3(kHdrMax)); }
  if ((flags & PLMatSkipEmpty) != 0u) {
    // What the blend adds: rgb (One One, already premultiplied) or rgb * a (SrcAlpha One).
    const float3 added = (flags & PLMatPremultRGB) != 0u ? rgb : rgb * c.a;
    if (max(added.r, max(added.g, added.b)) < (1.0 / 2048.0)) { discard_fragment(); }
  }

  BrushOut o;
  o.color = float4(rgb, c.a);
  if (FC_GLOW_OUT) { o.glow = in.viewDepth; }
  return o;
}
