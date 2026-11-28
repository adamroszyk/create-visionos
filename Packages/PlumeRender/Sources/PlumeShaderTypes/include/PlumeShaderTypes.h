// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Structs, binding indices and function-constant indices shared by Swift and MSL.
// Byte offsets are normative (docs/specs/renderer-spec.md section 2.3). Everything here is
// asserted on the C side below and again in Swift (PlumeRenderTests/LayoutTests).
//
// Deviations from the spec text:
//  - Vertex families follow StrokeKit's VertexPacker (stroke 56, strokeOffset 68, lifetimeQuad 72,
//    particle 60, hull 40), not the spec's merged 72-byte "strokeUV1" family.
//  - PLViewUniforms carries one extra float4 so its size is 256: array indexing in MSL
//    (`views[amplification_id]`) then matches the 256-byte constant-buffer offset rule used for
//    per-eye binds in the dedicated layout.

#pragma once

#ifdef __METAL_VERSION__
  #include <metal_stdlib>
  typedef metal::packed_float2 pl_packed_float2;
  typedef metal::packed_float3 pl_packed_float3;
  typedef metal::packed_float4 pl_packed_float4;
  typedef metal::uchar4 pl_uchar4;
  typedef metal::float4 pl_float4;
  typedef metal::float4x4 pl_float4x4;
  typedef uint pl_uint;
  #define PL_STATIC_ASSERT(c) static_assert(c, #c)
#else
  #include <simd/simd.h>
  #include <stddef.h>
  #include <stdint.h>
  typedef struct { float x, y; } pl_packed_float2;
  typedef struct { float x, y, z; } pl_packed_float3;
  typedef struct { float x, y, z, w; } pl_packed_float4;
  typedef struct { uint8_t r, g, b, a; } pl_uchar4;
  typedef simd_float4 pl_float4;
  typedef simd_float4x4 pl_float4x4;
  typedef uint32_t pl_uint;
  #define PL_STATIC_ASSERT(c) _Static_assert(c, #c)
#endif

// ---------------------------------------------------------------------------------------------
// Bindings
// ---------------------------------------------------------------------------------------------
enum PLBinding {
  PLBindVertices = 0,   // vertex family struct array
  PLBindFrame    = 1,   // PLFrameUniforms
  PLBindView     = 2,   // PLViewUniforms[2] (256-byte stride)
  PLBindCanvas   = 3,   // PLCanvasUniforms
  PLBindMaterial = 4,   // PLMaterialUniforms
  PLBindDraw     = 5,   // per-draw bytes (PLDrawParams)
};

enum PLTexture {
  PLTexHDR       = 0,   // composite: hdr scene color (texture2d_array)
  PLTexGlow      = 1,   // composite: glow distance (texture2d_array)
  // Brush pass (fragment). Distinct from the composite indices only for readability: the two
  // passes bind their own textures. Brush textures are gamma data (never an _srgb format).
  PLTexMain      = 2,   // _MainTex   rgba8, straight alpha, v flipped in the vertex stage
  PLTexBump      = 3,   // _BumpMap   rgba8 (1x1 flat normal 0.5, 0.5, 1 when the brush has none)
  PLTexMask      = 4,   // _AlphaMask / secondary map (Comet gradient)
  // Composite (fragment): the four bloom octaves (rgba16Float arrays, one slice per view).
  PLTexBloom0    = 5,
  PLTexBloom1    = 6,
  PLTexBloom2    = 7,
  PLTexBloom3    = 8,
  // Brush pass (fragment): the global audio analysis textures (VisualizerManager's _WaveFormTex and
  // _FFTTex), 512 x 1 and 256 x 1 rgba32Float holding 0...1 (like Unity's ARGB32), bound for every brush draw.
  PLTexWaveform  = 9,   // r waveform, g smoothed, b low pass, a high pass, all 0..1 around 0.5
  PLTexFFT       = 10,  // r fft, g fft with power curve, b peak fft with power curve, a normalised band level
  // The shader's extra textures (ShaderCatalog.Entry.extraTextures, in order): SecondaryTex, SpecTex, DisplaceTex, ...
  PLTexExtra0    = 11,
  PLTexExtra1    = 12,
  PLTexExtra2    = 13,
  // Composite (fragment): min-reduced glow distance, one mip per halving (GlowHaloPass), for halo depth (RPL-08).
  PLTexGlowMin   = 14,
};

enum PLSampler {
  PLSamplerMain  = 0,   // brush pass (fragment)
  PLSamplerBump  = 1,
  PLSamplerMask  = 2,
  PLSamplerAudio = 3,   // linear, repeat (waveform and FFT textures, like Unity's default wrap mode)
  PLSamplerExtra0 = 4,
  PLSamplerExtra1 = 5,
  PLSamplerExtra2 = 6,
};

