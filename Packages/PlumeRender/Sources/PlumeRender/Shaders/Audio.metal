// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Audio-reactive brushes: the visualizer family (Waveform, WaveformFFT, WaveformTube, WaveformParticles,
// NeonPulse, ChromaticWave) and the music-reactive vertex stages of Light, TaperedHighlighter,
// SoftHighlighter and VelvetInk. The audio-reactive branches of the genius-particle brushes (Embers,
// Snow, Stars, Dots) live in Particles.metal next to the rest of those shaders.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Assets/Resources/Brushes/Basic/Waveform/Waveform.shader                    Brush/Visualizer/Waveform
//   Assets/Resources/Brushes/Basic/WaveformFFT/WaveformFFT.shader              Brush/Visualizer/WaveformFFT
//   Assets/Resources/Brushes/Basic/WaveformTube/WaveformTube.shader            Brush/Visualizer/WaveformTube
//   Assets/Resources/Brushes/Basic/WaveformParticles/WaveformParticles.shader  Brush/Visualizer/WaveformParticles
//   Assets/Resources/Brushes/Basic/WaveformPulse/NeonPulse.shader              Brush/Visualizer/WaveformPulse
//   Assets/Resources/Brushes/Basic/ChromaticWave/ChromaticWave.shader          Brush/Visualizer/RainbowTube
//   Assets/Resources/Brushes/Shared/Shaders/{Bloom,Additive}.shader, Basic/{SoftHighlighter,VelvetInk}/*.shader
//   Assets/Shaders/Include/Brush.cginc (musicReactiveColor / musicReactiveAnimation: PlumeBrushCommon.h)
//
// The audio inputs are the same globals Tilt Brush's VisualizerManager writes: `frame.beatOutput`,
// `beatOutputAccum`, `audioVolume`, `peakBandLevels` and the `_WaveFormTex` / `_FFTTex` textures
// (PLTexWaveform / PLTexFFT, sampled with PLSamplerAudio: linear, repeat). `#ifdef AUDIO_REACTIVE`
// is the runtime test `tbAudioReactive(frame)`; with `RenderSettings.audio = .off` every shader
// here shows the plain animation upstream shows without music.

#include "PlumeBrushCommon.h"

// ---------------------------------------------------------------------------------------------
// Visualizer ribbons: shared vertex stage
// ---------------------------------------------------------------------------------------------

/// Varying of the visualizer ribbons. Upstream's v2f carries both `bloomColor(v.color)` and the plain
/// vertex colour (`unbloomedColor`, which seeds the colour-dependent ripples).
struct AudioVarying {
  float4 position [[position]];
  float4 color;            // bloomColor(vertex colour, _EmissionGain)
  float4 unbloomedColor;   // vertex colour (srgb)
  float3 normalTb;         // TB room
  float3 uv0;              // texcoord0 as stored (Unity v, for procedural maths)
  float2 uv;               // texcoord0.xy with v flipped, for texture sampling
  float3 posTb;            // TB room, decimetres
  float  viewDepth;        // clip w in metres, written to the glow target
  uint   eye [[flat]];
};

