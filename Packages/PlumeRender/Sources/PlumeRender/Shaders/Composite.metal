// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Composite pass (renderer-spec section 4.7): Sonic Ether bloom lerp, hard clip, sRGB EOTF,
// sRGB -> Display P3, mixed-immersion glow policy and glow depth. The bloom octaves are built by
// Bloom.metal in the physical texel space of `hdr`, which is also this pass's [[position]] space.

#include <metal_stdlib>
#include "../../PlumeShaderTypes/include/PlumeShaderTypes.h"
using namespace metal;

constant bool FC_MANUAL_OETF [[function_constant(PLFCManualOETF)]];
// Declared once even when the runtime-compile fallback concatenates every .metal file into one
// translation unit (a second declaration would reuse function-constant index 14).
#ifndef PL_FC_AMPLIFIED_DECLARED
#define PL_FC_AMPLIFIED_DECLARED
constant bool FC_AMPLIFIED [[function_constant(PLFCAmplified)]];
#endif

struct FSVarying {
  float4 position [[position]];
  uint   amp [[flat]];
};

vertex FSVarying vs_fullscreen(uint vid [[vertex_id]],
                               uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]])
{
  const float2 p = float2(float((vid << 1) & 2u), float(vid & 2u));   // (0,0) (2,0) (0,2)
  FSVarying o;
  o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);   // z = 0: reverse-Z far plane
  o.amp = FC_AMPLIFIED ? amp : 0u;
  return o;
}

static inline float3 srgbEOTF(float3 c) {
  const float3 lo = c / 12.92;
  const float3 hi = pow((c + 0.055) / 1.055, 2.4);
  return select(hi, lo, c <= 0.04045);
}

static inline float3 srgbOETF(float3 c) {
  c = max(c, 0.0);
  const float3 lo = c * 12.92;
  const float3 hi = 1.055 * pow(c, 1.0 / 2.4) - 0.055;
  return select(hi, lo, c <= 0.0031308);
}

// Linear sRGB -> linear Display P3 (rows).
static inline float3 srgbToP3(float3 c) {
  return float3(dot(float3(0.8225, 0.1774, 0.0000), c),
                dot(float3(0.0332, 0.9669, 0.0000), c),
                dot(float3(0.0171, 0.0724, 0.9108), c));
}

static inline float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

// Scene colour as the bloom chain sees it: NaN and Inf to 0 (tested on the bits, the library is
// compiled with fast math), clamped to [0, 30001] (upstream decodeHdr ceiling, same as
// Bloom.metal), so a bad texel is black here instead of undefined.
static inline float3 compositeSanitize(float3 c) {
  const uint3 bits = as_type<uint3>(c);
  const bool3 bad = (bits & 0x7f800000u) == 0x7f800000u;
  return clamp(select(c, float3(0.0), bad), 0.0, 30001.0);
}

constexpr sampler compositeBloomSampler(coord::normalized, address::clamp_to_edge, filter::linear);

// Glow coverage (alpha added by additive strokes in mixed immersion).
static inline float glowAlpha(float3 c, constant PLCompositeUniforms& u) {
  if (u.glowAlphaMode == 2u) { return min(u.glowAlphaGain * luma(c), u.glowAlphaMax); }
  if (u.glowAlphaMode == 1u) { return luma(c) > 0.0 ? u.glowAlphaGain : 0.0; }
  return 0.0;
}

