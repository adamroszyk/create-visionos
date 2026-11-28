// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Shared helpers for every brush shader file (the per-shader `vs_*` / `fs_*` entry points live in
// their own .metal files; this header is what they have in common).
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Assets/Shaders/Include/Brush.cginc       bloomColor, randomizeByColor, musicReactive*, TbVertToNative
//   Assets/Shaders/Include/Hdr.cginc         decodeHdr clamp (encodeHdr is the identity: no HDR_EMULATED)
//   Assets/ThirdParty/Shaders/Noise.cginc    2D simplex noise and curl (Ian McEwan, Ashima Arts, MIT)
//
// HOW THE FILES FIT TOGETHER
//   * Xcode compiles every Shaders/*.metal separately and links them into one library, so anything
//     two files need must live here (`static inline`, or `constant` data). Entry points
//     (`vs_*`, `fs_*`) and any helper used by one file only are named with a prefix that cannot
//     collide with another file (the shader name: `fire`, `toon`, ...).
//   * Command-line `swift test` / `swift run` compile the sources at runtime instead
//     (RenderDevice.compile): all .metal files are concatenated into ONE translation unit, this
//     header is inlined once at the first `#include "PlumeBrushCommon.h"`, and every other
//     `#include "..."` line is dropped. So a file must not rely on a helper from another .metal file.
//   * Which entry points a brush uses is data: `ShaderCatalog` (`ProgramPass.vertex/fragment`).
//
// CONVENTIONS (renderer-spec 3, ADR 0006)
//   Space      vertex positions are canvas space (Unity left-handed, decimetres). `brushPullVertex`
//              returns them untouched; `brushToTb` converts to "TB room" space, which is what Unity
//              calls world space in upstream (decimetres, `unity_ObjectToWorld` applied).
//   Colour     gamma space throughout: vertex colours and textures are sampled raw, SrgbToNative and
//              TbVertToNative are the identity, encodeHdr is the identity.
//   Time       `frame.time` is Unity's `_Time` = (t/20, t, 2t, 3t), t = seconds since sketch load.
//   Audio      `frame.audioFlags.x` is the global AUDIO_REACTIVE keyword; `frame.beatOutput`,
//              `beatOutputAccum`, `audioVolume`, `peakBandLevels` are `_BeatOutput`, ...; the
//              waveform and FFT textures (PLTexWaveform, PLTexFFT) are `_WaveFormTex` and `_FFTTex`.
//   Material   per-shader numbers arrive through `mat.fparams` / `mat.cparams` (matF / matC), in the
//              order the shader's `ShaderCatalog.Entry` declares them.
//
// ENTRY POINT TEMPLATES (copy the signatures; the binding indices are fixed by the engine)
//
//   vertex BrushVaryingEx vs_name(uint vid [[vertex_id]],
//       uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
//       device const uchar* verts [[buffer(PLBindVertices)]],
//       constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
//       constant PLViewUniforms* views [[buffer(PLBindView)]],
//       constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
//       constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
//       constant PLDrawParams& dp [[buffer(PLBindDraw)]])
//
//   fragment BrushOut fs_name(BrushVaryingEx in [[stage_in]],
//       constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
//       constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
//       texture2d<float> mainTex [[texture(PLTexMain)]],       sampler mainSampler [[sampler(PLSamplerMain)]],
//       texture2d<float> bumpMap [[texture(PLTexBump)]],       sampler bumpSampler [[sampler(PLSamplerBump)]],
//       texture2d<float> maskTex [[texture(PLTexMask)]],       sampler maskSampler [[sampler(PLSamplerMask)]],
//       texture2d<float> waveTex [[texture(PLTexWaveform)]],
//       texture2d<float> fftTex  [[texture(PLTexFFT)]],        sampler audioSampler [[sampler(PLSamplerAudio)]])
//   (declare only the parameters you read; the engine binds all of them for every brush draw, and
//   the views and canvas buffers are bound to the fragment stage too: PLBindView, PLBindCanvas.)

#pragma once

#include <metal_stdlib>
#include "../../PlumeShaderTypes/include/PlumeShaderTypes.h"
using namespace metal;

