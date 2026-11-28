// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Genius particles (vertex family D): Bubbles, Embers, Smoke, Snow, Stars and Dots.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Assets/Shaders/Include/Particles.cginc   OrientParticle, SpreadProgress, _ParticleUnpackTime
//   Assets/Resources/Brushes/Basic/{Bubbles,Embers,Smoke,Snow,Stars,Dots}/<Name>.shader
//   Assets/ThirdParty/Shaders/Noise.cginc    2D simplex noise and curl (Ian McEwan, Ashima Arts, MIT)
// (renderer-spec 7.1 `TBParticles.h`; the noise it needs is in PlumeBrushCommon.h, the helpers here
// are `static inline` and used by this file only.)
//
// How a particle is stored (StrokeKit GeniusParticlesBrush, PLParticleVertex): the CPU writes a
// randomly oriented quad; `corner` is the CPU position of this vertex, `center` the quad centre,
// `origin` the spawn point (the particle "sprays" from there), uv0 = (u, v, roll, birth time) and
// `corner` (the stored vertex index 0..3, upstream `SV_VertexID & 3`). The vertex stage rebuilds a
// camera-facing quad of half-size length(corner - center) / sqrt(2) around the animated centre.
//
// Camera: quads face the *centre eye* (`PLViewUniforms.centerEyePosTbRoom` / `centerEyeUpTbRoom`) so both
// eyes see the same quad. If the host does not fill `centerEyeUpTbRoom` the up vector is derived
// from this view's clip matrix (same result for a single view); `centerEyePosTbRoom` is used as given.
//
// Audio: Embers, Snow, Stars and Dots have an AUDIO_REACTIVE branch upstream. It runs when
// `tbAudioReactive(frame)` (RenderSettings.audio != .off): Embers lift with the FFT and brighten with
// the kick, Snow pulses and shivers with the high-pass beat, Stars twinkle to the accumulated beat,
// Dots ride the spectrum (see `ptEmbersDisplacement`, the Snow/Dots blocks of `vs_particle` and the
// Embers/Stars/Dots recipes of `fs_particle`).
//
// Per-brush constants (_ScrollRate, _ScrollDistance, _ScrollJitter*, _SpreadRate) live in the
// material block. The block is bound to the fragment stage by the engine; the vertex stage reads it
// only when the pipeline is built with FC_VERTEX_MATERIAL (the engine must then bind the block with
// setVertexBuffer too). Without it the particles are billboarded and spread with the default
// rate but do not drift; everything that is a colour (sparkle, fade, ramps) runs in the fragment
// stage and animates either way.
//
// Colour and units: gamma space, decimetres (kDecimetersToWorldUnits = 1), time from
// PLFrameUniforms.time = (t/20, t, 2t, 3t) with t = seconds since the sketch was loaded, the clock
// that birth times use (BirthTimeClock).

#include "PlumeBrushCommon.h"

// ---------------------------------------------------------------------------------------------
// TBParticles (Particles.cginc)
// ---------------------------------------------------------------------------------------------
constant float kRecipSquareRootOfTwo = 0.70710678;
// `_GeniusParticlePreviewLifetime` (must be > 0) = StrokeKit BaseBrush.previewDuration.
constant float kGeniusParticlePreviewLifetime = 0.2;
// `_SpreadRate` shader default; the real value comes from the material when it is bound to the vertex stage.
constant float kDefaultSpreadRate = 1.539;
// Hdr.cginc decodeHdr clamp.
constant float kParticleHdrMax = 30001.0;

// Position of one corner of a camera-oriented quad (Particles.cginc `_RotatedQuadCorner`).
//   up, rt   quad basis axes, unit length      halfSize  centre to edge
//   corner   0..3: 0 = (-1,-1), 1 = (+1,-1), 2 = (-1,+1), 3 = (+1,+1) in quad space (x right, y up)
//   rotation radians, counter-clockwise in the plane of the quad
static inline float3 tbRotatedQuadCorner(float3 up, float3 rt, float3 center, float halfSize,
                                         uint corner, float rotation) {
  const float2 pos = halfSize * float2(float(corner == 1u || corner == 3u) * 2.0 - 1.0,
                                       float(corner == 2u || corner == 3u) * 2.0 - 1.0);
  const float c = cos(rotation);
  const float s = sin(rotation);
  const float2 rotated = float2(c * pos.x - s * pos.y, s * pos.x + c * pos.y);   // mul(float2x2(c,-s,s,c), pos)
  return rotated.x * rt + rotated.y * up + center;
}