/// The scene colour with bloom lerped in, before the clip.
static inline float3 compositeScene(float3 scene, float2 position, uint slice, float2 size,
                                    texture2d_array<float> bloom0, texture2d_array<float> bloom1,
                                    texture2d_array<float> bloom2, texture2d_array<float> bloom3,
                                    constant PLCompositeUniforms& u) {
  if (u.bloomIntensity > 0.0) {
    // Sonic Ether fragBloomLQ: bloom = 0.3401 * (0.5 b0 + 0.6 b1 + 0.6 b2 + 0.45 b3) (the weights
    // arrive pre-multiplied by 0.3401; the fifth octave reads black), then lerp before the clip.
    const float2 uv = position / size;
    const float3 bloom = bloom0.sample(compositeBloomSampler, uv, slice).rgb * u.bloomWeights.x
                       + bloom1.sample(compositeBloomSampler, uv, slice).rgb * u.bloomWeights.y
                       + bloom2.sample(compositeBloomSampler, uv, slice).rgb * u.bloomWeights.z
                       + bloom3.sample(compositeBloomSampler, uv, slice).rgb * u.bloomWeights.w;
    scene = mix(scene, bloom, u.bloomIntensity);
  }
  return scene;
}

fragment float4 fs_composite(FSVarying in [[stage_in]],
                             texture2d_array<float, access::read> hdr [[texture(PLTexHDR)]],
                             texture2d_array<float> bloom0 [[texture(PLTexBloom0)]],
                             texture2d_array<float> bloom1 [[texture(PLTexBloom1)]],
                             texture2d_array<float> bloom2 [[texture(PLTexBloom2)]],
                             texture2d_array<float> bloom3 [[texture(PLTexBloom3)]],
                             constant PLCompositeUniforms& u [[buffer(1)]],
                             constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint slice = dp.sliceBase + in.amp;
  const float4 h = hdr.read(uint2(in.position.xy), slice);
  const float3 scene = compositeScene(compositeSanitize(h.rgb), in.position.xy, slice,
                                      float2(hdr.get_width(), hdr.get_height()), bloom0, bloom1, bloom2, bloom3, u);
  const float3 c = saturate(scene);                       // hard clip (Tilt Brush has no tonemap)
  // Alpha follows the final colour, halo included. Halo pixels get the nearest core's depth in fs_glow_depth
  // (glowDepthMode 2), or the compositor would drop them and cut the glow off at each stroke's quads.
  float a = (u.immersionMode == 1u) ? 1.0 : max(h.a, glowAlpha(c, u));
  float3 p3 = srgbToP3(srgbEOTF(c));
  if (FC_MANUAL_OETF) { p3 = srgbOETF(p3); }
  return float4(p3, a);
}

struct GlowDepthOut {
  float depth [[depth(greater)]];
};

// Gives additive pixels (no geometry depth: additive brushes only test) a valid depth so the
// compositor shows them (ADR 0006 invariant: a pixel is shown only with a depth between the near
// and far planes, and depth 0 is the far plane).
//  - mixed immersion: only where the glow policy gives the pixel alpha;
//  - full immersion: every additive pixel. Alpha is 1 everywhere there, so every pixel needs a
//    depth (the 20 additive picker brushes, Light included, were invisible on the headset without it).
//  - glowDepthMode 2 (mixed, with bloom): a bloom halo pixel with no stroke of its own takes the nearest glow
//    distance within 2^kGlowMinLevels pixels from the min pyramid (RPL-08). Without it the halo shows only
//    inside the quads that drew the stroke, as rectangular smudges along it.
constant uint kGlowMinLevels = 7;

static inline bool glowValid(float d) { return d > 0.0 && d < 65000.0; }

