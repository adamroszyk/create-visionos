// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Experimental brushes (Assets/Resources/X), second half: Race, Rain, RisingBubbles, Slice, Space,
// Sparks, TaperedHueShift, Wind and BubbleWand. Entry points are `vs_<name>` / `fs_<name>`; the catalog
// entries live in ShaderCatalog+Experimental2.swift. Helpers are `static inline` with the prefix `xb`.
//
// Ported from the Tilt Brush sources (Copyright 2020 The Tilt Brush Authors, Apache-2.0):
//   Assets/Resources/X/Brushes/{Race,Rain,RisingBubbles,Slice,Space,Sparks,TaperedHueShift,Wind,BubbleWand}/<Name>.shader
//   Assets/Shaders/Include/ColorSpace.cginc   hue06_to_base_rgb, cy_to_rgb, HSVToRGB, RGBtoHSV
//   Assets/Shaders/Include/Math.cginc         remap, clampedRemap
//   Assets/Shaders/Include/Particles.cginc    OrientParticle_WS, SpreadProgress (via the Particles.metal port)
//   Assets/ThirdParty/Shaders/Noise.cginc     snoise(float3), fbm, random (Ian McEwan, Ashima Arts, MIT)
//
// Upstream facts worth knowing before touching this file:
//   * None of these shaders has an `#ifdef AUDIO_REACTIVE` branch (only the `multi_compile` pragma), so
//     there is no audio code to port; `BrushDescriptor.m_AudioReactive` is only the UI icon flag.
//   * `_AlphaMask` is bound by the Rain and Wind materials but no fragment samples it.
//   * Several fragments have upstream quirks that are kept on purpose and marked "upstream".

#include "PlumeBrushCommon.h"

// ---------------------------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------------------------

// Noise.cginc `random` (range 0..1).
static inline float xbRandom(float2 st) {
  return fract(sin(dot(st, float2(12.9898, 78.233))) * 43758.5453123);
}

// HLSL smoothstep(a, b, x) = t * t * (3 - 2t) with t = saturate((x - a) / (b - a)). Upstream calls it with
// a > b for falling edges, which is defined in HLSL but not in MSL's smoothstep.
static inline float xbSmoothstep(float a, float b, float x) {
  const float d = b - a;
  const float t = saturate((x - a) / (d == 0.0 ? 1e-20 : d));
  return t * t * (3.0 - 2.0 * t);
}

// Math.cginc clampedRemap(x1, x2, y1, y2, x). Upstream bug kept: it calls `clamp(x1, x2, x)` (HLSL
// clamp(value, min, max)), i.e. clamps the lower bound x1 into [x2, x], not x into [x1, x2].
static inline float xbClampedRemap(float x1, float x2, float y1, float y2, float x) {
  const float t = min(max(x1, x2), x);
  return mix(y1, y2, (t - x1) / (x2 - x1));
}

// ColorSpace.cginc
static inline float3 xbHue06ToBaseRgb(float hue06) {
  const float r = -1.0 + abs(hue06 - 3.0);
  const float g = 2.0 - abs(hue06 - 2.0);
  const float b = 2.0 - abs(hue06 - 4.0);
  return saturate(float3(r, g, b));
}

static inline float3 xbCyToRgb(float3 baseRgb, float chroma, float luma) {
  const float3 maxLuma = float3(0.299, 0.587, 0.114);
  const float rgbLuma = dot(baseRgb, maxLuma);
  if (luma < rgbLuma) {
    chroma *= luma / rgbLuma;
  } else if (luma < 1.0) {
    chroma *= (1.0 - luma) / (1.0 - rgbLuma);
  }
  return (baseRgb - rgbLuma) * chroma + luma;
}

// "unoptimized" upstream HSVToRGB. It builds the fully saturated colour from the saturation (not the
// chroma), so it is only exact for value 1; kept as is, Space depends on how it behaves below 1.
static inline float3 xbHsvToRgb(float3 hsv) {
  float3 fully;
  const float hue = hsv.x * 6.0;
  const float chroma = hsv.y * hsv.z;
  if (hue < 1.0) {
    fully = float3(hsv.y, hue * hsv.y, 0.0);
  } else if (hue < 2.0) {
    fully = float3((2.0 - hue) * hsv.y, hsv.y, 0.0);
  } else if (hue < 3.0) {
    fully = float3(0.0, hsv.y, (hue - 2.0) * hsv.y);
  } else if (hue < 4.0) {
    fully = float3(0.0, (4.0 - hue) * hsv.y, hsv.y);
  } else if (hue < 5.0) {
    fully = float3((hue - 4.0) * hsv.y, 0.0, hsv.y);
  } else {
    fully = float3(hsv.y, 0.0, (6.0 - hue) * hsv.y);
  }
  const float m = hsv.z - chroma;
  return fully + float3(m);
}