// The camera's up direction in TB room space (not unit length, only the direction matters). The
// engine's centre-eye up when it fills one, else derived from the clip matrix: with
// clip = P * V * W, row 3 of clip is the forward direction, row 1 is P11 * up + P12 * back, so
// removing the forward component leaves P11 * up (P11 > 0).
static inline float3 tbCameraUpIsh(constant PLViewUniforms& view) {
  const float3 given = view.centerEyeUpTbRoom.xyz;
  if (dot(given, given) > 0.25) { return given; }
  const float4x4 m = view.clipFromTbRoom;
  const float3 rowY = float3(m[0][1], m[1][1], m[2][1]);
  const float3 fwd = normalize(float3(m[0][3], m[1][3], m[2][3]));
  return rowY - dot(rowY, fwd) * fwd;
}

// Particles.cginc OrientParticle_WS: a quad centred on `center` whose plane is perpendicular to the
// line from the camera to the centre (not parallel to the screen), rolled by `rotation`.
static inline float3 tbOrientParticle(float3 center, float halfSize, uint corner, float rotation,
                                      float3 camPos, float3 upIsh) {
  const float3 fwd = center - camPos;
  float3 rt = cross(upIsh, fwd);
  // Looking straight along `upIsh` (degenerate): fall back to a horizontal right vector.
  rt = dot(rt, rt) > 1e-18 ? normalize(rt) : float3(1.0, 0.0, 0.0);
  const float3 up = normalize(cross(fwd, rt));
  return tbRotatedQuadCorner(up, rt, center, halfSize, corner & 3u, rotation);
}

// ---------------------------------------------------------------------------------------------
// Per-brush vertex displacement (decimetres, scene space). `col` is the vertex colour in 0..1,
// whose alpha is a random seed for Embers, Snow, Stars and Bubbles (m_RandomizeAlpha).
// ---------------------------------------------------------------------------------------------

// Bubbles.shader computeDisplacement(seed = centre, timeOffset = 1): jitter plus curl-noise drift.
static inline float3 ptBubblesDisplacement(float3 seed, constant PLFrameUniforms& frame,
                                           constant PLMaterialUniforms& m) {
  const float time = frame.time.y;
  const float t = time * m.scrollRate + 1.0;
  float3 jitter;
  jitter.x = sin(t + time + seed.z * m.scrollJitterFrequency);
  jitter.z = cos(t + time + seed.x * m.scrollJitterFrequency);
  jitter.y = cos(t * 1.2 + time + seed.x * m.scrollJitterFrequency);
  jitter *= m.scrollJitterIntensity;
  const float3 v = (seed + jitter) * 0.1 + frame.time.x * 5.0;
  const float d = 30.0;
  const float3 curl = float3(tbCurlX(v, d), tbCurlY(v, d), tbCurlZ(v, d)) * 10.0;
  return jitter + curl;
}

// Embers.shader ComputeDisplacement(pos, seed, t01): drifts along _ScrollDistance with jitter.
// `fftLift` is the AUDIO_REACTIVE term `tex2Dlod(_FFTTex, pos.y).b * 2 + .1` (0 without audio).
static inline float3 ptEmbersDisplacement(float3 pos, float seed, float fftLift, constant PLFrameUniforms& frame,
                                          constant PLMaterialUniforms& m) {
  const float time = frame.time.y;
  const float t01 = fmod(time * m.scrollRate + seed * 10.0, 1.0);
  float3 dispVec = m.scrollDistance.xyz * t01;
  dispVec.x += sin(t01 * m.scrollJitterFrequency + seed * 100.0 + time + pos.z) * m.scrollJitterIntensity;
  dispVec.y += (fmod(seed * 100.0, 1.0) - 0.5) * m.scrollDistance.y * t01;
  dispVec.z += cos(t01 * m.scrollJitterFrequency + seed * 100.0 + time + pos.x) * m.scrollJitterIntensity;
  dispVec.y += fftLift;
  return dispVec;
}