// PLMaterialUniforms.flags. Resolved per brush by BrushMaterialTable (ShaderCatalog), never from
// the blend mode: a cut-out can be lit or unlit, an additive brush can sample a texture or not.
enum PLMaterialFlags {
  PLMatLit        = 1,    // placeholder half-Lambert (real lighting arrives with the lighting port)
  PLMatOpaqueAlpha = 2,   // output alpha = 1 (opaque and cut-out materials ignore vertex alpha)
  PLMatPremultRGB = 4,    // rgb *= alpha in the fragment (One One additive, premultiplied blend)
  PLMatTextured   = 8,    // multiply the vertex colour by _MainTex (rgba)
  PLMatCutout     = 16,   // discard when tex.a * vertex.a < cutoff (alpha test; depth is written)
  PLMatTint       = 32,   // multiply by `color` (_Color)
  PLMatSkipEmpty  = 64,   // additive: discard fragments that add (almost) nothing (keeps glow depth clean)
  PLMatBloom      = 128,  // c = bloomColor(vertex colour, emissionGain) before the texture (Brush.cginc:26-37)
  // Bits 8..11 select the particle fragment/vertex recipe (PLParticleKind). 0 = not a particle brush.
  PLMatParticleKindShift = 8,
  PLMatParticleKindMask  = 0xF00,
  // Bits 12..15: reserved for per-shader flags (the shader's own fragment decides their meaning).
  PLMatShaderFlag0 = 0x1000,
  PLMatShaderFlag1 = 0x2000,
  PLMatShaderFlag2 = 0x4000,
  PLMatShaderFlag3 = 0x8000,
};

// Genius-particle brushes (Particles.metal). Stored in PLMaterialUniforms.flags bits 8..11.
enum PLParticleKind {
  PLParticleNone    = 0,   // generic sprite: vertex colour * _MainTex, billboarded
  PLParticleBubbles = 1,   // Bubbles.shader
  PLParticleEmbers  = 2,   // Embers.shader
  PLParticleSmoke   = 3,   // Smoke.shader
  PLParticleSnow    = 4,   // Snow.shader
  PLParticleStars   = 5,   // Stars.shader
  PLParticleDots    = 6,   // Dots.shader (Brush/Visualizer/Dots)
};

// Function constants (set by the pipeline factory).
enum PLFunctionConstant {
  PLFCFamily       = 0,  // ushort: PLVertexFamily
  PLFCGlowOut      = 10, // bool: additive pipelines write glow view depth (colour attachment 1)
  PLFCManualOETF   = 13, // bool: composite encodes the sRGB transfer itself (non-sRGB drawable)
  PLFCAmplified    = 14, // bool: pipeline runs with vertex amplification (layered / shared layout)
  PLFCVertexMaterial = 15, // bool: the material block is bound to the vertex stage too (particle animation)
  PLFCPaletteOETF  = 21, // bool: the palette pass encodes the sRGB transfer itself (Palette.metal; same rule as PLFCManualOETF)
};

enum PLVertexFamily {
  PLFamilyStroke       = 0,
  PLFamilyStrokeOffset = 1,
  PLFamilyLifetimeQuad = 2,
  PLFamilyParticle     = 3,
  PLFamilyHull         = 4,
};

// ---------------------------------------------------------------------------------------------
// Vertex families (vertex pulling, all 4-byte aligned). Mirrors StrokeKit.VertexPacker.
// ---------------------------------------------------------------------------------------------
typedef struct {            // family A: QuadStrip, Flat (no offset), Tube, Spray       stride 56
  pl_packed_float3 position;   //  0 canvas space, decimeters
  pl_packed_float3 normal;     // 12
  pl_packed_float4 tangent;    // 24 w = handedness
  pl_packed_float3 uv0;        // 40 z = width / radius / 0
  pl_uchar4 color;             // 52 gamma-space RGBA8
} PLStrokeVertex;

typedef struct {            // family B: Flat with uv1 offset                             stride 68
  PLStrokeVertex base;         //  0
  pl_packed_float3 offset;     // 56
} PLStrokeOffsetVertex;

typedef struct {            // family C: MidpointPlusLifetimeSpray                        stride 72
  PLStrokeVertex base;         //  0
  pl_packed_float4 uv1;        // 56 xyz = corner - center, w = birth time
} PLLifetimeQuadVertex;

typedef struct {            // family D: GeniusParticles                                  stride 60
  pl_packed_float3 position;   //  0 CPU corner
  pl_packed_float3 center;     // 12
  pl_packed_float3 origin;     // 24
  pl_packed_float4 uv0;        // 36 u, v, roll, birth time
  pl_uchar4 color;             // 52
  pl_uint corner;              // 56 0..3
} PLParticleVertex;