// Waveform, WaveformFFT, WaveformTube, NeonPulse and RainbowTube all run
// `o.color = bloomColor(v.color, _EmissionGain)`; none of them animates the vertex.
vertex AudioVarying vs_audio_ribbon(uint vid [[vertex_id]],
                                    uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                    device const uchar* verts [[buffer(PLBindVertices)]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                    constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                    constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const uint eye = brushEye(dp, amp);
  const float3 posTb = brushToTb(canvas, v.position);
  AudioVarying o;
  o.position = views[eye].clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(bloomColor(v.color, mat.emissionGain), canvas);
  o.unbloomedColor = brushSelectionTint(v.color, canvas);
  o.normalTb = brushDirToTb(canvas, v.normal);
  o.uv0 = v.uv0;
  o.uv = float2(v.uv0.x, 1.0 - v.uv0.y);
  o.posTb = posTb;
  o.viewDepth = o.position.w;
  o.eye = eye;
  return o;
}

/// The colour-seeded sine ripple Waveform and WaveformFFT show without audio:
/// three sines whose frequency and speed come from the red, green and blue of the stroke colour.
static inline float audioColorRipple(float3 rgb, float u, float timeW) {
  float w = 0.15 * sin(-30.0 * rgb.r * timeW + u * 100.0 * rgb.r);
  w += 0.15 * sin(-40.0 * rgb.g * timeW + u * 100.0 * rgb.g);
  w += 0.15 * sin(-50.0 * rgb.b * timeW + u * 100.0 * rgb.b);
  return w;
}

/// The end of every visualizer fragment: `encodeHdr(color.rgb * color.a)` is the identity here (no
/// HDR_EMULATED), the composite clips and blooms. `One One`: a fragment that adds nothing is
/// discarded so it does not claim glow depth over passthrough.
static inline BrushOut audioFinish(float3 rgbTimesAlpha, float viewDepth) {
  const float3 rgb = min(rgbTimesAlpha, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Brush/Visualizer/Waveform: one bright line that follows the waveform (AUDIO_REACTIVE: the
// live waveform texture; else the colour ripple), pinched towards both ends of the stroke.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_waveform(AudioVarying in [[stage_in]],
                              constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                              texture2d<float> waveTex [[texture(PLTexWaveform)]],
                              sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const float u = in.uv0.x;
  const float v = in.uv0.y;
  const float envelope = sin(u * 3.14159);

  float waveform;
  if (tbAudioReactive(frame)) {
    waveform = waveTex.sample(audioSampler, float2(u, 0.0)).r - 0.5;
  } else {
    waveform = audioColorRipple(in.unbloomedColor.rgb, u, frame.time.w);
  }

  const float pinch = (1.0 - envelope) * 40.0 + 20.0;
  const float line = saturate(1.0 - pinch * abs(v - 0.5 - waveform * envelope));
  const float4 color = in.color * float4(float3(envelope * line), 1.0);
  return audioFinish(color.rgb * color.a, in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Brush/Visualizer/WaveformFFT: a spectrum analyser. The filled band is as tall as the FFT (peak,
// power-curved) at that position along the stroke; without audio it is the colour ripple.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_waveformfft(AudioVarying in [[stage_in]],
                                 constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                 texture2d<float> fftTex [[texture(PLTexFFT)]],
                                 sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const float u = in.uv0.x;
  const float v = in.uv0.y;

  float waveform;
  if (tbAudioReactive(frame)) {
    waveform = fftTex.sample(audioSampler, float2(0.5 - u, 0.0)).b;
  } else {
    waveform = audioColorRipple(in.unbloomedColor.rgb, u, frame.time.w);
  }

  // Upstream's envelope is the constant 1 (the sine envelope is commented out).
  const float line = abs(v - 0.5) > waveform ? 0.0 : waveform;
  const float4 color = in.color * float4(float3(line), 1.0);
  return audioFinish(color.rgb * color.a, in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Brush/Visualizer/WaveformTube: the stroke texture scrolls along the tube with the accumulated
// beat (_BeatOutputAccum.x) and is pushed sideways by the waveform. The shader has no
// AUDIO_REACTIVE branch: in silence the accumulator is 0 and the waveform texture is flat 0.5.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_waveformtube(AudioVarying in [[stage_in]],
                                  constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                  texture2d<float> mainTex [[texture(PLTexMain)]],
                                  sampler mainSampler [[sampler(PLSamplerMain)]],
                                  texture2d<float> waveTex [[texture(PLTexWaveform)]],
                                  sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  float2 tc = in.uv0.xy;   // Unity uv
  tc.x -= frame.beatOutputAccum.x;
  tc.y += tc.x;
  tc.x *= 0.25;

  const float wav = waveTex.sample(audioSampler, float2(tc.x, 0.0)).r - 0.5;
  tc.y += wav;
  const float4 c = in.color * mainTex.sample(mainSampler, float2(tc.x, 1.0 - tc.y));
  return audioFinish(c.rgb * c.a, in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Brush/Visualizer/RainbowTube (ChromaticWave): a red, a green and a blue line that wind around
// the tube and wobble with the waveform (three different zooms of it); without audio they wobble
// with colour-seeded sines. The tube also spins with the accumulated beat (_BeatOutputAccum.z),
// which upstream reads with or without audio (0 in silence).
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_rainbowtube(AudioVarying in [[stage_in]],
                                 constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                 texture2d<float> waveTex [[texture(PLTexWaveform)]],
                                 sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const float u = in.uv0.x;
  float y = in.uv0.y;
  y += u * 3.0 + frame.beatOutputAccum.z * 3.0;

  float3 wave;   // waveform_r, waveform_g, waveform_b
  if (tbAudioReactive(frame)) {
    wave = float3(0.5 * (waveTex.sample(audioSampler, float2(u, 0.0)).r - 0.5),
                  0.5 * (waveTex.sample(audioSampler, float2(u * 1.8, 0.0)).r - 0.5),
                  0.5 * (waveTex.sample(audioSampler, float2(u * 2.4, 0.0)).r - 0.5));
  } else {
    const float3 c = in.unbloomedColor.rgb;
    const float t = frame.time.w;
    wave = float3(0.15 * sin(-20.0 * c.r * t + u * 100.0 * c.r),
                  0.15 * sin(-30.0 * c.g * t + u * 100.0 * c.g),
                  0.15 * sin(-40.0 * c.b * t + u * 100.0 * c.b));
  }
  y = fmod(y + u, 1.0);
  const float3 lines = saturate(1.0 - 40.0 * abs(y - 0.5 + wave));
  const float4 color = in.color * float4(lines, 1.0);
  return audioFinish(color.rgb * color.a, in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Brush/Visualizer/WaveformPulse (NeonPulse): a surface shader (StandardSpecular, albedo 0) whose
// emission is one bright pulse travelling along the stroke, fading towards the silhouette. With
// audio the pulse position follows _BeatOutputAccum.z, its length the kick (_BeatOutput.x) and
// the colour brightens with the high-pass beat (.w). The specular term of the two scene lights
// (smoothness 0.8, specular 0.05) is added like Unity's forward pass does; the reflection probe
// term is not (Plume has no probe).
// ---------------------------------------------------------------------------------------------

/// Unity's Standard BRDF1 specular for one directional light in gamma colour space (UnityStandardBRDF.cginc).
static inline float3 waveformpulseSpecular(float3 n, float3 viewDir, float3 lightDir, float3 lightColor) {
  const float smoothness = 0.8;
  const float specular = 0.05;
  const float perceptualRoughness = 1.0 - smoothness;
  const float roughness = max(perceptualRoughness * perceptualRoughness, 0.002);

  const float shift = dot(n, viewDir);
  if (shift < 0.0) { n = n + viewDir * (-shift + 1e-5); }
  const float3 hSum = lightDir + viewDir;
  const float3 h = hSum * rsqrt(max(0.001, dot(hSum, hSum)));
  const float nv = saturate(dot(n, viewDir));
  const float nl = saturate(dot(n, lightDir));
  const float nh = saturate(dot(n, h));
  const float lh = saturate(dot(lightDir, h));

  // SmithJointGGXVisibilityTerm (the cheap approximation) and GGXTerm.
  const float lambdaV = nl * (nv * (1.0 - roughness) + roughness);
  const float lambdaL = nv * (nl * (1.0 - roughness) + roughness);
  const float V = 0.5 / (lambdaV + lambdaL + 1e-5);
  const float a2 = roughness * roughness;
  const float d = (nh * a2 - nh) * nh + 1.0;
  const float D = (1.0 / M_PI_F) * a2 / (d * d + 1e-7);
  float term = V * D * M_PI_F;
  term = sqrt(max(1e-4, term));   // UNITY_COLORSPACE_GAMMA
  term = max(0.0, term * nl);
  const float fresnel = specular + (1.0 - specular) * pow(1.0 - lh, 5.0);
  return term * fresnel * lightColor;
}

fragment BrushOut fs_waveformpulse(AudioVarying in [[stage_in]],
                                   constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                   constant PLViewUniforms* views [[buffer(PLBindView)]],
                                   constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  float audioMultiplier = 1.0;
  float4 color = in.unbloomedColor;
  float x = in.uv0.x;
  if (tbAudioReactive(frame)) {
    audioMultiplier += audioMultiplier * frame.beatOutput.x;
    x -= frame.beatOutputAccum.z;
    color += color * frame.beatOutput.w * 0.25;
  } else {
    x -= frame.time.x * 15.0;
  }
  x = fmod(abs(x), 1.0);
  const float neon = saturate(pow(10.0 * saturate(0.2 - x), 5.0) * audioMultiplier);

  float4 bloom = bloomColor(color, mat.emissionGain);
  const float3 n = normalize(in.normalTb + float3(1e-9));
  const float3 viewDir = normalize(views[in.eye].eyePosTbRoom.xyz - in.posTb + float3(1e-9));
  // Upstream's `1 - rim` is saturate(n . v): back faces (Cull Off, no normal flip) add nothing.
  const float rim = 1.0 - saturate(dot(viewDir, n));
  bloom *= pow(1.0 - rim, 5.0);

  float3 rgb = bloom.rgb * neon;
  rgb += waveformpulseSpecular(n, viewDir, frame.light0Dir.xyz, frame.light0Color.rgb);
  rgb += waveformpulseSpecular(n, viewDir, frame.light1Dir.xyz, frame.light1Color.rgb);
  return audioFinish(rgb, in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Brush/Visualizer/WaveformParticles: sprites that curl-drift. The wind follows the stroke's
// birth clock (`_Time.y - texcoord1.w`); with audio it runs on the accumulated kick
// (_BeatOutputAccum.x) instead, so the particles swirl in time with the music.
// ---------------------------------------------------------------------------------------------
vertex BrushVarying vs_waveformparticles(uint vid [[vertex_id]],
                                         uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                         device const uchar* verts [[buffer(PLBindVertices)]],
                                         constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                         constant PLViewUniforms* views [[buffer(PLBindView)]],
                                         constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                         constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const uint eye = brushEye(dp, amp);

  // uv1.xyz = this corner minus the quad centre (canvas space); uv1.w = birth time.
  const float3 perVertOffset = brushDirToTb(canvas, v.uv1.xyz);
  float lifetime = frame.time.y - v.uv1.w;
  const float release = saturate(lifetime * 0.1);
  // Upstream multiplies the float3 by the 4x4 object-to-world matrix, which drops its translation
  // and then adds the untransformed offset: right for an untranslated canvas, a drifted particle
  // otherwise. Here the whole quad goes through the canvas transform.
  float3 midpointTb = brushToTb(canvas, v.position) - perVertOffset;

  if (tbAudioReactive(frame)) {
    lifetime = -lifetime * 0.1 + frame.beatOutputAccum.x;
  }
  const float time = lifetime;
  const float d = 10.0 + v.color.g * 3.0;
  const float freq = 1.5 + v.color.r;
  const float3 disp = tbCurl(midpointTb * freq + time, d);
  midpointTb += release * disp * 10.0;
  const float3 posTb = midpointTb + perVertOffset;

  BrushVarying o;
  o.position = views[eye].clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(v.color, canvas);
  o.normalTb = float3(0.0, 1.0, 0.0);
  o.uv = float2(v.uv0.x, 1.0 - v.uv0.y);
  o.viewDepth = o.position.w;
  o.eye = eye;
  return o;
}

fragment BrushOut fs_waveformparticles(BrushVarying in [[stage_in]],
                                       constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                       texture2d<float> mainTex [[texture(PLTexMain)]],
                                       sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 c = in.color * mat.tintColor * mainTex.sample(mainSampler, in.uv);
  return audioFinish(c.rgb * c.a, in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Music-reactive vertex stages (Brush.cginc musicReactiveColor / musicReactiveAnimation): with
// AUDIO_REACTIVE the stroke's colour pulses and the stroke vibrates like a plucked string, driven
// by one channel of _BeatOutput. Which channel is a property of the shader, kept in the entry's
// PLMatShaderFlag0/1 bits (0 = x ... 3 = w): Brush/Additive .w, SoftHighlighter .z, VelvetInk .w.
// The fragment is the generic `fs_brush`, so without audio these are the same strokes as before.
// ---------------------------------------------------------------------------------------------
static inline float audioBeatChannel(constant PLFrameUniforms& frame, constant PLMaterialUniforms& mat) {
  return frame.beatOutput[(mat.flags >> 12) & 3u];
}

vertex BrushVarying vs_music_reactive(uint vid [[vertex_id]],
                                      uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                      device const uchar* verts [[buffer(PLBindVertices)]],
                                      constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                      constant PLViewUniforms* views [[buffer(PLBindView)]],
                                      constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                      constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                      constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const uint eye = brushEye(dp, amp);
  float3 posTb = brushToTb(canvas, v.position);
  float4 color = v.color;
  if (tbAudioReactive(frame)) {
    const float beat = audioBeatChannel(frame, mat);
    color = tbMusicReactiveColor(v.color, beat);
    posTb = tbMusicReactiveAnimation(posTb, v.color, beat, v.uv0.x, frame);
  }

  BrushVarying o;
  o.position = views[eye].clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(color, canvas);
  o.normalTb = brushDirToTb(canvas, v.normal);
  o.uv = float2(v.uv0.x, 1.0 - v.uv0.y);
  o.viewDepth = o.position.w;
  o.eye = eye;
  return o;
}

// ---------------------------------------------------------------------------------------------
// Brush/Bloom (Light): bloomColor, then with AUDIO_REACTIVE the music-reactive colour and
// animation driven by _BeatOutput.y. Upstream boosts the colour in the vertex stage and
// `musicReactiveColor` seeds its random phase from the *boosted* colour, so with audio the boost runs
// here per vertex; without audio the vertex stage passes the plain colour and the fragment boosts it
// (the generic Bloom path of fs_brush), so the silent look is unchanged.
// ---------------------------------------------------------------------------------------------
vertex BrushVarying vs_bloom_audio(uint vid [[vertex_id]],
                                   uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                   device const uchar* verts [[buffer(PLBindVertices)]],
                                   constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                   constant PLViewUniforms* views [[buffer(PLBindView)]],
                                   constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                   constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                   constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const uint eye = brushEye(dp, amp);
  float3 posTb = brushToTb(canvas, v.position);
  float4 color = v.color;
  if (tbAudioReactive(frame)) {
    const float beat = frame.beatOutput.y;
    color = tbMusicReactiveColor(bloomColor(v.color, mat.emissionGain), beat);
    posTb = tbMusicReactiveAnimation(posTb, v.color, beat, v.uv0.x, frame);
  }

  BrushVarying o;
  o.position = views[eye].clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(color, canvas);
  o.normalTb = brushDirToTb(canvas, v.normal);
  o.uv = float2(v.uv0.x, 1.0 - v.uv0.y);
  o.viewDepth = o.position.w;
  o.eye = eye;
  return o;
}

fragment BrushOut fs_bloom_audio(BrushVarying in [[stage_in]],
                                 constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                 constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                 texture2d<float> mainTex [[texture(PLTexMain)]],
                                 sampler mainSampler [[sampler(PLSamplerMain)]])
{
  float4 c = in.color;
  if (!tbAudioReactive(frame)) { c = bloomColor(c, mat.emissionGain); }
  if (matFlag(mat, PLMatTextured)) { c *= mainTex.sample(mainSampler, in.uv); }
  // Bloom.shader: color = float4(color.rgb * color.a, 1.0) then `One One`.
  return audioFinish(c.rgb * c.a, in.viewDepth);
}
