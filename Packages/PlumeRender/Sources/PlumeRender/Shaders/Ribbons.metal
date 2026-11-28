// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Procedural and scrolling light ribbons: Fire, Streamers, Rainbow, Comet, Plasma, Electricity,
// HyperGrid, DanceFloor and Wireframe. Entry points are `vs_<name>` / `fs_<name>`; the catalog
// entries live in ShaderCatalog+Ribbon.swift.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Assets/Resources/Brushes/Basic/Fire/Fire.shader
//   Assets/Resources/Brushes/Basic/Streamers/Streamers.shader
//   Assets/Resources/Brushes/Basic/Rainbow/Rainbow.shader        (the desktop SubShader, LOD 201)
//   Assets/Resources/Brushes/Basic/Comet/Comet.shader
//   Assets/Resources/Brushes/Basic/Plasma/Plasma.shader
//   Assets/Resources/Brushes/Basic/Electricity/Electricity.shader (the SHARP_AND_BLOOMY / D3D11 path)
//   Assets/Resources/Brushes/Basic/HyperGrid/HyperGrid.shader
//   Assets/Resources/Brushes/Basic/DanceFloor/DanceFloor.shader
//   Assets/Resources/Brushes/Basic/Wireframe/Wireframe.shader
//
// Conventions of this file
//   * `in.uv0` is Unity's texcoord (v up) and is what the procedural maths use; a texture is sampled
//     with `ribbonTexUV(unityUv)` (v flipped), so a v that the shader computes or offsets keeps its
//     Unity direction. `in.uv` is the same flipped for the unmodified texcoord.
//   * Every shader here is `Blend One One` (DanceFloor: opaque). Fragments return what upstream's
//     `encodeHdr(rgb * a)` returns (the identity here) with alpha 1, and additive ones discard
//     what adds nothing.
//   * HLSL `pow(x, <integer literal>)` is written as a product: it keeps the sign of an odd power
//     (a negative base is NaN in `pow`), which is what the upstream shaders rely on.

#include "PlumeBrushCommon.h"

/// Unity texture coordinate (v up) -> Metal texture coordinate (rows run down).
static inline float2 ribbonTexUV(float2 unityUv) { return float2(unityUv.x, 1.0 - unityUv.y); }