typedef struct {            // family E: Hull, ConcaveHull                                stride 40
  pl_packed_float3 position;   //  0
  pl_packed_float3 normal;     // 12
  pl_packed_float3 uv0;        // 24
  pl_uchar4 color;             // 36
} PLHullVertex;

// ---------------------------------------------------------------------------------------------
// Uniform blocks (natural 16-byte alignment). Every block bound by offset uses a 256-byte stride.
// ---------------------------------------------------------------------------------------------
typedef struct {            // buffer(1), per frame                                       size 384
  pl_float4 time;            //   0 (t/20, t, 2t, 3t), t = seconds since sketch load (Unity _Time)
  pl_float4 beatOutput;      //  16
  pl_float4 beatOutputAccum; //  32
  pl_float4 audioVolume;     //  48
  pl_float4 peakBandLevels;  //  64
  pl_float4x4 xf_CS;         //  80 tbRoomFromScene
  pl_float4x4 xf_I_CS;       // 144 sceneFromTbRoom
  pl_float4 fogColor;        // 208
  pl_float4 fogParams;       // 224
  pl_float4 light0Dir;       // 240 TB room, unit vector surface -> light
  pl_float4 light0Color;     // 256
  pl_float4 light1Dir;       // 272
  pl_float4 light1Color;     // 288
  pl_float4 ambientColor;    // 304
  pl_float4 reflection;      // 320
  pl_float4 gazeOrigin;      // 336
  pl_float4 lod;             // 352
  pl_float4 audioFlags;      // 368 x = 1 when the global AUDIO_REACTIVE keyword is on, y = beat phase 0..1 (synthetic source), zw reserved
} PLFrameUniforms;

typedef struct {            // buffer(2), array[2] indexed by [[amplification_id]]        size 256
  pl_float4x4 clipFromTbRoom;      //   0
  pl_float4x4 clipFromWorld;       //  64
  pl_float4 eyePosTbRoom;          // 128
  pl_float4 centerEyePosTbRoom;    // 144
  pl_float4 centerEyeUpTbRoom;     // 160
  pl_float4 eyeForwardTbRoom;      // 176
  pl_float4 selectionColor;        // 192
  pl_float4 depthParams;           // 208 x near m, y far m, z P[2][2], w P[3][2]
  pl_float4 viewport;              // 224 physical texels x, y, w, h
  pl_float4 reserved;              // 240 pads the block to 256 bytes
} PLViewUniforms;

typedef struct {            // buffer(3), per canvas                                      size 208
  pl_float4x4 tbRoomFromCanvas;       //   0
  pl_float4x4 canvasFromTbRoom;       //  64
  pl_float4x4 normalTbRoomFromCanvas; // 128
  pl_float4 params;                   // 192 x canvas scale, y selectionMix, z highlightMix, w opacity
} PLCanvasUniforms;

typedef struct {            // buffer(4), per material slot, 512-byte stride              size 304
  pl_float4 color;               //   0
  pl_float4 specColor;           //  16
  pl_float4 tintColor;           //  32
  pl_float4 scrollDistance;      //  48
  pl_float4 waveformIntensity;   //  64
  float shininess;               //  80
  float cutoff;                  //  84
  float emissionGain;            //  88
  float scroll1;                 //  92
  float scroll2;                 //  96
  float emissionScroll1;         // 100
  float emissionScroll2;         // 104
  float displacementIntensity;   // 108
  float scrollRate;              // 112
  float scrollJitterIntensity;   // 116
  float scrollJitterFrequency;   // 120
  float spreadRate;              // 124
  float sparkleRate;             // 128
  float speed;                   // 132
  float waveformFreq;            // 136
  float baseGain;                // 140
  float outlineMax;              // 144
  float mipScale;                // 148
  pl_uint beatChannel;           // 152
  pl_uint flags;                 // 156
  pl_float4 mainTexelSize;       // 160
  pl_float4 fparams[4];          // 176 per-shader float parameters 0..15 (index i at fparams[i / 4][i % 4]), see ShaderCatalog.Entry.floatParams
  pl_float4 cparams[4];          // 240 per-shader colour/vector parameters 0..3, see ShaderCatalog.Entry.colorParams
} PLMaterialUniforms;

typedef struct {            // fragment buffer(1) in the composite pass                   size 96
  pl_float4 bloomWeights;        //   0
  float bloomIntensity;          //  16
  float glowAlphaGain;           //  20
  float glowAlphaMax;            //  24
  float glowCoreThreshold;       //  28
  pl_uint glowAlphaMode;         //  32 0 none, 1 epsilon, 2 luminance
  pl_uint glowDepthMode;         //  36 0 none, 1 cores, 2 cores+halos
  pl_uint immersionMode;         //  40 0 mixed, 1 full, 2 progressive
  float envOpacity;              //  44
  pl_float4 projZ[2];            //  48 per eye (P22, P32, near, far)
  pl_float4 outlineColor;        //  80
} PLCompositeUniforms;