constant ushort FC_FAMILY [[function_constant(PLFCFamily)]];
constant bool   FC_VERTEX_MATERIAL [[function_constant(PLFCVertexMaterial)]];
// Declared once even when the runtime-compile fallback concatenates every .metal file into one
// translation unit (Composite.metal declares the same constants under the same guards).
#ifndef PL_FC_GLOW_OUT_DECLARED
#define PL_FC_GLOW_OUT_DECLARED
constant bool   FC_GLOW_OUT  [[function_constant(PLFCGlowOut)]];
#endif
#ifndef PL_FC_AMPLIFIED_DECLARED
#define PL_FC_AMPLIFIED_DECLARED
constant bool   FC_AMPLIFIED [[function_constant(PLFCAmplified)]];
#endif

// ---------------------------------------------------------------------------------------------
// Vertex pulling
// ---------------------------------------------------------------------------------------------

/// One stored vertex of any family, widened to the attributes brush shaders read.
struct BrushVertex {
  float3 position;   // canvas space, decimetres
  float3 normal;     // canvas space; (0, 1, 0) for families that store none
  float4 tangent;    // xyz canvas space, w handedness; zero for families that store none
  float3 uv0;        // texcoord0 as stored: u, v, z = width / radius / 0 (genius particles: u, v, 0)
  float4 uv1;        // texcoord1: strokeOffset family xyz = offset (w = 0); lifetimeQuad family
                     // xyz = corner - centre, w = birth time; zero otherwise
  float4 color;      // gamma-space RGBA, 0..1
};

/// Reads vertex `vid` of the bound arena. `family` is FC_FAMILY (PLVertexFamily).
static inline BrushVertex brushPullVertex(device const uchar* verts, uint vid, ushort family) {
  BrushVertex o;
  o.normal = float3(0.0, 1.0, 0.0);
  o.tangent = float4(0.0);
  o.uv1 = float4(0.0);
  switch (family) {
    case PLFamilyStroke:
    case PLFamilyStrokeOffset:
    case PLFamilyLifetimeQuad: {
      const uint stride = family == PLFamilyStroke ? 56u : (family == PLFamilyStrokeOffset ? 68u : 72u);
      device const uchar* v = verts + (ulong)vid * stride;
      o.position = float3(*(device const packed_float3*)(v));
      o.normal = float3(*(device const packed_float3*)(v + 12));
      o.tangent = float4(*(device const packed_float4*)(v + 24));
      o.uv0 = float3(*(device const packed_float3*)(v + 40));
      o.color = float4(*(device const uchar4*)(v + 52)) * (1.0 / 255.0);
      if (family == PLFamilyStrokeOffset) {
        o.uv1 = float4(float3(*(device const packed_float3*)(v + 56)), 0.0);
      } else if (family == PLFamilyLifetimeQuad) {
        o.uv1 = float4(*(device const packed_float4*)(v + 56));
      }
      break;
    }
    case PLFamilyParticle: {
      device const uchar* v = verts + (ulong)vid * 60u;
      o.position = float3(*(device const packed_float3*)(v));
      o.uv0 = float3(float2(*(device const packed_float2*)(v + 36)), 0.0);
      o.color = float4(*(device const uchar4*)(v + 52)) * (1.0 / 255.0);
      break;
    }
    default: {   // PLFamilyHull
      device const uchar* v = verts + (ulong)vid * 40u;
      o.position = float3(*(device const packed_float3*)(v));
      o.normal = float3(*(device const packed_float3*)(v + 12));
      o.uv0 = float3(*(device const packed_float3*)(v + 24));
      o.color = float4(*(device const uchar4*)(v + 36)) * (1.0 / 255.0);
      break;
    }
  }
  return o;
}

/// Canvas -> TB room (Unity "world"): a point (decimetres) and a direction.
static inline float3 brushToTb(constant PLCanvasUniforms& canvas, float3 pCanvas) {
  return (canvas.tbRoomFromCanvas * float4(pCanvas, 1.0)).xyz;
}
static inline float3 brushDirToTb(constant PLCanvasUniforms& canvas, float3 dCanvas) {
  return (canvas.tbRoomFromCanvas * float4(dCanvas, 0.0)).xyz;
}

/// The eye (index into the view uniforms) this vertex is for.
static inline uint brushEye(constant PLDrawParams& dp, uint amp) {
  return FC_AMPLIFIED ? dp.eyeBase + amp : dp.eyeBase;
}

// ---------------------------------------------------------------------------------------------
// Varyings and outputs
// ---------------------------------------------------------------------------------------------

/// The small varying of the generic vertex colour / textured brush (vs_brush / fs_brush).
struct BrushVarying {
  float4 position [[position]];
  float4 color;
  float3 normalTb;
  float2 uv;                 // texcoord0.xy with v flipped: Unity v runs up, Metal texture rows run down
  float  viewDepth;          // -z_view in metres (clip.w), written to the glow target
  uint   eye [[flat]];       // index into the view uniforms
};