fragment GlowDepthOut fs_glow_depth(FSVarying in [[stage_in]],
                                    texture2d_array<float, access::read> hdr [[texture(PLTexHDR)]],
                                    texture2d_array<float, access::read> glow [[texture(PLTexGlow)]],
                                    texture2d_array<float, access::read> glowMin [[texture(PLTexGlowMin)]],
                                    texture2d_array<float> bloom0 [[texture(PLTexBloom0)]],
                                    texture2d_array<float> bloom1 [[texture(PLTexBloom1)]],
                                    texture2d_array<float> bloom2 [[texture(PLTexBloom2)]],
                                    texture2d_array<float> bloom3 [[texture(PLTexBloom3)]],
                                    constant PLCompositeUniforms& u [[buffer(1)]],
                                    constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint slice = dp.sliceBase + in.amp;
  const uint2 px = uint2(in.position.xy);
  const float4 h = hdr.read(px, slice);
  const float3 core = compositeSanitize(h.rgb);
  // A see-through stroke (premultiplied / alpha blend) has alpha of its own and wrote its glow distance.
  const bool seeThrough = h.a > 0.004 && glowValid(glow.read(px, slice).r);
  float d = glow.read(px, slice).r;
  bool covered;
  if (u.glowDepthMode == 2u) {
    // The same colour the composite gave alpha to, halo included.
    const float3 c = saturate(compositeScene(core, in.position.xy, slice, float2(hdr.get_width(), hdr.get_height()),
                                             bloom0, bloom1, bloom2, bloom3, u));
    covered = glowAlpha(c, u) > 0.0 || seeThrough;
    if (covered && !glowValid(d)) {
      const uint levels = min(kGlowMinLevels, glowMin.get_num_mip_levels());
      for (uint k = 0; k < levels; k++) {
        const uint2 q = min(px >> (k + 1), uint2(glowMin.get_width(k) - 1, glowMin.get_height(k) - 1));
        const float m = glowMin.read(q, slice, k).r;
        if (glowValid(m)) { d = m; break; }
      }
    }
  } else {
    covered = (u.immersionMode == 1u) || glowAlpha(saturate(core), u) > 0.0   // before bloom: the glow core itself
           || seeThrough;
  }
  if (!covered || !glowValid(d)) { discard_fragment(); }
  const float4 pz = u.projZ[dp.eyeBase + in.amp];          // (P22, P32, near, far)
  GlowDepthOut o;
  o.depth = (pz.x * (-d) + pz.y) / d;
  return o;
}

// Reverse-Z depth of the full-immersion backdrop. A positive depth is "between the near and far
// planes" whatever the depth range, and 0.001 is roughly 100 m away, so the backdrop neither
// parallaxes against the room nor hides anything: the fill only claims pixels no geometry owns.
constant float kFullBackdropDepth = 0.001;

// Full immersion only: depth-only fullscreen triangle at `kFullBackdropDepth`, drawn with compare
// `greater` after everything else, so it fills exactly the pixels whose depth is still 0 (the
// cleared backdrop and the bloom halos around strokes). Without it the compositor clips those
// pixels as beyond the far plane and the app's backdrop does not show.
vertex FSVarying vs_fullscreen_backdrop(uint vid [[vertex_id]],
                                        uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]])
{
  const float2 p = float2(float((vid << 1) & 2u), float(vid & 2u));
  FSVarying o;
  o.position = float4(p * 2.0 - 1.0, kFullBackdropDepth, 1.0);
  o.amp = FC_AMPLIFIED ? amp : 0u;
  return o;
}

// Glow halo pyramid (RPL-08): level k+1 of the min pyramid from level k (or from the glow target). Each texel keeps the
// nearest glow distance of the 2 x 2 texels under it; empty texels hold the clear value 65504, so min ignores them.
kernel void glow_min_reduce(texture2d_array<float, access::read> src [[texture(0)]],
                            texture2d_array<float, access::write> dst [[texture(1)]],
                            uint3 gid [[thread_position_in_grid]])
{
  if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) { return; }
  const uint2 last = uint2(src.get_width() - 1, src.get_height() - 1);
  const uint2 s = gid.xy * 2u;
  float m = 65504.0;
  m = min(m, src.read(min(s, last), gid.z).r);
  m = min(m, src.read(min(s + uint2(1, 0), last), gid.z).r);
  m = min(m, src.read(min(s + uint2(0, 1), last), gid.z).r);
  m = min(m, src.read(min(s + uint2(1, 1), last), gid.z).r);
  dst.write(float4(m, 0.0, 0.0, 0.0), gid.xy, gid.z);
}
