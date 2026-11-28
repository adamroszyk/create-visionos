// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Bloom pyramid kernels: the "low quality" Sonic Ether Natural Bloom chain that Tilt Brush ships
// (Assets/ThirdParty/Sonic Ether/Natural Bloom/Shaders/SENaturalBloomAndDirtyLens.shader,
// fragDownsample :392-401, fragBlur8 :447-491, fragClampSourceAndEncodeFogFactor :493-520, driven
// by Scripts/SENaturalBloomAndDirtyLens.cs:71-194). BloomPass.swift schedules the dispatches; the
// composite (Composite.metal) does the final weighted lerp.
//
// Everything runs per array slice (gid.z) in the texel space of the source it is given. The scene
// target is physical-sized under foveation, so the pyramid is built in physical texel space and
// the composite samples it with the same physical uv (renderer-spec 4.6, BloomSpace.physical).
//
// Deviation from upstream: the clamp pass is fused into the downsample. Upstream clamps the whole
// frame into a full-resolution copy first; filtering the clamped values is the same as clamping
// each of the four texels of the bilinear footprint before filtering, which is what
// `bloom_downsample` does, without the full-resolution write and read.

#include <metal_stdlib>
using namespace metal;

// Upstream decodeHdr clamps to [0, 30001] (Hdr.cginc:120-122): the value ceiling of the chain. It
// also keeps every blur sum far below the half-float maximum (65504).
constant float kBloomClampMax = 30001.0;

constant float kBloomBlurOffsets[3] = {0.0, 1.38461, 3.23076};
constant float kBloomBlurWeights[3] = {0.22702, 0.31624, 0.07087};

constexpr sampler bloomLinearClamp(coord::normalized, address::clamp_to_edge, filter::linear);

// NaN and Inf to 0, then clamp to [0, kBloomClampMax]. The test is on the bits: the library is
// compiled with fast math, where isnan() and ordered comparisons may be folded away.
static inline float3 bloomSanitize(float3 c) {
  const uint3 bits = as_type<uint3>(c);
  const bool3 bad = (bits & 0x7f800000u) == 0x7f800000u;
  return clamp(select(c, float3(0.0), bad), 0.0, kBloomClampMax);
}

// One bilinear tap at uv + 0.5 source texel (fragDownsample returns after its first tap; the
// four-tap average below it is dead code upstream). In texel space the tap sits at uv * sourceSize,
// where texel k is centred on k + 0.5. Done in integers so the exact 4x and 3x ratios land on
// texel centres (a point sample for 4x) instead of near-misses, and with manual weights so every
// texel is sanitised before it is filtered (a NaN in the footprint cannot reach the output).
kernel void bloom_downsample(texture2d_array<float, access::read> src [[texture(0)]],
                             texture2d_array<float, access::write> dst [[texture(1)]],
                             uint3 gid [[thread_position_in_grid]])
{
  const uint2 dsize = uint2(dst.get_width(), dst.get_height());
  if (gid.x >= dsize.x || gid.y >= dsize.y) { return; }
  const uint2 ssize = uint2(src.get_width(), src.get_height());
  const uint2 num = (gid.xy * 2u + 1u) * ssize;       // (gid + 0.5) / dsize * ssize, times 2 * dsize
  const uint2 den = dsize * 2u;
  const uint2 i0 = num / den;
  const float2 f = float2(num - i0 * den) / float2(den);
  const uint2 lo = min(i0, ssize - 1u);
  const uint2 hi = min(i0 + 1u, ssize - 1u);
  // The 4x step lands on texel centres (f = 0): one fetch instead of four. This pass is the
  // bandwidth cost of the whole chain (it reads the full-size scene target).
  const float3 c00 = bloomSanitize(src.read(lo, gid.z).rgb);
  const float3 c10 = f.x > 0.0 ? bloomSanitize(src.read(uint2(hi.x, lo.y), gid.z).rgb) : c00;
  const float3 c01 = f.y > 0.0 ? bloomSanitize(src.read(uint2(lo.x, hi.y), gid.z).rgb) : c00;
  const float3 c11 = (f.x > 0.0 && f.y > 0.0) ? bloomSanitize(src.read(hi, gid.z).rgb) : (f.x > 0.0 ? c10 : c01);
  const float3 c = mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);
  dst.write(float4(c, 1.0), gid.xy, gid.z);
}

// fragBlur8: five bilinear taps along one axis, offsets in texels of this level.
static inline float3 bloomBlur(texture2d_array<float, access::sample> src, uint3 gid, uint2 size, float2 axis) {
  const float2 uv = (float2(gid.xy) + 0.5) / float2(size);
  const float2 texel = axis / float2(size);
  float3 c = src.sample(bloomLinearClamp, uv, gid.z, level(0)).rgb * kBloomBlurWeights[0];
  for (int l = 1; l < 3; ++l) {
    const float2 o = texel * kBloomBlurOffsets[l];
    c += src.sample(bloomLinearClamp, uv + o, gid.z, level(0)).rgb * kBloomBlurWeights[l];
    c += src.sample(bloomLinearClamp, uv - o, gid.z, level(0)).rgb * kBloomBlurWeights[l];
  }
  return c;
}

kernel void bloom_blur_v(texture2d_array<float, access::sample> src [[texture(0)]],
                         texture2d_array<float, access::write> dst [[texture(1)]],
                         uint3 gid [[thread_position_in_grid]])
{
  const uint2 size = uint2(dst.get_width(), dst.get_height());
  if (gid.x >= size.x || gid.y >= size.y) { return; }
  dst.write(float4(bloomBlur(src, gid, size, float2(0.0, 1.0)), 1.0), gid.xy, gid.z);
}

kernel void bloom_blur_h(texture2d_array<float, access::sample> src [[texture(0)]],
                         texture2d_array<float, access::write> dst [[texture(1)]],
                         uint3 gid [[thread_position_in_grid]])
{
  const uint2 size = uint2(dst.get_width(), dst.get_height());
  if (gid.x >= size.x || gid.y >= size.y) { return; }
  dst.write(float4(bloomBlur(src, gid, size, float2(1.0, 0.0)), 1.0), gid.xy, gid.z);
}