typedef struct {            // buffer(5) via set*Bytes                                    size 16
  pl_uint sliceBase;             // first hdr/glow array slice read by the composite pass
  pl_uint eyeBase;               // first PLViewUniforms/projZ index (dedicated per-eye passes)
  pl_uint pad0, pad1;
} PLDrawParams;

PL_STATIC_ASSERT(sizeof(PLStrokeVertex) == 56);
PL_STATIC_ASSERT(sizeof(PLStrokeOffsetVertex) == 68);
PL_STATIC_ASSERT(sizeof(PLLifetimeQuadVertex) == 72);
PL_STATIC_ASSERT(sizeof(PLParticleVertex) == 60);
PL_STATIC_ASSERT(sizeof(PLHullVertex) == 40);
PL_STATIC_ASSERT(sizeof(PLFrameUniforms) == 384);
PL_STATIC_ASSERT(sizeof(PLViewUniforms) == 256);
PL_STATIC_ASSERT(sizeof(PLCanvasUniforms) == 208);
PL_STATIC_ASSERT(sizeof(PLMaterialUniforms) == 304);
PL_STATIC_ASSERT(sizeof(PLCompositeUniforms) == 96);
PL_STATIC_ASSERT(sizeof(PLDrawParams) == 16);

// ---------------------------------------------------------------------------------------------
// Hand palette (Palette.metal): quads in world space drawn after the composite, with depth.
// ---------------------------------------------------------------------------------------------
enum PLPaletteMode {
  PLPalTexture = 0,   // the SwiftUI-rendered panel texture (straight alpha recovered from premultiplied)
  PLPalSolid   = 1,   // rounded rectangle in `color`
  PLPalField   = 2,   // saturation (u) / value (1 - v) square at hue `extra.x`
  PLPalHue     = 3,   // hue strip, hue = v
  PLPalRing    = 4,   // annulus: radius `params.y`, thickness `extra.x`
};

typedef struct {            // palette vertex, six per quad (no index buffer)             stride 68
  pl_packed_float3 position;   //  0 world space, metres
  pl_packed_float2 uv;         // 12 0..1, v = 0 at the top of the quad
  pl_packed_float4 color;      // 20 straight sRGB RGBA; alpha already carries the palette fade
  pl_packed_float4 params;     // 36 x PLPaletteMode, y corner or ring radius (m), z half width, w half height (m)
  pl_packed_float4 extra;      // 52 mode data (field hue, ring thickness)
} PLPaletteVertex;
PL_STATIC_ASSERT(sizeof(PLPaletteVertex) == 68);

#ifndef __METAL_VERSION__
_Static_assert(offsetof(PLStrokeVertex, normal) == 12, "PLStrokeVertex.normal");
_Static_assert(offsetof(PLStrokeVertex, tangent) == 24, "PLStrokeVertex.tangent");
_Static_assert(offsetof(PLStrokeVertex, uv0) == 40, "PLStrokeVertex.uv0");
_Static_assert(offsetof(PLStrokeVertex, color) == 52, "PLStrokeVertex.color");
_Static_assert(offsetof(PLHullVertex, color) == 36, "PLHullVertex.color");
_Static_assert(offsetof(PLParticleVertex, corner) == 56, "PLParticleVertex.corner");
_Static_assert(offsetof(PLFrameUniforms, xf_CS) == 80, "PLFrameUniforms.xf_CS");
_Static_assert(offsetof(PLFrameUniforms, lod) == 352, "PLFrameUniforms.lod");
_Static_assert(offsetof(PLFrameUniforms, audioFlags) == 368, "PLFrameUniforms.audioFlags");
_Static_assert(offsetof(PLViewUniforms, depthParams) == 208, "PLViewUniforms.depthParams");
_Static_assert(offsetof(PLCanvasUniforms, params) == 192, "PLCanvasUniforms.params");
_Static_assert(offsetof(PLMaterialUniforms, shininess) == 80, "PLMaterialUniforms.shininess");
_Static_assert(offsetof(PLMaterialUniforms, mainTexelSize) == 160, "PLMaterialUniforms.mainTexelSize");
_Static_assert(offsetof(PLMaterialUniforms, fparams) == 176, "PLMaterialUniforms.fparams");
_Static_assert(offsetof(PLMaterialUniforms, cparams) == 240, "PLMaterialUniforms.cparams");
_Static_assert(offsetof(PLCompositeUniforms, projZ) == 48, "PLCompositeUniforms.projZ");
#endif