// Snow.shader: a looping fall with sideways jitter.
static inline float3 ptSnowDisplacement(float seed, constant PLFrameUniforms& frame,
                                        constant PLMaterialUniforms& m) {
  const float time = frame.time.y;
  const float t = fmod(time * m.scrollRate + seed, 1.0);
  float3 dispVec = (t - 0.5) * m.scrollDistance.xyz;
  dispVec.x += sin(t * m.scrollJitterFrequency + time) * m.scrollJitterIntensity;
  dispVec.z += cos(t * m.scrollJitterFrequency * 0.5 + time) * m.scrollJitterIntensity;
  return dispVec;
}

// Smoke.shader: curl-noise drift of the centre in world (here TB room) space.
static inline float3 ptSmokeDisplacement(float3 centerTb, constant PLFrameUniforms& frame) {
  const float time = frame.time.x * 5.0;
  const float d = 30.0;
  const float freq = 0.1;
  const float3 q = centerTb * freq + time;
  return float3(tbCurlX(q, d), tbCurlY(q, d), tbCurlZ(q, d)) * 5.0;
}

// ---------------------------------------------------------------------------------------------
// Vertex stage
// ---------------------------------------------------------------------------------------------
struct ParticleVarying {
  float4 position [[position]];
  float4 color [[flat]];       // vertex colour (0..1); alpha = random seed or opacity, constant per particle
  float2 uv;                   // texcoord0.xy with v flipped (Unity v runs up, Metal rows run down)
  float  viewDepth;            // clip.w = view depth in metres, written to the glow target
  float  waveform;             // Dots with audio: spectrum height at this corner (stretches the sprite); else 0
};

