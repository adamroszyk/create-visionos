// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Hand palette pass (input-ui-tools-spec 4.6 and 5.4): the palette's quads, in world space, drawn into the drawable
// after the composite, so the palette never blooms. One vertex and one fragment function serve every quad; the mode
// in `params.x` picks what is drawn (PLPaletteMode): the panel texture, a rounded rectangle, the colour tab's
// saturation/value field and hue strip (procedural, so dragging them never needs a new texture), and a ring.
//
// Colour: inputs are gamma-space sRGB like everything the app authors; the pass converts to linear Display P3 the
// way the composite does and outputs premultiplied alpha. Where alpha is 0 nothing is written, color or depth, so
// the mixed-immersion rule (a pixel shows only with alpha > 0 and valid depth, ADR 0006) holds for the palette too.
//
// Helpers are prefixed `pal`: the command-line runtime compile concatenates every .metal file into one unit.

#include <metal_stdlib>
#include "../../PlumeShaderTypes/include/PlumeShaderTypes.h"
using namespace metal;

#ifndef PL_FC_AMPLIFIED_DECLARED
#define PL_FC_AMPLIFIED_DECLARED
constant bool FC_AMPLIFIED [[function_constant(PLFCAmplified)]];
#endif
constant bool FC_PALETTE_OETF [[function_constant(PLFCPaletteOETF)]];

struct PalVarying {
  float4 position [[position]];
  float2 uv;
  float4 color;
  float4 params;
  float4 extra;
};

vertex PalVarying vs_palette(uint vid [[vertex_id]],
                             uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                             device const PLPaletteVertex* verts [[buffer(PLBindVertices)]],
                             constant PLViewUniforms* views [[buffer(PLBindView)]],
                             constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const PLPaletteVertex v = verts[vid];
  const uint eye = FC_AMPLIFIED ? dp.eyeBase + amp : dp.eyeBase;
  PalVarying o;
  o.position = views[eye].clipFromWorld * float4(float3(v.position), 1.0);
  o.uv = float2(v.uv);
  o.color = float4(v.color);
  o.params = float4(v.params);
  o.extra = float4(v.extra);
  return o;
}

static inline float3 palDecode(float3 c) {
  const float3 lo = c / 12.92;
  const float3 hi = pow((c + 0.055) / 1.055, 2.4);
  return select(hi, lo, c <= 0.04045);
}

static inline float3 palEncode(float3 c) {
  c = max(c, 0.0);
  const float3 lo = c * 12.92;
  const float3 hi = 1.055 * pow(c, 1.0 / 2.4) - 0.055;
  return select(hi, lo, c <= 0.0031308);
}

// Linear sRGB -> linear Display P3 (the composite's matrix).
static inline float3 palToP3(float3 c) {
  return float3(dot(float3(0.8225, 0.1774, 0.0000), c),
                dot(float3(0.0332, 0.9669, 0.0000), c),
                dot(float3(0.0171, 0.0724, 0.9108), c));
}

static inline float3 palHSV(float h, float s, float v) {
  const float3 p = abs(fract(float3(h) + float3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
  return v * mix(float3(1.0), clamp(p - 1.0, 0.0, 1.0), s);
}

// Signed distance to a rounded rectangle centred on the origin (metres).
static inline float palRoundRect(float2 p, float2 hs, float r) {
  r = min(r, min(hs.x, hs.y));
  const float2 q = abs(p) - (hs - r);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// One pixel of anti-aliasing from the distance's screen-space derivative.
static inline float palCover(float sd) {
  return saturate(0.5 - sd / max(fwidth(sd), 1e-6));
}

fragment float4 fs_palette(PalVarying in [[stage_in]],
                           texture2d<float> panel [[texture(PLTexMain)]])
{
  constexpr sampler panelSampler(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear,
                                 max_anisotropy(4));
  const uint mode = uint(in.params.x + 0.5);
  const float2 hs = in.params.zw;
  const float2 p = (in.uv - 0.5) * 2.0 * hs;
  float4 c = in.color;
  float cover = 1.0;
  if (mode == PLPalTexture) {
    // CoreGraphics gives premultiplied alpha; undo it before the colour is decoded.
    const float4 t = panel.sample(panelSampler, in.uv);
    c.rgb = t.a > 1e-4 ? t.rgb / t.a : float3(0.0);
    c.a = t.a * in.color.a;
  } else if (mode == PLPalSolid) {
    cover = palCover(palRoundRect(p, hs, in.params.y));
  } else if (mode == PLPalField) {
    c = float4(palHSV(in.extra.x, in.uv.x, 1.0 - in.uv.y), in.color.a);
    cover = palCover(palRoundRect(p, hs, in.params.y));
  } else if (mode == PLPalHue) {
    c = float4(palHSV(in.uv.y, 1.0, 1.0), in.color.a);
    cover = palCover(palRoundRect(p, hs, in.params.y));
  } else if (mode == PLPalRing) {
    cover = palCover(abs(length(p) - in.params.y) - in.extra.x * 0.5);
  }
  const float a = c.a * cover;
  if (a < 0.004) { discard_fragment(); }
  float3 rgb = palToP3(palDecode(saturate(c.rgb)));
  if (FC_PALETTE_OETF) { rgb = palEncode(rgb); }
  return float4(rgb * a, a);
}