/// The superset varying of the per-shader pipelines (`vs_brush_ex` and any custom vertex stage
/// that writes it). Fragments that take it must be paired with a vertex function that returns it.
struct BrushVaryingEx {
  float4 position [[position]];
  float4 color;              // vertex colour 0..1 (gamma), possibly animated by the vertex stage
  float3 normalTb;           // TB room
  float4 tangentTb;          // xyz TB room, w handedness
  float2 uv;                 // texcoord0.xy, v flipped for Metal texture rows (use for textures)
  float3 uv0;                // texcoord0 as stored (v NOT flipped; z = width / radius), use for procedural maths
  float4 uv1;                // texcoord1 (see BrushVertex)
  float3 posTb;              // TB room position, decimetres: upstream's `worldPos`
  float  viewDepth;          // -z_view in metres (clip.w), written to the glow target
  uint   eye [[flat]];       // index into the view uniforms
};

struct BrushOut {
  float4 color [[color(0)]];
  float  glow  [[color(1), function_constant(FC_GLOW_OUT)]];
};

/// The selection tint (room-and-sharing plan B1): selected strokes are drawn through a canvas block whose `params.y`
/// is the selection mix (SelectionRuntime.swift); every other draw has 0 there and keeps its colour (one uniform
/// branch). A light blue wash, subtle on purpose: the selection box is the main marker.
constant float3 kBrushSelectionTint = float3(0.55, 0.80, 1.0);
static inline float4 brushSelectionTint(float4 color, constant PLCanvasUniforms& canvas) {
  const float k = canvas.params.y;
  if (k <= 0.0) { return color; }
  return float4(mix(color.rgb, kBrushSelectionTint * max(max(color.r, color.g), max(color.b, 0.35)), 0.35 * k), color.a);
}

/// Fills a BrushVaryingEx for the vertex `v` after the shader has (optionally) displaced `posTb`.
static inline BrushVaryingEx brushMakeVarying(BrushVertex v, float3 posTb, float4 color,
                                              constant PLCanvasUniforms& canvas,
                                              constant PLViewUniforms* views, uint eye) {
  BrushVaryingEx o;
  o.position = views[eye].clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(color, canvas);
  o.normalTb = brushDirToTb(canvas, v.normal);
  o.tangentTb = float4(brushDirToTb(canvas, v.tangent.xyz), v.tangent.w);
  o.uv = float2(v.uv0.x, 1.0 - v.uv0.y);
  o.uv0 = v.uv0;
  o.uv1 = v.uv1;
  o.posTb = posTb;
  o.viewDepth = o.position.w;
  o.eye = eye;
  return o;
}

/// True when an additive fragment adds (almost) nothing: discard it, or it still claims glow depth over
/// passthrough (the composite takes the nearest glow distance of every additive fragment that is drawn).
static inline bool brushAddsNothing(float3 addedRgb) {
  return max(addedRgb.r, max(addedRgb.g, addedRgb.b)) < (1.0 / 2048.0);
}

/// Glow-target write every additive fragment performs (the composite derives alpha and depth from it).
static inline BrushOut brushOut(float4 color, float viewDepth) {
  BrushOut o;
  o.color = color;
  if (FC_GLOW_OUT) { o.glow = viewDepth; }
  return o;
}

// ---------------------------------------------------------------------------------------------
// Material parameters
// ---------------------------------------------------------------------------------------------
static inline float  matF(constant PLMaterialUniforms& m, uint i) { return m.fparams[i >> 2][i & 3u]; }
static inline float4 matC(constant PLMaterialUniforms& m, uint i) { return m.cparams[i]; }
static inline bool   matFlag(constant PLMaterialUniforms& m, uint flag) { return (m.flags & flag) != 0u; }

// ---------------------------------------------------------------------------------------------
// Colour and HDR (Brush.cginc, Hdr.cginc)
// ---------------------------------------------------------------------------------------------

// HDR emissive boost of the Bloom family (Assets/Shaders/Include/Brush.cginc:26-37). Ported
// exactly: a Light colour (0.3, 0.8, 1.0) at gain 0.45 becomes (12.7, 110.2, 180.0), so the core of a
// stroke goes white-hot once the composite clips it, and only strongly saturated colours keep a hue.
static inline float4 bloomColor(float4 color, float gain) {
  // Guarantee at least a little of all three channels: fully-saturated strokes (two non-zero
  // channels) then clip to white instead of a secondary colour.
  const float cmin = length(color.rgb) * 0.05;
  color.rgb = max(color.rgb, float3(cmin));
  // The pow() also runs on alpha: removing it brightens pressure-sensitive strokes (upstream note).
  color = pow(color, float4(2.2));
  color.rgb *= 2.0 * exp(gain * 10.0);
  return color;
}