static inline float3 xbRgbToHsv(float3 rgb) {
  const float epsilon = 1e-10;
  const float minRgb = min(min(rgb.x, rgb.y), rgb.z);
  const float maxRgb = max(max(rgb.x, rgb.y), rgb.z);
  const float chroma = maxRgb - minRgb;
  float hue;
  if (maxRgb == rgb.x) {
    hue = (rgb.y - rgb.z) / (chroma + epsilon);
    if (hue < 0.0) { hue += 6.0; }
  } else if (maxRgb == rgb.y) {
    hue = (rgb.z - rgb.x) / chroma + 2.0;
  } else {
    hue = (rgb.x - rgb.y) / chroma + 4.0;
  }
  return float3(hue / 6.0, chroma / (maxRgb + epsilon), maxRgb);
}

// Noise.cginc 3D simplex noise (the 2D variant is `tbSnoise` in PlumeBrushCommon.h).
static inline float4 xbMod289(float4 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
static inline float4 xbPermute(float4 x) { return xbMod289(((x * 34.0) + 1.0) * x); }

static inline float xbSnoise3(float3 v) {
  const float2 C = float2(1.0 / 6.0, 1.0 / 3.0);
  const float4 D = float4(0.0, 0.5, 1.0, 2.0);

  // First corner
  float3 i = floor(v + dot(v, C.yyy));
  const float3 x0 = v - i + dot(i, C.xxx);

  // Other corners
  const float3 g = step(x0.yzx, x0.xyz);
  const float3 l = 1.0 - g;
  const float3 i1 = min(g.xyz, l.zxy);
  const float3 i2 = max(g.xyz, l.zxy);
  const float3 x1 = x0 - i1 + C.xxx;
  const float3 x2 = x0 - i2 + C.yyy;
  const float3 x3 = x0 - D.yyy;

  // Permutations
  i = tbMod289(i);
  const float4 p = xbPermute(xbPermute(xbPermute(
                     i.z + float4(0.0, i1.z, i2.z, 1.0))
                   + i.y + float4(0.0, i1.y, i2.y, 1.0))
                   + i.x + float4(0.0, i1.x, i2.x, 1.0));

  // Gradients: 7x7 points over a square, mapped onto an octahedron.
  const float n_ = 0.142857142857;   // 1.0 / 7.0
  const float3 ns = n_ * D.wyz - D.xzx;
  const float4 j = p - 49.0 * floor(p * ns.z * ns.z);
  const float4 x_ = floor(j * ns.z);
  const float4 y_ = floor(j - 7.0 * x_);
  const float4 x = x_ * ns.x + ns.yyyy;
  const float4 y = y_ * ns.x + ns.yyyy;
  const float4 h = 1.0 - abs(x) - abs(y);
  const float4 b0 = float4(x.xy, y.xy);
  const float4 b1 = float4(x.zw, y.zw);
  const float4 s0 = floor(b0) * 2.0 + 1.0;
  const float4 s1 = floor(b1) * 2.0 + 1.0;
  const float4 sh = -step(h, float4(0.0));
  const float4 a0 = b0.xzyw + s0.xzyw * sh.xxyy;
  const float4 a1 = b1.xzyw + s1.xzyw * sh.zzww;
  float3 p0 = float3(a0.xy, h.x);
  float3 p1 = float3(a0.zw, h.y);
  float3 p2 = float3(a1.xy, h.z);
  float3 p3 = float3(a1.zw, h.w);

  // Normalise gradients
  const float4 norm = 1.79284291400159 - 0.85373472095314 * float4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3));
  p0 *= norm.x;
  p1 *= norm.y;
  p2 *= norm.z;
  p3 *= norm.w;

  // Mix final noise value
  float4 m = max(0.5 - float4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
  m = m * m;
  return 42.0 * dot(m * m, float4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
}

// Noise.cginc fbm: six octaves, lacunarity 2, gain 0.516.
static inline float xbFbm2(float2 st) {
  float value = 0.0;
  float amplitude = 0.5;
  for (int i = 0; i < 6; i++) {
    value += amplitude * tbSnoise(st);
    st *= 2.0;
    amplitude *= 0.516;
  }
  return value;
}

static inline float xbFbm3(float3 st) {
  float value = 0.0;
  float amplitude = 0.5;
  for (int i = 0; i < 6; i++) {
    value += amplitude * xbSnoise3(st);
    st *= 2.0;
    amplitude *= 0.516;
  }
  return value;
}

// Two of the brushes' main textures are Clamp upstream (import settings wrapU/V = 1) but the import table
// has no entry for them yet and defaults to Repeat; clamping the coordinate half a texel inside the edge
// is exactly clamp-to-edge for bilinear filtering.
static inline float2 xbClampUV(texture2d<float> tex, float2 uv) {
  const float2 half_texel = 0.5 / float2(float(tex.get_width()), float(tex.get_height()));
  return clamp(uv, half_texel, 1.0 - half_texel);
}

// ---------------------------------------------------------------------------------------------
// Race.shader: a circuit-board pattern of lines between random neighbouring tiles, drawn additively
// with the HDR emissive boost. Upstream quirk kept: the fragment reads the unscaled `texcoord` (not the
// scaled `st` the vertex stage computes in Digital.shader), so the grid is one tile big and only the start
// of a stroke shows the pattern.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_race(BrushVaryingEx in [[stage_in]],
                          constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const float strokeWidth = 0.1;
  const float antialiasFeatherPx = 4.0;
  const int rows = 5;   // BRUSHES_DIGITAL_ROWS

  const float2 st = in.uv0.xy;
  const float2 stPerPx = fwidth(st);   // for antialiasing (computed outside the divergent loops)

  // rc means row,col; rc.x is really the column.
  const float2 rc = floor(st);

  float lum = 0.0;
  // For each neighbouring tile...
  for (int ii = -1; ii <= 1; ii++) {
    if (rc.x + float(ii) < 0.0) { continue; }
    for (int jj = -1; jj <= 1; jj++) {
      if (abs(ii) == abs(jj)) { continue; }
      if (rc.y + float(jj) < 0.0) { continue; }
      if (rc.y + float(jj) >= float(rows)) { continue; }

      // Me and my neighbour decide whether to connect our tiles.
      if (ii == 0) {
        // horizontal connections are more likely to connect
        if (xbRandom(rc) + xbRandom(rc + float2(float(ii), float(jj))) < 1.5) { continue; }
      } else {
        // vertical connections are less likely to connect
        if (xbRandom(rc) + xbRandom(rc + float2(float(ii), float(jj))) < 0.5) { continue; }
      }

      // A rectangle of width strokeWidth through the centre of this tile towards the other tile.
      const float2 ij = float2(float(ii), float(jj));
      const float2 ijPerp = float2(-float(jj), float(ii));
      const float2 bound1 = strokeWidth * -ijPerp + strokeWidth * -ij;
      const float2 bound2 = ij + strokeWidth * ijPerp;
      const float2 minBound = min(bound1, bound2);
      const float2 maxBound = max(bound1, bound2);

      const float2 aaFeather = stPerPx * antialiasFeatherPx;
      const float currentLum =
          xbSmoothstep(minBound.x - aaFeather.x, minBound.x, st.x) *
          xbSmoothstep(maxBound.x + aaFeather.x, maxBound.x, st.x) *
          xbSmoothstep(minBound.y - aaFeather.y, minBound.y, st.y) *
          xbSmoothstep(maxBound.y + aaFeather.y, maxBound.y, st.y);
      lum = max(lum, currentLum);
    }
  }
  const float3 rgb = min(lum * bloomColor(in.color, lum * mat.emissionGain).rgb, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Rain.shader (tube geometry, radius in uv0.z): the tube is inflated outward into separate strips
// ("negative space without as much overdraw"), each strip scrolls the rain texture at its own random
// speed along the stroke.
// ---------------------------------------------------------------------------------------------
vertex BrushVaryingEx vs_rain(uint vid [[vertex_id]],
                              uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                              device const uchar* verts [[buffer(PLBindVertices)]],
                              constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                              constant PLViewUniforms* views [[buffer(PLBindView)]],
                              constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                              constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                              constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  // Upstream assigns `_Bulge = 2.25` in the vertex function, overriding the material.
  v.position += v.normal * 2.25 * v.uv0.z;
  return brushMakeVarying(v, brushToTb(canvas, v.position), v.color, canvas, views, brushEye(dp, amp));
}

static inline float xbRainRand(float2 uv) {
  const float2 noise = fract(sin(dot(uv, float2(12.9898, 78.233) * 2.0)) * 4550.0);
  return abs(noise.x) * 0.7;
}

fragment BrushOut fs_rain(BrushVaryingEx in [[stage_in]],
                          constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                          constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                          texture2d<float> mainTex [[texture(PLTexMain)]],
                          sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float numSides = matF(mat, 0);
  const float uScale = matF(mat, 1);   // _Speed
  const float time = frame.time.y;
  const float t = fmod(time * 4.0 * uScale, uScale);

  // Rescale U to 0 : uScale and move its origin along the stroke by t.
  const float2 uvs = in.uv0.xy;
  float u = uvs.x * uScale - t;

  // Face id: the v range of a tube side (upstream notes this only works because of float precision).
  const float rowId = float(int(uvs.y * numSides));
  const float rand = xbRainRand(float2(rowId));

  // Randomise by row so the strips do not animate together, then wrap into 0 : uScale.
  u += rand * time * 2.75 * uScale;
  u = fmod(u, uScale);

  const float v = uvs.y * numSides;
  float4 tex = mainTex.sample(mainSampler, float2(u, 1.0 - v));   // Unity v runs up
  tex = u < 0.0 ? float4(0.0) : tex;
  tex = u > 1.0 ? float4(0.0) : tex;

  // Fade at the far end of the stroke.
  const float fade = pow(abs(in.uv0.x * 0.25), 9.0);
  const float4 color = in.color * tex;
  const float4 finalColor = mix(color, float4(0.0), saturate(fade));

  const float3 rgb = min(finalColor.rgb * finalColor.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// RisingBubbles.shader (genius particles): bubbles that spread from the stroke and drift up with jitter,
// dimming over a looping lifetime. Same camera-facing quad as vs_particle (Particles.metal), with this
// brush's displacement and colour baked in.
// ---------------------------------------------------------------------------------------------
struct XbParticleVarying {
  float4 position [[position]];
  float4 color [[flat]];       // vertex colour (rgb dimmed over the lifetime), constant per particle
  float2 uv;                   // texcoord0.xy with v flipped
  float  viewDepth;            // clip.w, written to the glow target
};

// ComputeDisplacement(pos, seed, t01): `pos` is the spread centre in canvas space (decimetres).
static inline float3 xbRisingBubblesDisplacement(float3 pos, float seed, float t01, constant PLFrameUniforms& frame,
                                                 constant PLMaterialUniforms& m) {
  const float t2 = frame.time.y / 3.0;
  float3 dispVec = m.scrollDistance.xyz * t01;
  dispVec.x += sin(t01 * m.scrollJitterFrequency + seed * 10.0 + t2 + pos.z) * m.scrollJitterIntensity;
  dispVec.y += (fmod(seed * 100.0, 1.0) - 0.5) * m.scrollDistance.y * t01;
  dispVec.z += cos(t01 * m.scrollJitterFrequency + seed * 7.0 + t2 + pos.x) * m.scrollJitterIntensity;
  return dispVec;
}

vertex XbParticleVarying vs_risingbubbles(uint vid [[vertex_id]],
                                          uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                          device const PLParticleVertex* verts [[buffer(PLBindVertices)]],
                                          constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                          constant PLViewUniforms* views [[buffer(PLBindView)]],
                                          constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                          constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                          constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const PLParticleVertex v = verts[vid];
  const float4 uv0 = float4(v.uv0);             // u, v, roll, birth time (negative = preview)
  float4 col = float4(v.color) * (1.0 / 255.0);
  const float time = frame.time.y;

  // Used as a random-ish seed for various calculations.
  const float seed = col.a;
  const float t01 = fmod(time * mat.scrollRate + seed * 10.0, 1.0);

  // GetParticleHalfSize: a negative birth time marks a preview particle that shrinks away.
  const float birth = abs(uv0.w);
  float sizeAdjust = 1.0;
  if (uv0.w < 0.0) {
    const float life01 = clamp((time - birth) / 0.2, 0.0, 1.0);   // _GeniusParticlePreviewLifetime
    sizeAdjust = 1.0 - life01 * life01;
  }
  const float3 corner = float3(v.position);
  const float3 centerFinal = float3(v.center);
  const float halfSizeCanvas = length(corner - centerFinal) * 0.70710678 * sizeAdjust;
  const float halfSize = halfSizeCanvas * length(canvas.tbRoomFromCanvas[0].xyz);

  // SpreadProgress / SpreadParticle
  const float age = max(0.0, abs(time) - birth);
  const float progress = 1.0 - exp(-mat.spreadRate * age);
  const float3 centerCanvas = mix(float3(v.origin), centerFinal, progress);
  const float3 disp = progress * xbRisingBubblesDisplacement(centerCanvas, seed, t01, frame, mat);

  // Displacement is in scene space (upstream: "xf_CS is actually scene, not canvas").
  const float3 centerTb = brushToTb(canvas, centerCanvas) + (frame.xf_CS * float4(disp, 0.0)).xyz;

  // Dim over lifetime
  col.rgb *= pow(1.0 - t01, 1.0) * 5.0;

  const uint eye = brushEye(dp, amp);
  constant PLViewUniforms& view = views[eye];
  const float4 ce = view.centerEyePosTbRoom;
  const float3 camPos = ce.w != 0.0 ? ce.xyz : view.eyePosTbRoom.xyz;
  // OrientParticle_WS with the centre eye's up (or the clip matrix's when the host leaves it zero).
  float3 upIsh = view.centerEyeUpTbRoom.xyz;
  if (dot(upIsh, upIsh) <= 0.25) {
    const float4x4 m = view.clipFromTbRoom;
    const float3 rowY = float3(m[0][1], m[1][1], m[2][1]);
    const float3 fwdClip = normalize(float3(m[0][3], m[1][3], m[2][3]));
    upIsh = rowY - dot(rowY, fwdClip) * fwdClip;
  }
  const float3 fwd = centerTb - camPos;
  float3 rt = cross(upIsh, fwd);
  rt = dot(rt, rt) > 1e-18 ? normalize(rt) : float3(1.0, 0.0, 0.0);
  const float3 up = normalize(cross(fwd, rt));
  const uint c = v.corner & 3u;
  const float2 pos = halfSize * float2(float(c == 1u || c == 3u) * 2.0 - 1.0, float(c == 2u || c == 3u) * 2.0 - 1.0);
  const float cr = cos(uv0.z);
  const float sr = sin(uv0.z);
  const float2 rotated = float2(cr * pos.x - sr * pos.y, sr * pos.x + cr * pos.y);
  const float3 posTb = rotated.x * rt + rotated.y * up + centerTb;

  XbParticleVarying o;
  o.position = view.clipFromTbRoom * float4(posTb, 1.0);
  o.color = brushSelectionTint(col, canvas);
  o.uv = float2(uv0.x, 1.0 - uv0.y);
  o.viewDepth = o.position.w;
  return o;
}

fragment BrushOut fs_risingbubbles(XbParticleVarying in [[stage_in]],
                                   texture2d<float> mainTex [[texture(PLTexMain)]],
                                   sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float4 tex = mainTex.sample(mainSampler, xbClampUV(mainTex, in.uv));
  // The texture's RGB is tinted by the brush colour; its alpha is the untinted "highlight" of the bubble.
  const float3 rgb = min(in.color.rgb * tex.rgb + tex.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Slice.shader (SliceBrush geometry: uv0 = chroma, luma, hue): an alpha-blended colour slice, no vertex
// colour and no texture. `SrcAlpha OneMinusSrcAlpha`, constant alpha 0.3.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_slice(BrushVaryingEx in [[stage_in]])
{
  const float hue = fmod(in.uv0.z * 5.0, 6.0);
  const float3 baseRgb = xbHue06ToBaseRgb(hue);
  float4 tex;
  tex.rgb = xbCyToRgb(baseRgb, in.uv0.x, in.uv0.y);
  tex.a = 0.3;
  // "With MSAA enabled, RGB values in tex are > 1.0, but was not intended."
  return brushOut(saturate(tex), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Space.shader: a soft fbm nebula of the brush hue and two analogous hues across the stroke width,
// drifting with _Time.x, emissive (bloomColor) and additive.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_space(BrushVaryingEx in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  const float analogSpread = 0.1;   // how far the analogous hues are from the primary
  const float gain = 10.0;
  const float gain2 = 0.0;
  const float2 tc = in.uv0.xy;
  const float timeX = frame.time.x;

  // The primary hue is chosen by the user.
  const float3 iHsv = xbRgbToHsv(in.color.rgb);
  const float primaryHue = iHsv.x;
  const float analog1Hue = fract(primaryHue - analogSpread);
  const float analog2Hue = fract(primaryHue + analogSpread);

  const float r = abs(tc.y * 2.0 - 1.0);   // distance from the centre of the stroke

  // The contributions of each hue.
  float primaryA = 0.2 * xbFbm2(tc + timeX) * gain + gain2;
  float analog1A = 0.2 * xbFbm3(float3(tc.x + 12.52, tc.y + 12.52, timeX * 5.2)) * gain + gain2;
  float analog2A = 0.2 * xbFbm3(float3(tc.x + 6.253, tc.y + 6.253, timeX * 0.8)) * gain + gain2;

  // The main hue is present in the centre and falls off with randomised radius.
  primaryA = xbClampedRemap(0.0, 0.5, primaryA, 0.0, r + xbFbm2(float2(timeX + 50.0, tc.x)) * 2.0);

  // The analogous hues start a little out from the centre and increase with intensity going out.
  analog1A = xbClampedRemap(0.2, 1.0, 0.0, analog1A * 1.2, r);
  analog2A = xbClampedRemap(0.2, 1.0, 0.0, analog2A * 1.2, r);

  float4 color;
  color.a = primaryA + analog1A + analog2A;
  float finalHue = primaryA * primaryHue + analog1A * analog1Hue + analog2A * analog2Hue;
  finalHue /= color.a;

  // Sculpt the overall shape of the stroke.
  float lum = 1.0 - r;
  float rfbm = xbFbm2(float2(tc.x, timeX));
  rfbm += 1.2;
  rfbm *= 0.8;
  lum *= step(r, rfbm);   // shorten the radius with fbm

  // Blur the edge a little bit.
  lum *= xbSmoothstep(rfbm, rfbm - 0.2, r);

  color.rgb = xbHsvToRgb(float3(finalHue, iHsv.y, iHsv.z * lum));
  color = saturate(color);   // "i'm not sure why it's so bright without this"
  color = bloomColor(color, mat.emissionGain);
  const float3 rgb = min(color.rgb, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Sparks.shader (tube geometry, radius in uv0.z): the tube is displaced along its normals by u^exponent
// (a flare towards the end of the stroke); the fragment scrolls streaks along each side at a random
// offset and fades them with a falloff down the stroke.
// ---------------------------------------------------------------------------------------------
// floatParams: 0 DisplacementAmount, 1 DisplacementExponent, 2 StretchDistortionExponent, 3 NumSides, 4 Speed.
vertex BrushVaryingEx vs_sparks(uint vid [[vertex_id]],
                                uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                device const uchar* verts [[buffer(PLBindVertices)]],
                                constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                constant PLViewUniforms* views [[buffer(PLBindView)]],
                                constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const float displacement = pow(v.uv0.x, matF(mat, 1));
  v.position += v.normal * displacement * matF(mat, 0);
  return brushMakeVarying(v, brushToTb(canvas, v.position), v.color, canvas, views, brushEye(dp, amp));
}

static inline float xbSparksRand(float2 uv) {
  const float2 noise = fract(sin(dot(uv, float2(12.9898, 78.233) * 2.0)) * 50.0);
  return abs(noise.x + noise.y) * 0.75;
}

fragment BrushOut fs_sparks(BrushVaryingEx in [[stage_in]],
                            constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                            constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                            texture2d<float> mainTex [[texture(PLTexMain)]],
                            sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float numSides = matF(mat, 3);
  const float uScale = matF(mat, 4);   // _Speed

  // Distort U: slows the effect down towards the end of the stroke.
  float2 uvs = in.uv0.xy;
  uvs.x = pow(uvs.x, matF(mat, 2));

  // _Time.w = 3t; wrap into 0 : uScale and move the origin of U along the stroke by t.
  const float t = fmod(frame.time.w * uScale, uScale);
  float u = uvs.x * uScale - t;

  const float rowId = float(int(uvs.y * numSides));
  const float rand = xbSparksRand(float2(rowId));

  // Randomise by row ID so the strips do not animate together, then wrap into 0 : uScale.
  u += rand * uScale;
  u = fmod(u, uScale);

  const float v = uvs.y * numSides;
  float4 tex = mainTex.sample(mainSampler, float2(u, 1.0 - v));   // Unity v runs up
  // The texture repeats: zero it outside its bounds by hand.
  tex = u < 0.0 ? float4(0.0) : tex;
  tex = u > 1.0 ? float4(0.0) : tex;

  // Bloom from a falloff down the stroke.
  const float bloom = exp(mat.emissionGain * 5.0) * (1.0 - uvs.x);

  const float4 color = in.color * tex * bloom;
  const float3 rgb = min(color.rgb * color.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// TaperedHueShift.shader: an opaque cut-out stroke whose colour shifts to a hue derived from the vertex
// colour towards both ends (u = 0 and 1), where the stretched-UV stroke tapers.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_taperedhueshift(BrushVaryingEx in [[stage_in]],
                                     constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                     constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                     texture2d<float> mainTex [[texture(PLTexMain)]],
                                     sampler mainSampler [[sampler(PLSamplerMain)]])
{
  // UNITY_APPLY_FOG(i.fogCoord, i.color) modifies the colour before it is used.
  float4 color = in.color;
  color.rgb = tbApplyFog(color.rgb, frame.fogColor.rgb, in.viewDepth, frame);
  float4 c = mainTex.sample(mainSampler, xbClampUV(mainTex, in.uv)) * color;

  // "Hijack colorspace to make a hue shift". Upstream: `float shift = 5; shift += i.color;` and the
  // float4 argument of hue06_to_base_rgb(float) both truncate to the red channel.
  const float shift = 5.0 + color.x;
  const float3 hueShift = xbHue06ToBaseRgb(color.x * shift);

  if (c.a < mat.cutoff) { discard_fragment(); }
  c.a = 1.0;

  // Upstream declares `float huevignette`, so only u (x) of the float2 expression counts.
  const float hueVignette = pow(abs(in.uv0.x - 0.5) * 2.0, 2.0);
  return brushOut(mix(c, float4(hueShift, 1.0), saturate(hueVignette)), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// Wind.shader: the texture scrolls along the stroke at _Speed / 2 per second, additive.
// ---------------------------------------------------------------------------------------------
fragment BrushOut fs_wind(BrushVaryingEx in [[stage_in]],
                          constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                          constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                          texture2d<float> mainTex [[texture(PLTexMain)]],
                          sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float time = frame.time.y * matF(mat, 0);   // _Speed
  float2 scrollUV = in.uv;
  scrollUV.x += time * 0.5;
  const float4 tex = mainTex.sample(mainSampler, scrollUV);
  // Upstream: `tex * i.color.rgb * i.color.a` (float4 * float3 truncates to rgb: the texture alpha is unused).
  const float3 rgb = min(tex.rgb * in.color.rgb * in.color.a, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}

// ---------------------------------------------------------------------------------------------
// BubbleWand.shader (surface shader, StandardSpecular, `Blend One One`, tube geometry with radius in
// uv0.z): the tube bulges along its length, curl noise wobbles the surface over time, and the fragment is
// a soap-film rim: a diffraction ramp lookup, plus the specular of the two scene lights (Albedo is 0, so
// there is no diffuse term).
// ---------------------------------------------------------------------------------------------
// floatParams: 0 ScrollRate, 1 ScrollJitterIntensity, 2 ScrollJitterFrequency.

// displace(pos, timeOffset): canvas-space position -> displacement vector. As upstream, the jittered
// position is only used to evaluate the curl noise; the returned displacement is the noise alone.
static inline float3 xbBubbleDisplace(float3 pos, float timeOffset, constant PLFrameUniforms& frame,
                                      constant PLMaterialUniforms& mat) {
  const float rate = matF(mat, 0);
  const float intensity = matF(mat, 1);
  const float frequency = matF(mat, 2);
  const float t = frame.time.y * rate + timeOffset;
  pos.x += sin(t + frame.time.y + pos.z * frequency) * intensity;
  pos.z += cos(t + frame.time.y + pos.x * frequency) * intensity;
  pos.y += cos(t * 1.2 + frame.time.y + pos.x * frequency) * intensity;

  const float time = frame.time.x;
  const float d = 30.0;
  const float freq = 0.1;
  const float3 q = pos * freq + time;
  return intensity * tbCurl(q, d);   // kDecimetersToWorldUnits = 1
}

vertex BrushVaryingEx vs_bubblewand(uint vid [[vertex_id]],
                                    uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                                    device const uchar* verts [[buffer(PLBindVertices)]],
                                    constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                    constant PLViewUniforms* views [[buffer(PLBindView)]],
                                    constant PLCanvasUniforms& canvas [[buffer(PLBindCanvas)]],
                                    constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]],
                                    constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  BrushVertex v = brushPullVertex(verts, vid, FC_FAMILY);
  const float radius = v.uv0.z;

  // Bulge displacement
  const float wave = sin(v.uv0.x * 3.14159);
  const float3 waveDisplacement = radius * v.normal * wave;
  v.position += waveDisplacement;

  // Noise displacement ("TO DO: Need to make this scale invariant" upstream)
  const float3 displacement = xbBubbleDisplace(v.position, 0.0, frame, mat);
  v.position += displacement;

  // Perturb normal
  v.normal = normalize(v.normal + displacement * 2.5 + waveDisplacement * 2.5);
  return brushMakeVarying(v, brushToTb(canvas, v.position), v.color, canvas, views, brushEye(dp, amp));
}

// Unity Standard BRDF1 specular term for one directional light (UnityStandardBRDF.cginc, gamma colour
// space: UNITY_COLORSPACE_GAMMA takes the square root of the Torrance-Sparrow term).
static inline float3 xbStandardSpecular(float3 n, float3 viewDir, float3 lightDir, float3 lightColor,
                                        float3 specColor, float smoothness) {
  const float perceptualRoughness = 1.0 - smoothness;
  const float roughness = max(perceptualRoughness * perceptualRoughness, 0.002);
  const float3 halfDir = normalize(lightDir + viewDir + float3(1e-5));
  const float nv = abs(dot(n, viewDir));
  const float nl = saturate(dot(n, lightDir));
  const float nh = saturate(dot(n, halfDir));
  const float lh = saturate(dot(lightDir, halfDir));
  // SmithJointGGXVisibilityTerm and GGXTerm
  const float a = roughness;
  const float lambdaV = nl * (nv * (1.0 - a) + a);
  const float lambdaL = nv * (nl * (1.0 - a) + a);
  const float V = 0.5 / (lambdaV + lambdaL + 1e-5);
  const float a2 = roughness * roughness;
  const float dd = (nh * a2 - nh) * nh + 1.0;
  const float D = 0.31830988618 * a2 / (dd * dd + 1e-7);
  float specularTerm = V * D * 3.14159265359;
  specularTerm = sqrt(max(1e-4, specularTerm));
  specularTerm = max(0.0, specularTerm * nl);
  // FresnelTerm(specColor, lh) = specColor + (1 - specColor) * (1 - lh)^5
  const float x = 1.0 - lh;
  const float x5 = x * x * x * x * x;
  const float3 fresnel = specColor + (1.0 - specColor) * x5;
  return specularTerm * lightColor * fresnel;
}

fragment BrushOut fs_bubblewand(BrushVaryingEx in [[stage_in]],
                                constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                                constant PLViewUniforms* views [[buffer(PLBindView)]],
                                texture2d<float> mainTex [[texture(PLTexMain)]],
                                sampler mainSampler [[sampler(PLSamplerMain)]])
{
  const float3 n = normalize(in.normalTb);
  const float3 viewDir = normalize(views[in.eye].eyePosTbRoom.xyz - in.posTb);

  // surf(): hard-coded shiny specular, no albedo.
  const float smoothness = 0.9;
  const float3 specColor = 0.6 * in.color.rgb;

  // Rim, and the thin-slit diffraction ramp lookup (o.Normal is the tangent-space (0, 0, 1): y = 0).
  float rim = 1.0 - abs(dot(viewDir, n));
  rim *= 1.0 - pow(rim, 5.0);
  const float3 diffraction = mainTex.sample(mainSampler, float2(rim + frame.time.x, 1.0 - rim)).xyz;
  const float3 emission = rim * (0.25 * diffraction * rim + 0.75 * diffraction * in.color.rgb);

  // Forward lighting with Albedo 0: the specular of the two directional lights.
  float3 rgb = emission;
  rgb += xbStandardSpecular(n, viewDir, normalize(frame.light0Dir.xyz), frame.light0Color.rgb, specColor, smoothness);
  rgb += xbStandardSpecular(n, viewDir, normalize(frame.light1Dir.xyz), frame.light1Color.rgb, specColor, smoothness);
  // Environment reflection: no probe is bound, so a flat environment of the ambient colour scaled by the
  // scene's reflection intensity, with Standard's FresnelLerp(specColor, grazingTerm, nv).
  const float oneMinusReflectivity = 1.0 - max(specColor.r, max(specColor.g, specColor.b));
  const float grazing = saturate(smoothness + (1.0 - oneMinusReflectivity));
  const float fl = pow(1.0 - abs(dot(n, viewDir)), 5.0);
  const float roughness = (1.0 - smoothness) * (1.0 - smoothness);
  const float surfaceReduction = 1.0 - 0.28 * roughness * (1.0 - smoothness);
  rgb += surfaceReduction * frame.ambientColor.rgb * frame.reflection.x * mix(specColor, float3(grazing), fl);

  rgb = min(rgb, float3(kHdrMax));
  if (brushAddsNothing(rgb)) { discard_fragment(); }
  return brushOut(float4(rgb, 1.0), in.viewDepth);
}