vertex ParticleVarying vs_particle(uint vid [[vertex_id]],
                                   uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                   device const PLParticleVertex* verts [[buffer(PLBindVertices)]],
                                   constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                   constant PLViewUniforms* views [[buffer(PLBindView)]],
                                   constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                   constant PLDrawParams& dp [[buffer(PLBindDraw)]],
                                   constant PLMaterialUniforms* material [[buffer(PLBindMaterial),
                                                                            function_constant(FC_VERTEX_MATERIAL)]],
                                   texture2d<float> fftTex [[texture(PLTexFFT)]],
                                   sampler audioSampler [[sampler(PLSamplerAudio)]])
{
  const PLParticleVertex v = verts[vid];
  const float4 uv0 = float4(v.uv0);             // u, v, roll, birth time (negative = preview)
  const float4 col = float4(v.color) * (1.0 / 255.0);
  const float time = frame.time.y;              // _Time.y

  uint eye = dp.eyeBase;
  if (FC_AMPLIFIED) { eye += amp; }

  // Brush recipe and constants (vertex-visible only when the engine binds the material block).
  uint kind = PLParticleNone;
  float spreadRate = kDefaultSpreadRate;
  bool spreads = true;
  if (FC_VERTEX_MATERIAL) {
    kind = (material->flags & PLMatParticleKindMask) >> PLMatParticleKindShift;
    spreadRate = material->spreadRate;
    spreads = (kind != PLParticleSmoke && kind != PLParticleDots);   // those two sit at their final place
  }

  // _ParticleUnpackTime: a negative birth time marks a preview particle that shrinks away.
  const float birth = abs(uv0.w);
  float sizeAdjust = 1.0;
  if (uv0.w < 0.0) {
    const float life01 = clamp((time - birth) / kGeniusParticlePreviewLifetime, 0.0, 1.0);
    sizeAdjust = 1.0 - life01 * life01;
  }
  // GetParticleHalfSize (canvas units), then to TB room units.
  const float3 corner = float3(v.position);
  const float3 centerFinal = float3(v.center);
  const float halfSizeCanvas = length(corner - centerFinal) * kRecipSquareRootOfTwo * sizeAdjust;
  const float halfSize = halfSizeCanvas * length(canvas.tbRoomFromCanvas[0].xyz);

  // SpreadProgress / SpreadParticle: exponential decay from the spawn origin to the resting centre.
  float progress = 1.0;
  float3 centerCanvas = centerFinal;
  if (spreads) {
    const float age = max(0.0, abs(time) - birth);
    progress = 1.0 - exp(-spreadRate * age);
    centerCanvas = mix(float3(v.origin), centerFinal, progress);
  }
  float3 centerTb = (canvas.tbRoomFromCanvas * float4(centerCanvas, 1.0)).xyz;
  const bool audio = tbAudioReactive(frame);

  // Per-brush drift, in decimetres of scene space, mapped to TB room with xf_CS.
  if (FC_VERTEX_MATERIAL) {
    constant PLMaterialUniforms& m = *material;
    float3 disp = float3(0.0);
    switch (kind) {
      case PLParticleBubbles: disp = progress * ptBubblesDisplacement(centerCanvas, frame, m); break;
      case PLParticleEmbers: {
        // AUDIO_REACTIVE: the spectrum (peak, power-curved) at the ember's canvas height lifts it.
        const float lift = audio ? fftTex.sample(audioSampler, float2(centerCanvas.y, 0.0), level(0)).b * 2.0 + 0.1 : 0.0;
        disp = progress * ptEmbersDisplacement(centerCanvas, col.a, lift, frame, m);
        break;
      }
      case PLParticleSnow:    disp = progress * ptSnowDisplacement(col.a, frame, m); break;
      case PLParticleSmoke:   disp = ptSmokeDisplacement(centerTb, frame); break;
      default: break;
    }
    centerTb += (frame.xf_CS * float4(disp, 0.0)).xyz;
  }

  constant PLViewUniforms& view = views[eye];
  const float4 ce = view.centerEyePosTbRoom;
  const float3 camPos = ce.w != 0.0 ? ce.xyz : view.eyePosTbRoom.xyz;
  float3 posTb = tbOrientParticle(centerTb, halfSize, v.corner, uv0.z, camPos, tbCameraUpIsh(view));

  float4 outColor = col;
  float waveform = 0.0;
  if (FC_VERTEX_MATERIAL && audio) {
    constant PLMaterialUniforms& m = *material;
    if (kind == PLParticleSnow) {
      // Snow.shader AUDIO_REACTIVE: colour pulse and a plucked-string shiver of every corner with the
      // high-pass beat (_BeatOutput.w); `t` is the corner's own height, so the corners move apart.
      outColor = tbMusicReactiveColor(col, frame.beatOutput.w);
      posTb = tbMusicReactiveAnimation(posTb, col, frame.beatOutput.w, posTb.y * 5.0, frame);
    } else if (kind == PLParticleDots) {
      // Dots.shader AUDIO_REACTIVE: each corner is pushed along _WaveformIntensity by the spectrum at its
      // world x (scrolling with the accumulated bass beat); the fragment stretches the sprite to match.
      const float x = fmod(posTb.x * m.waveformFreq + frame.beatOutputAccum.z * 0.5, 1.0);
      waveform = fftTex.sample(audioSampler, float2(x, 0.0), level(0)).b * 0.25;
      posTb += brushDirToTb(canvas, waveform * m.waveformIntensity.xyz);
    }
  }

  ParticleVarying o;
  o.position = view.clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(outColor, canvas);
  o.uv = float2(uv0.x, 1.0 - uv0.y);
  o.viewDepth = o.position.w;
  o.waveform = waveform * 15.0;
  return o;
}

// ---------------------------------------------------------------------------------------------
// Fragment stage: the sprite recipe of each brush
// ---------------------------------------------------------------------------------------------
struct ParticleOut {
  float4 color [[color(0)]];
  float  glow  [[color(1), function_constant(FC_GLOW_OUT)]];
};

