// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Shadows on the real world (ShadowPass.swift): opaque strokes are drawn into a depth map from an overhead light,
// then the real horizontal surfaces ARKit found (floor, tables) are drawn as invisible planes that only darken where
// that map says something stands above them. Over passthrough the darkening is premultiplied black with alpha, so
// the real table under a castle goes darker. Everything is in TB room space (decimetres, Unity axes).
//
// Bindings:
//   caster:   PLBindVertices  stroke vertex bytes (any family: position is the first packed_float3)
//             PLBindCanvas    PLCanvasUniforms (tbRoomFromCanvas)
//             PLBindMaterial  ShadowUniforms
//             PLBindDraw      uint vertex stride
//   receiver: PLBindVertices  ShadowReceiverVertex[] (setVertexBytes)
//             PLBindView      PLViewUniforms[2]
//             PLBindDraw      PLDrawParams
//             PLBindMaterial  ShadowUniforms (fragment)
//             texture PLTexMain the shadow map (depth2d)

#include <metal_stdlib>
#include "../../PlumeShaderTypes/include/PlumeShaderTypes.h"
using namespace metal;

#ifndef PL_FC_AMPLIFIED_DECLARED
#define PL_FC_AMPLIFIED_DECLARED
constant bool FC_AMPLIFIED [[function_constant(PLFCAmplified)]];
#endif

// Mirrored in Swift (ShadowPass.Uniforms): all float4x4 / float4.
struct ShadowUniforms {
  float4x4 lightClipFromTbRoom;
  float4 params;   // x strength (max darkening), y sharp filter radius (uv), z depth bias, w soft contact radius (uv)
};

struct ShadowReceiverVertex {
  float4 posTb;    // xyz TB room position, w 1
  float4 local;    // xy -1...1 across the surface rectangle (for the edge fade), zw rectangle half size in metres
};

vertex float4 vs_shadow_caster(uint vid [[vertex_id]],
                               device const uchar* verts [[buffer(PLBindVertices)]],
                               constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                               constant ShadowUniforms& su [[buffer(PLBindMaterial)]],
                               constant uint& stride [[buffer(PLBindDraw)]])
{
  const float3 p = float3(*reinterpret_cast<device const packed_float3*>(verts + ulong(vid) * ulong(stride)));
  return su.lightClipFromTbRoom * (canvas.tbRoomFromCanvas * float4(p, 1.0));
}

struct ShadowReceiverVarying {
  float4 position [[position]];
  float3 posTb;
  float4 local;
};

vertex ShadowReceiverVarying vs_shadow_receiver(uint vid [[vertex_id]],
                                                uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                                constant ShadowReceiverVertex* verts [[buffer(PLBindVertices)]],
                                                constant PLViewUniforms* views [[buffer(PLBindView)]],
                                                constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint eye = FC_AMPLIFIED ? amp : dp.eyeBase;
  ShadowReceiverVarying o;
  o.position = views[eye].clipFromTbRoom * verts[vid].posTb;
  o.posTb = verts[vid].posTb.xyz;
  o.local = verts[vid].local;
  return o;
}

fragment float4 fs_shadow_receiver(ShadowReceiverVarying in [[stage_in]],
                                   constant ShadowUniforms& su [[buffer(PLBindMaterial)]],
                                   depth2d<float> shadowMap [[texture(PLTexMain)]])
{
  constexpr sampler cmp(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
  const float4 lc = su.lightClipFromTbRoom * float4(in.posTb, 1.0);
  const float3 ndc = lc.xyz / lc.w;
  const float2 uv = float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
  if (any(uv < 0.0) || any(uv > 1.0)) { discard_fragment(); }
  const float ref = ndc.z - su.params.z;
  // Most of a table is in full light: five taps across the soft radius say so, and the pixel is done.
  const float w = su.params.w;
  const float quick = shadowMap.sample_compare(cmp, uv, ref)
    + shadowMap.sample_compare(cmp, uv + float2(w, w), ref) + shadowMap.sample_compare(cmp, uv + float2(-w, w), ref)
    + shadowMap.sample_compare(cmp, uv + float2(w, -w), ref) + shadowMap.sample_compare(cmp, uv + float2(-w, -w), ref);
  if (quick > 4.999) { discard_fragment(); }
  // Two filtered shadows: a sharper one (about a centimetre of penumbra) for the shape, and a wide soft one that
  // spreads a contact darkening around every base, whichever way the light falls.
  float sharp = 0.0, soft = 0.0;
  const float t = su.params.y * 0.5;
  const float tw = w * 0.5;
  for (int y = -2; y <= 2; ++y) {
    for (int x = -2; x <= 2; ++x) {
      sharp += shadowMap.sample_compare(cmp, uv + float2(x, y) * t, ref);
      soft += shadowMap.sample_compare(cmp, uv + float2(x, y) * tw, ref);
    }
  }
  const float shadow = max(1.0 - sharp / 25.0, 0.7 * (1.0 - soft / 25.0));
  // Detected planes stop short of real edges and drift a little: fade out over the last 4 cm of the rectangle.
  const float2 edgeM = (1.0 - abs(in.local.xy)) * in.local.zw;
  const float fade = smoothstep(0.0, 0.04, min(edgeM.x, edgeM.y));
  const float a = su.params.x * shadow * fade;
  if (a < 0.004) { discard_fragment(); }
  return float4(0.0, 0.0, 0.0, a);
}