// Hdr.cginc decodeHdr: "always clamp to max to avoid massive brain-melting output spikes".
constant float kHdrMax = 30001.0;

// Brush.cginc GetAnimatedSelectionColor: selection outlines must be visible even on black.
static inline float4 tbAnimatedSelectionColor(float4 color, constant PLFrameUniforms& frame) {
  return color + sin(frame.time.w * 2.0) * 0.1 + 0.2;
}

// ---------------------------------------------------------------------------------------------
// Scene lighting and fog (PLFrameUniforms.light0/1, ambientColor, fogColor/fogParams)
// ---------------------------------------------------------------------------------------------

/// Unity forward-base Lambert with the two scene lights: ambient + sum(light colour * max(0, n . l)).
/// `nTb` is a unit normal in TB room space. Colours are HDR (colour x intensity) like upstream's lights.
static inline float3 tbLambertLight(float3 nTb, constant PLFrameUniforms& frame) {
  const float3 l0 = frame.light0Color.rgb * max(0.0, dot(nTb, frame.light0Dir.xyz));
  const float3 l1 = frame.light1Color.rgb * max(0.0, dot(nTb, frame.light1Dir.xyz));
  return frame.ambientColor.rgb + l0 + l1;
}

/// Unity FogMode.Exp2 (UNITY_APPLY_FOG): the fraction of the fog colour mixed in at `viewDepth` metres.
/// 0 when the environment has no fog. One Tilt Brush unit is 10 cm.
static inline float tbFogAmount(float viewDepthMeters, constant PLFrameUniforms& frame) {
  if (frame.fogColor.w < 0.5) { return 0.0; }
  const float x = frame.fogParams.x * (viewDepthMeters * 10.0) * 1.2011224;   // density / sqrt(ln 2)
  return 1.0 - saturate(exp2(-x * x));
}

/// `UNITY_APPLY_FOG(fogCoord, color)` with the scene's fog colour (additive shaders fog towards black: pass float3(0)).
static inline float3 tbApplyFog(float3 rgb, float3 fogRgb, float viewDepthMeters, constant PLFrameUniforms& frame) {
  return mix(rgb, fogRgb, tbFogAmount(viewDepthMeters, frame));
}

// ---------------------------------------------------------------------------------------------
// Music-reactive helpers (Brush.cginc:46-86)
// ---------------------------------------------------------------------------------------------

/// True when audio-reactive animation is on (upstream: the global AUDIO_REACTIVE keyword).
static inline bool tbAudioReactive(constant PLFrameUniforms& frame) { return frame.audioFlags.x > 0.5; }

// Brush.cginc randomizeByColor: a random value seeded by colour between 0 and 2 pi.
static inline float tbRandomizeByColor(float4 color) {
  const float PI = 3.14159265359;
  const float val = (3.0 * color.r + 2.0 * color.g + color.b) * 1000.0;
  return 2.0 * PI * fmod(val, 1.0);
}

static inline float3 tbRandomNormal(float3 color) {
  const float noiseX = fract(sin(color.x)) * 46336.23745;
  const float noiseY = fract(sin(color.y)) * 34748.34744;
  const float noiseZ = fract(sin(color.z)) * 59998.47362;
  return normalize(float3(noiseX, noiseY, noiseZ));
}

static inline float4 tbMusicReactiveColor(float4 color, float beat) {
  const float randomOffset = tbRandomizeByColor(color);
  color.xyz = color.xyz * 0.5 + color.xyz * saturate(sin(beat * 3.14159 + randomOffset));
  return color;
}

/// Brush.cginc musicReactiveAnimationWorldSpace: `posTb` is the TB-room position, `t` runs 0..1 along the stroke.
static inline float3 tbMusicReactiveAnimation(float3 posTb, float4 color, float beat, float t,
                                              constant PLFrameUniforms& frame) {
  const float intensity = 0.15;
  const float randomOffset = 2.0 * 3.14159 * tbRandomizeByColor(color) + frame.time.w + posTb.z;
  // The first sin makes the start and end of the stroke (uv 0..1) hold still; the second makes it
  // vibrate along the stroke like a plucked string, at a frequency defined by the colour.
  return posTb + tbRandomNormal(color.rgb) * beat * sin(t * 3.14159) * sin(randomOffset) * intensity;
}