// Vertex stage shared by the shaders whose upstream vertex function is
// `o.color = bloomColor(v.color, _EmissionGain)` (Fire, ...): the HDR boost runs per
// vertex like upstream, so a pressure alpha ramp interpolates pow(a, 2.2) per vertex.
vertex BrushVaryingEx vs_ribbon_bloom(uint vid [[vertex_id]],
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

// ---------------------------------------------------------------------------------------------
// Fire.shader: two scrolling samples of the flame texture, the first one's alpha displaces the second.
// With AUDIO_REACTIVE the flame is overlaid by two waveform-driven lines that fade in along the stroke.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_fire(BrushVaryingEx in [[stage_in]],
                          constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                          constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                          texture2d<float> mainTex [[texture(PLTexMain)]],
                          sampler mainSampler [[sampler(PLSamplerMain)]],
                          texture2d<float> waveTex [[texture(PLTexWaveform)]],
                          sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const bool audio = tbAudioReactive(frame);
  const float u = in.uv0.x;
  const float v = in.uv0.y;   // Unity v (up), for the procedural lines

  const float displacement = mainTex.sample(mainSampler, in.uv + float2(-frame.time.x * mat.scroll1, 0.0)).a;

  float procedural_line = 0.0;
  float envelope = 0.0;
  float envelopeHalf = 0.0;
  if (audio) {
    envelope = sin(u * 3.14159);
    envelopeHalf = sin(u * 3.14159 * 0.5);

    // Waveform fire effect
    float waveform = (waveTex.sample(audioSampler, float2(u * 0.2 + 0.025 * in.posTb.y, 0.0)).g - 0.5) + displacement * 0.05;
    procedural_line = pow(abs(1.0 - abs((v - 0.5) + waveform)), max(100.0 * u, 0.001));

    waveform = (waveTex.sample(audioSampler, float2(u * 0.3 + 0.034 * in.posTb.y, 0.0)).a - 0.5) + displacement * 0.02;
    procedural_line += pow(abs(1.0 - abs((v - 0.5) + waveform)), max(100.0 * u, 0.001));
  }

  // `- displacement * _DisplacementIntensity` offsets u and Unity's v alike; the texture's v runs the
  // other way, so the v offset is added.
  const float2 shift = float2(displacement * mat.displacementIntensity);
  float4 tex = mainTex.sample(mainSampler, in.uv + float2(-frame.time.x * mat.scroll2, 0.0) + float2(-shift.x, shift.y));
  tex.xyz *= step(0.01, tex.xyz);
  if (audio) { tex = tex * 0.5 + 2.0 * procedural_line * (envelope * envelopeHalf); }

  float4 color = in.color * tex;
  // encodeHdr(color.rgb * color.a) is the identity here (no HDR_EMULATED); the composite clips and blooms.
  const float3 rgb = min(color.rgb * color.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Streamers.shader (vertex stage: vs_brush_ex, upstream passes the colour through).
// Five rows of the texture, each flowing at its own speed with a sine wobble; the hot spot of the
// texture is boosted (tex += tex^2 * 55) and the row borders are faded out.
// ---------------------------------------------------------------------------------------------
static inline float streamersRand105(float2 uv) {
  // Upstream builds a float2 from a scalar, so noise.x + noise.y is twice the scalar and `* 0.5` undoes it.
  return fract(precise::sin(dot(uv, float2(12.9898, 78.233) * 2.0)) * 43758.5453);
}

fragment BrushOut fs_streamers(BrushVaryingEx in [[stage_in]],
                               constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                               constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                               texture2d<float> mainTex [[texture(PLTexMain)]],
                               sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const bool audio = tbAudioReactive(frame);

  // Create parametric flowing UV's
  float2 uvs = in.uv0.xy;
  const float row_id = floor(uvs.y * 5.0);
  const float row_rand = streamersRand105(float2(row_id));
  uvs.x += row_rand * 200.0;

  const float2 sins = sin(uvs.x * float2(10.0, 23.0) + frame.time.z * float2(5.0, 3.0));
  uvs.y = 5.0 * uvs.y + dot(float2(0.05, -0.05), sins);

  // Scrolling UVs: with music the rows are pushed along by the accumulated beat instead of time.
  const float rowSpeed = 1.0 + fmod(row_id * 1.61803398875, 1.0) - 0.5;
  uvs.x *= 0.5 + row_rand * 0.3;
  uvs.x -= (audio ? frame.beatOutputAccum.x : frame.time.y) * rowSpeed;

  float4 tex = mainTex.sample(mainSampler, ribbonTexUV(uvs));

  // Boost hot spot in texture
  tex += tex * tex * 55.0;

  // Clean up border pixels filtering artifacts
  const float edge = fmod(uvs.y, 1.0);
  tex *= edge * edge * (1.0 - edge) * (1.0 - edge);

  if (audio) { tex += tex * frame.beatOutput.x; }

  const float4 color = in.color * tex * exp(mat.emissionGain * 5.0);
  const float3 rgb = min(color.rgb * color.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Rainbow.shader (desktop SubShader; vertex stage: vs_brush_ex). No texture: five coloured rows
// that cycle with time and pulse; with music the rows shift with the accumulated beat and a bar
// pattern driven by the FFT is multiplied on top.
// ---------------------------------------------------------------------------------------------
static inline float3 rainbowRowColor(float row_id) {
  float3 rgb = float3(0.0);
  rgb = row_id == 0.0 ? float3(1.0, 0.0, 0.0) : rgb;
  rgb = row_id == 1.0 ? float3(0.7, 0.3, 0.0) : rgb;
  rgb = row_id == 2.0 ? float3(0.0, 1.0, 0.0) : rgb;
  rgb = row_id == 3.0 ? float3(0.0, 0.2, 1.0) : rgb;
  rgb = row_id == 4.0 ? float3(0.4, 0.0, 1.2) : rgb;
  return rgb;
}

/// "Make rainbow lines thin": 1 in the middle 45% of a row, 0 towards the edges.
static inline float rainbowThin(float row_y) {
  return saturate(pow(row_y * (1.0 - row_y) * 5.0, 50.0));
}

static inline float3 rainbowColor(float2 texcoord, constant PLFrameUniforms& frame) {
  texcoord = saturate(texcoord);
  float row_id = floor(texcoord.y * 5.0);
  const float row_y = fmod(texcoord.y * 5.0, 1.0);

  const float time = fract(frame.time.z * 0.2) * 5.0;
  const float rowOffset = floor(time);
  row_id += rowOffset;
  row_id = floor(fmod(row_id, 5.0) + 0.1);

  float3 rgb = rainbowRowColor(row_id);
  // Make rainbow lines pulse
  const float pulse = (sin(row_id * 1.0 + frame.time.z) + 1.0) / 2.0;
  rgb *= (pulse * pulse * pulse * pulse * pulse);
  return rgb * rainbowThin(row_y);
}

static inline float3 rainbowAudioColor(float2 texcoord, constant PLFrameUniforms& frame) {
  texcoord = saturate(texcoord);
  float row_id = floor(texcoord.y * 5.0);
  const float row_y = fmod(texcoord.y * 5.0, 1.0);

  // Can be -1 (no row matches: black) when the sum lands exactly on a multiple of 5.
  row_id = ceil(fmod(row_id + frame.beatOutputAccum.x * 3.0, 5.0)) - 1.0;
  return rainbowRowColor(row_id) * rainbowThin(row_y);
}

static inline float3 rainbowFftBars(float2 texcoord, constant PLFrameUniforms& frame,
                                    texture2d<float> fftTex, sampler audioSampler) {
  texcoord = texcoord.yx;
  texcoord.y *= 2.0;

  // Create parametric UV's
  const float quantizedMotion = ceil((frame.beatOutputAccum.z * 0.1) / 10.0);
  float row_id = abs(texcoord.y * 12.0 + quantizedMotion);

  const float row_y = fmod(abs(row_id), 1.0);
  row_id = ceil(fmod(row_id, 8.0));

  float bandlevels = fftTex.sample(audioSampler, float2(row_id / 8.0, 0.0)).w;
  bandlevels = max(bandlevels, 0.1);
  float3 rgb = abs(texcoord.x - 0.5) < bandlevels * 0.5 ? float3(1.0) : float3(0.0);

  // Make rainbow lines pulse
  rgb *= rgb * 0.5 + rgb * frame.beatOutput.y;

  // Make rainbow lines thin
  rgb *= saturate(20.0 - abs(row_y - 0.5) * 50.0);
  return rgb;
}

fragment BrushOut fs_rainbow(BrushVaryingEx in [[stage_in]],
                             constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                             constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                             texture2d<float> fftTex [[texture(PLTexFFT)]],
                             sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const float2 uv = in.uv0.xy;
  float3 rgb;
  if (tbAudioReactive(frame)) {
    rgb = rainbowAudioColor(uv, frame) * rainbowFftBars(uv, frame, fftTex, audioSampler);
    rgb = in.color.rgb * rgb * exp(mat.emissionGain * 2.5);
  } else {
    rgb = in.color.rgb * rainbowColor(uv, frame) * exp(mat.emissionGain * 3.0);
  }
  // `i.color.a = 1` and the row colours have alpha 1: rgb * a is rgb.
  rgb = min(rgb, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Comet.shader: a tube whose texture is three noise channels scrolled against each other, squashed
// through the gradient.png colour ramp (_AlphaMask, one row). With music the head of the tube
// bulges with the off-beat detector and the scrolling follows the accumulated beat.
// ---------------------------------------------------------------------------------------------
vertex BrushVaryingEx vs_comet(uint vid [[vertex_id]],
                               uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                               device const uchar* verts [[buffer(PLBindVertices)]],
                               constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                               constant PLViewUniforms* views [[buffer(PLBindView)]],
                               constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                               constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  float3 pos = v.position;   // object (canvas) space, like upstream
  if (tbAudioReactive(frame)) {
    // uv0.z is the tube radius (tubeStoreRadiusInTexcoord0Z): the bulge is limited to the first 30%.
    pos += frame.beatOutput.y * v.normal * saturate((1.0 - smoothstep(0.0, 0.3, v.uv0.x)) * v.uv0.z);
  }
  return brushMakeVarying(v, brushToTb(canvas, pos), v.color, canvas, views, brushEye(dp, amp));
}

fragment BrushOut fs_comet(BrushVaryingEx in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                           texture2d<float> mainTex [[texture(PLTexMain)]],
                           sampler mainSampler [[sampler(PLSamplerMain)]],
                           texture2d<float> maskTex [[texture(PLTexMask)]],
                           sampler maskSampler [[sampler(PLSamplerMask)]])
{
  // Set up some staggered scrolling for "fire" effect
  const float time = tbAudioReactive(frame) ? (frame.time.x * 2.0 + frame.beatOutputAccum.w) * -mat.speed
                                            : frame.time.y * -mat.speed;
  const float2 uv = in.uv0.xy;
  const float2 scrollUV  = uv + float2(time, time);   // a little twisting motion
  const float2 scrollUV2 = uv + float2(time * 1.5, 0.0);
  const float2 scrollUV3 = uv + float2(time * 0.5, 0.0);

  // Each channel has its own tileable pattern which we want to scroll against one another
  // at different rates.
  const float r = mainTex.sample(mainSampler, ribbonTexUV(scrollUV)).r;
  const float g = mainTex.sample(mainSampler, ribbonTexUV(scrollUV2)).g;
  const float b = mainTex.sample(mainSampler, ribbonTexUV(scrollUV3)).b;

  // Combine all channels
  float gradient_lookup_value = (r + g + b) / 3.0;
  gradient_lookup_value *= (1.0 - uv.x);   // rescales the lookup value from start to finish
  gradient_lookup_value = (gradient_lookup_value * gradient_lookup_value + 0.125) * 3.0;

  const float falloff = max((0.2 - uv.x) * 5.0, 0.0);
  // tex2D(_AlphaMask, scalar) replicates the scalar into (u, v); the ramp has one row.
  const float lookup = saturate(gradient_lookup_value + falloff);
  const float tex = maskTex.sample(maskSampler, float2(lookup, lookup)).r;

  // encodeHdr((tex * i.color).rgb): no alpha factor upstream.
  const float3 rgb = min(tex * in.color.rgb, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Plasma.shader (vertex stage: vs_brush_ex). Three sine-woven lines, each sampling the plasma
// texture and a procedural line; the vertex alpha (pressure) widens the weave and dims the result.
// `_MainTex_ST` of the shipped material is (0.5, 1): the catalog carries the x scale (matF 0).
// With music the lines follow the waveform.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_plasma(BrushVaryingEx in [[stage_in]],
                            constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                            constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                            texture2d<float> mainTex [[texture(PLTexMain)]],
                            sampler mainSampler [[sampler(PLSamplerMain)]],
                            texture2d<float> waveTex [[texture(PLTexWaveform)]],
                            sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  // Workaround for b/30500118, caused by b/30504121
  float4 color = in.color;
  color.a = saturate(color.a);
  float2 texcoord = float2(in.uv0.x * matF(mat, 0), in.uv0.y);

  // Tuning constants for 3 lines
  const float3 A = float3(0.55, 0.3, 0.7);
  const float3 aRate = float3(1.2, 1.0, 1.33);
  const float3 M = float3(1.0, 2.2, 1.5);   // kind of a multiplier on A's values
  const float3 bRate = float3(1.5, 3.0, 2.25) + M * aRate;
  const float LINE_POS = 0.5;
  const float LINE_WIDTH = 0.012;

  if (tbAudioReactive(frame)) {
    const float waveformcoord = texcoord.x * 0.2;
    const float envelope = sin(3.14159 * waveformcoord);
    const float waveform = waveTex.sample(audioSampler, float2(waveformcoord, 0.0)).r - 0.5;
    texcoord.y += waveform * envelope * 0.5;
  }

  // Calculate uvs for each line
  const float3 us = A * texcoord.x - aRate * frame.time.y;
  float3 tmp = M * A * texcoord.x - bRate * frame.time.y;
  tmp = abs(fract(tmp) - 0.5);
  float3 vs = texcoord.y + 0.4 * color.a * float3(1.0, -1.0, 1.0) * tmp;
  vs = saturate(mix((vs - 0.5) * 4.0, vs, sin((3.14159 / 2.0) * color.a)));

  float4 tex = mainTex.sample(mainSampler, ribbonTexUV(float2(us[0], vs[0])));
  tex += mainTex.sample(mainSampler, ribbonTexUV(float2(us[1], vs[1])));
  tex += mainTex.sample(mainSampler, ribbonTexUV(float2(us[2], vs[2])));

  // render 3 procedural lines
  const float3 d = (vs - LINE_POS) / LINE_WIDTH;
  const float3 procline = 1.0 - saturate(d * d);
  tex += procline.x + procline.y + procline.z;

  // adjust brightness; modulate by color
  const float dim = 1.0 - color.a;
  tex *= 0.8 * (1.0 + 30.0 * (dim * dim * dim * dim * dim));
  color.a = 1.0;   // kill any other alpha values that may come into this brush

  const float4 c = color * tex;
  const float3 rgb = min(c.rgb * c.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Electricity.shader: three passes, each displaces the ribbon along curl noise (strength shaped
// by a width envelope that pinches both ends) and draws it with a hard 3x core. This is the
// SHARP_AND_BLOOMY path (Direct3D upstream): bloomColor, widthScale 1, a hard-edged core.
// Needs the strokeOffset family: uv1.xyz is the vector from the midpoint to the vertex.
// With music the noise grows with the kick, the line follows the waveform and brightens on the low end.
// ---------------------------------------------------------------------------------------------
static inline float3 electricityDisplacement(float3 pos, float mod, constant PLFrameUniforms& frame) {
  float time = frame.time.w;
  float d = 30.0;
  float freq = 0.1 + mod;
  const float3 disp = tbCurl(pos * freq + time, d);

  time = frame.time.w * 1.777;
  d = 100.0;
  freq = 0.2 + mod;
  const float3 disp2 = tbCurl(pos * freq + time, d);
  return disp * 3.0 + disp2 * 7.0;
}

static inline BrushVaryingEx electricityVertex(uint vid, uint amp,
                                               device const uchar* verts,
                                               constant PLFrameUniforms& frame,
                                               constant PLViewUniforms* views,
                                               constant PLCanvasUniforms& canvas,
                                               constant PLMaterialUniforms& mat,
                                               constant PLDrawParams& dp,
                                               texture2d<float> waveTex, sampler audioSampler,
                                               float mod)
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  float4 color = v.color;

  const float envelope = sin(v.uv0.x * 3.14159);
  const float inv = 1.0 - envelope;
  const float inv2 = inv * inv, inv4 = inv2 * inv2;
  const float envelopePow = 1.0 - inv4 * inv4 * inv2;   // 1 - (1 - envelope)^10

  const float3 offsetFromMiddleToEdge_CS = v.uv1.xyz;
  // A vertex without an offset (a family that stores none) has no width: no displacement, no NaN.
  const float widthiness_CS = max(length(offsetFromMiddleToEdge_CS) / 0.02, 1e-5);
  const float3 midpointPos_CS = v.position - offsetFromMiddleToEdge_CS;
  float3 disp = electricityDisplacement(midpointPos_CS / widthiness_CS, mod, frame);
  disp *= widthiness_CS;

  if (tbAudioReactive(frame)) {
    disp *= (frame.beatOutput.x * 1.0 + 0.5);
    const float waveform = waveTex.sample(audioSampler, float2(v.uv0.x, 0.0), level(0)).r - 0.5;
    disp.y += waveform * 0.1;
    color = color * 0.5 + color * frame.beatOutput.z * 0.5;
  }

  // widthScale is 1 on the SHARP_AND_BLOOMY path. This recreates the standard ribbon position with
  // some tapering at the edges, then adds the curl noise.
  float3 pos = midpointPos_CS + offsetFromMiddleToEdge_CS * envelopePow;
  pos += disp * mat.displacementIntensity * envelopePow;

  return brushMakeVarying(v, brushToTb(canvas, pos), bloomColor(color, mat.emissionGain), canvas, views, brushEye(dp, amp));
}

#define ELECTRICITY_VERTEX(NAME, MOD)                                                                  \
  vertex BrushVaryingEx NAME(uint vid [[vertex_id]],                                                   \
                             uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],           \
                             device const uchar* verts [[buffer(PLBindVertices)]],                     \
                             constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],                  \
                             constant PLViewUniforms* views [[buffer(PLBindView)]],                    \
                             constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],               \
                             constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],              \
                             constant PLDrawParams& dp [[buffer(PLBindDraw)]],                         \
                             texture2d<float> waveTex [[texture(PLTexWaveform)]],                      \
                             sampler audioSampler [[sampler(PLSamplerAudio)]])                         \
  {                                                                                                    \
    return electricityVertex(vid, amp, verts, frame, views, canvas, mat, dp, waveTex, audioSampler, MOD); \
  }

ELECTRICITY_VERTEX(vs_electricity_1, 1.0)     // vert_1
ELECTRICITY_VERTEX(vs_electricity_2, 1.333)   // vert_2
ELECTRICITY_VERTEX(vs_electricity_3, 1.77)    // vert_3

fragment BrushOut fs_electricity(BrushVaryingEx in [[stage_in]])
{
  // Step function: 3 in [.4, .6], 1 elsewhere (interior procedural line). Ignores the incoming alpha.
  const float procedural = abs(in.uv0.y - 0.5) < 0.1 ? 3.0 : 1.0;
  const float3 rgb = min(in.color.rgb * (procedural * procedural), float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// HyperGrid.shader: lifetime quads (uv1.xyz = corner - centre, uv1.w = birth time) whose corners
// are quantised in canvas space on a grid that is very fine for the first 0.1 s of a quad's life
// and snaps to a coarse one (`0.5 / size`) after that. With music the quads fall and bounce with
// the accumulated beat, and the colour picks up the kick.
// ---------------------------------------------------------------------------------------------
vertex BrushVaryingEx vs_hypergrid(uint vid [[vertex_id]],
                                   uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                   device const uchar* verts [[buffer(PLBindVertices)]],
                                   constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                   constant PLViewUniforms* views [[buffer(PLBindView)]],
                                   constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                   constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  // Quantise in canvas space (upstream subtracts the canvas pose first), so strokes do not shimmer
  // while the canvas is moved.
  float3 p = v.position;

  const float lifetime = frame.time.y - v.uv1.w;
  const float size = max(length(v.uv1.xyz), 1e-6);
  const float release = saturate(lifetime);

  if (tbAudioReactive(frame)) {
    p.y -= release * fmod(frame.beatOutputAccum.x - v.uv1.w, 5.0);
    const float s = sin(frame.beatOutputAccum.x * 2.0 + p.x);
    p.y += 0.3 * release * (s * s * s * s * s);
  }
  // Quantize vertices
  float q = (1.0 / size) * 0.5;
  q += 5.0 * saturate(1.0 - release * 10.0);
  p = ceil(p * q) / q;

  const float4 color = 2.0 * v.color + v.color.yzxw * frame.beatOutput.x;
  return brushMakeVarying(v, brushToTb(canvas, p), color, canvas, views, brushEye(dp, amp));
}

fragment BrushOut fs_hypergrid(BrushVaryingEx in [[stage_in]],
                               constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                               texture2d<float> mainTex [[texture(PLTexMain)]],
                               sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 c = in.color * mat.tintColor * mainTex.sample(mainSampler, in.uv);
  const float3 rgb = min(c.rgb * c.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// DanceFloor.shader: HyperGrid's sibling, opaque (`ZWrite On`, no blend). Quads are quantised on a
// fixed grid in TB room space (q = 5), grow along their normal and brighten with the cube of a
// one-second sawtooth of their age; with music the age is the birth time plus the accumulated kick.
// (Upstream's `o.color += tex2Dlod(_WaveFormTex, ...)` in the audio branch is overwritten by the
// colour assignment below it, so it has no effect and is not ported.)
// ---------------------------------------------------------------------------------------------
vertex BrushVaryingEx vs_dancefloor(uint vid [[vertex_id]],
                                    uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                    device const uchar* verts [[buffer(PLBindVertices)]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                    constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  float3 posTb = brushToTb(canvas, v.position);

  float lifetime = frame.time.y - v.uv1.w;
  if (tbAudioReactive(frame)) { lifetime = v.uv1.w * 10.0 + frame.beatOutputAccum.x; }

  const float saw = fmod(lifetime, 1.0);
  const float saw3 = saw * saw * saw;
  v.color.xyz = saw3 * v.color.xyz;

  // Quantize vertices
  const float q = 5.0;
  posTb = ceil(posTb * q) / q;
  posTb += v.normal * saw3 * 0.1;

  const float4 color = 2.0 * v.color + v.color.yzxw * frame.beatOutput.x;
  return brushMakeVarying(v, posTb, color, canvas, views, brushEye(dp, amp));
}

fragment BrushOut fs_dancefloor(BrushVaryingEx in [[stage_in]],
                                constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                texture2d<float> mainTex [[texture(PLTexMain)]],
                                sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 c = in.color * mat.tintColor * mainTex.sample(mainSampler, in.uv);
  return brushOut(float4(min(c.rgb * c.a, float3(kHdrMax)), 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Wireframe.shader (vertex stage: vs_brush_ex): the outline of each quad, in the vertex colour.
// With music one edge follows the waveform along the stroke instead.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_wireframe(BrushVaryingEx in [[stage_in]],
                               constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                               texture2d<float> waveTex [[texture(PLTexWaveform)]],
                               sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  float2 texcoord = in.uv0.xy;
  float w = 0.0;
  if (tbAudioReactive(frame)) {
    const float waveform = waveTex.sample(audioSampler, float2(texcoord.y, 0.0)).r - 0.5;
    const float envelope = sin(texcoord.y * 3.141569);
    texcoord.x += waveform * envelope;
    w = abs(texcoord.x - 0.5) > 0.5 ? 1.0 : 0.0;
  } else {
    w = abs(texcoord.x - 0.5) > 0.45 ? 1.0 : 0.0;
    w += abs(texcoord.y - 0.5) > 0.45 ? 1.0 : 0.0;
  }
  const float3 rgb = in.color.rgb * w;   // Blend One One: the colour is not multiplied by alpha upstream
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}