fragment ParticleOut fs_particle(ParticleVarying in [[stage_in]],
                                 constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                 constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                 texture2d<float> mainTex [[texture(PLTexMain)]],
                                 sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const uint flags = mat.flags;
  const uint kind = (flags & PLMatParticleKindMask) >> PLMatParticleKindShift;
  const float time = frame.time.y;
  const bool audio = tbAudioReactive(frame);
  float2 uv = in.uv;
  if (audio && kind == PLParticleDots) {
    // Dots.shader AUDIO_REACTIVE: deform the sprite's v by the spectrum displacement, enveloped by
    // |v - .5| so the edges stay clean (the arithmetic is on Unity's v, which runs up).
    const float v = 1.0 - uv.y;
    const float vDistance = abs(v - 0.5) * 2.0;
    const float vStretched = (v - 0.5) * (0.5 - abs(in.waveform)) * 2.0 + 0.5;
    uv.y = 1.0 - mix(vStretched, v, vDistance);
  }
  const float4 tex = (flags & PLMatTextured) != 0u ? mainTex.sample(mainSampler, uv) : float4(1.0);
  const float4 col = in.color;
  const float4 tint = mat.tintColor;

  float3 rgb = col.rgb * tex.rgb;     // generic sprite: vertex colour * texture, alpha = vertex alpha * texture
  float a = col.a * tex.a;
  bool srcAlphaBlend = false;         // Blend SrcAlpha One: the blender multiplies rgb by a

  switch (kind) {
    case PLParticleBubbles: {
      // Bubbles.shader: texture rgb is tinted by the brush colour, texture alpha is an untinted
      // white "highlight" that is added on top. ColorMask RGB, so alpha is not written.
      rgb = col.rgb * tex.rgb + tex.a;
      a = 1.0;
      break;
    }
    case PLParticleEmbers: {
      // Embers.shader: bright at birth, ramped down over the loop, with a sparkle; alpha is a seed.
      const float seed = col.a;
      const float t01 = fmod(time * mat.scrollRate + seed * 10.0, 1.0);
      const float3 incolor = col.rgb;
      const float sparkle = pow(abs(sin(time * 3.0 + seed * 10.0)), 30.0);
      float3 c = incolor + pow(1.0 - t01, 10.0) * incolor * 200.0;
      c += incolor * sparkle * 50.0;
      if (audio) { c = c * 0.5 + 2.0 * frame.beatOutput.x * c; }       // AUDIO_REACTIVE: boost on the kick
      c *= incolor * pow(1.0 - t01, 2.0) * 5.0;                       // dim over lifetime
      const float4 o = 2.0 * float4(c, seed) * tint * tex;
      rgb = o.rgb * o.a;
      a = 1.0;
      break;
    }
    case PLParticleSmoke: {
      // Smoke.shader: sprite * colour * _TintColor, SrcAlpha One.
      const float4 c = tex * col * tint;
      rgb = c.rgb;
      a = c.a;
      srcAlphaBlend = true;
      break;
    }
    case PLParticleSnow: {
      // Snow.shader: alpha is a looping fade pow(1 - |2(t - .5)|, 3), SrcAlpha One.
      const float t = fmod(time * mat.scrollRate + col.a, 1.0);
      const float fade = pow(1.0 - abs(2.0 * (t - 0.5)), 3.0);
      const float4 c = 2.0 * float4(col.rgb, fade) * tint * tex;
      rgb = c.rgb;
      a = c.a;
      srcAlphaBlend = true;
      break;
    }
    case PLParticleStars: {
      // Stars.shader: 800 * |sin|^20 twinkle with a per-star phase from the colour alpha.
      const float phase = col.a * (2.0 * M_PI_F);
      float brightness;
      if (audio) {
        // AUDIO_REACTIVE: the twinkle runs on the accumulated high-pass beat and flares with it.
        brightness = 800.0 * pow(abs(sin(frame.beatOutputAccum.w * mat.sparkleRate + phase)), 20.0);
        brightness = brightness * 0.25 + 2.0 * brightness * frame.beatOutput.w;
      } else {
        brightness = 800.0 * pow(abs(sin(time * mat.sparkleRate + phase)), 20.0);
      }
      const float4 c = float4(col.rgb * brightness, 1.0) * tex;
      rgb = c.rgb * c.a;
      a = 1.0;
      break;
    }
    case PLParticleDots: {
      // Dots.shader: colour * _BaseGain (alpha too), then only the alpha channel gets the emission boost.
      float4 c = col * mat.baseGain * tint * tex;
      c.rgb += c.rgb * c.a * mat.emissionGain;
      rgb = c.rgb;
      a = 1.0;
      break;
    }
    default: break;
  }

  rgb = min(rgb, float3(kParticleHdrMax));
  if ((flags & PLMatSkipEmpty) != 0u) {
    // What the blend adds; fragments that add nothing must not claim glow depth.
    const float3 added = srcAlphaBlend ? rgb * a : rgb;
    if (max(added.r, max(added.g, added.b)) < (1.0 / 2048.0)) { discard_fragment(); }
  }

  ParticleOut o;
  o.color = float4(rgb, a);
  if (FC_GLOW_OUT) { o.glow = in.viewDepth; }
  return o;
}