// ---------------------------------------------------------------------------------------------
// TBNoise: Ashima Arts / Ian McEwan 2D simplex noise and the curl built on it (Noise.cginc).
//
// Description : Array and textureless GLSL 2D simplex noise function.
//      Author : Ian McEwan, Ashima Arts.
//  Maintainer : ijm
//     Lastmod : 20110822 (ijm)
//     License : Copyright (C) 2011 Ashima Arts. All rights reserved.
//               Distributed under the MIT License. See LICENSE file.
//               https://github.com/ashima/webgl-noise
// Only the 2D variant is ported: `curlX/Y/Z` (Bubbles, Smoke, Electricity, ...) are built from it.
// ---------------------------------------------------------------------------------------------
static inline float2 tbMod289(float2 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
static inline float3 tbMod289(float3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
static inline float3 tbPermute(float3 x) { return tbMod289(((x * 34.0) + 1.0) * x); }

static inline float tbSnoise(float2 v) {
  const float4 C = float4(0.211324865405187,    // (3.0-sqrt(3.0))/6.0
                          0.366025403784439,    // 0.5*(sqrt(3.0)-1.0)
                          -0.577350269189626,   // -1.0 + 2.0 * C.x
                          0.024390243902439);   // 1.0 / 41.0
  // First corner
  float2 i = floor(v + dot(v, C.yy));
  const float2 x0 = v - i + dot(i, C.xx);
  // Other corners
  const float2 i1 = (x0.x > x0.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
  float4 x12 = x0.xyxy + C.xxzz;
  x12.xy -= i1;
  // Permutations
  i = tbMod289(i);
  const float3 p = tbPermute(tbPermute(i.y + float3(0.0, i1.y, 1.0)) + i.x + float3(0.0, i1.x, 1.0));
  float3 m = max(0.5 - float3(dot(x0, x0), dot(x12.xy, x12.xy), dot(x12.zw, x12.zw)), 0.0);
  m = m * m;
  m = m * m;
  // Gradients: 41 points uniformly over a line, mapped onto a diamond.
  const float3 x = 2.0 * fract(p * C.www) - 1.0;
  const float3 h = abs(x) - 0.5;
  const float3 ox = floor(x + 0.5);
  const float3 a0 = x - ox;
  // Normalise gradients implicitly by scaling m (approximation of m *= inversesqrt(a0*a0 + h*h))
  m *= 1.79284291400159 - 0.85373472095314 * (a0 * a0 + h * h);
  float3 g;
  g.x = a0.x * x0.x + h.x * x0.y;
  g.yz = a0.yz * x12.xz + h.yz * x12.yw;
  return 130.0 * dot(m, g);
}

static inline float3 tbSnoise3D(float3 v) {
  return float3(tbSnoise(float2(v.x, v.y)), tbSnoise(float2(v.y, v.z)), tbSnoise(float2(v.z, v.x)));
}

static inline float tbCurlX(float3 v, float d) {
  return ((tbSnoise3D(float3(v.x, v.y + d, v.z)).z - tbSnoise3D(float3(v.x, v.y - d, v.z)).z)
        - (tbSnoise3D(float3(v.x, v.y, v.z + d)).y - tbSnoise3D(float3(v.x, v.y, v.z - d)).y)) / 2 / d;
}

static inline float tbCurlY(float3 v, float d) {
  return ((tbSnoise3D(float3(v.x, v.y, v.z + d)).x - tbSnoise3D(float3(v.x, v.y, v.z - d)).x)
        - (tbSnoise3D(float3(v.x + d, v.y, v.z)).z - tbSnoise3D(float3(v.x - d, v.y, v.z)).z)) / 2 / d;
}

static inline float tbCurlZ(float3 v, float d) {
  return ((tbSnoise3D(float3(v.x + d, v.y, v.z)).y - tbSnoise3D(float3(v.x - d, v.y, v.z)).y)
        - (tbSnoise3D(float3(v.x, v.y + d, v.z)).x - tbSnoise3D(float3(v.x, v.y - d, v.z)).x)) / 2 / d;
}

/// float3(curlX, curlY, curlZ) at `v` with step `d`: the `disp = float3(1,0,0) * curlX(...) + ...` idiom.
static inline float3 tbCurl(float3 v, float d) {
  return float3(tbCurlX(v, d), tbCurlY(v, d), tbCurlZ(v, d));
}
