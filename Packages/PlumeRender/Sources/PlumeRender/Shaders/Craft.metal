// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// "Plume/Craft": Plume's procedural stroke brushes (StrokeKit/Craft). Smooth Lambert from the scene lights with a
// sky fill, plus a per-vertex finish in texcoord0: x = gloss (0 matte, ~0.6 satin, 1 metal: specular tinted by the
// albedo and a sky reflection), y = glow (the vertex colour emits above 1, so the bloom picks it up), z = skin: a second
// material in the whole part (1 translucent, 2 velvet, 3 iridescent, 4 wet; CraftSkin) with its amount in the
// fraction. A primitive keeps one skin (only the amount varies across it), so the code never interpolates between
// kinds. Not a Tilt Brush shader. Entry point `fs_craft`; the vertex stage is `vs_diffuse` (Diffuse.metal).

#include "PlumeBrushCommon.h"

static inline float3 craftUnit(float3 v) { return v * rsqrt(max(dot(v, v), 1e-12)); }

/// Light through a thin sheet from a light behind it, strongest looking towards the light.
static inline float craftTransmit(float3 n, float3 v, float3 l) {
  return saturate(-dot(n, l)) * (0.45 + 0.55 * pow(saturate(dot(-v, l)), 2.0));
}

static inline float craftSpecular(float3 n, float3 v, float3 l, float power) {
  const float3 h = craftUnit(l + v);
  // Normalised Blinn-Phong so a tight highlight is as bright as a broad one is wide.
  return pow(saturate(dot(n, h)), power) * (power + 8.0) / 25.0 * saturate(dot(n, l) * 4.0);
}

fragment BrushOut fs_craft(BrushVaryingEx in [[stage_in]],
                           constant PLFrameUniforms& frame [[buffer(PLBindFrame)]],
                           constant PLViewUniforms* views [[buffer(PLBindView)]],
                           constant PLMaterialUniforms& mat [[buffer(PLBindMaterial)]])
{
  float3 albedo = mat.color.rgb * in.color.rgb;
  float gloss = saturate(in.uv0.x);
  const float glow = saturate(in.uv0.y);
  const float skinCode = max(in.uv0.z, 0.0);
  const float skin = floor(skinCode + 1e-3);
  const float amount = saturate((skinCode - skin) / 0.998);
  const float metal = smoothstep(0.88, 1.0, gloss);

  const float3 n = craftUnit(in.normalTb);
  const float3 v = craftUnit(views[in.eye].eyePosTbRoom.xyz - in.posTb);
  const float nv = saturate(dot(n, v));
  const float3 l0 = craftUnit(frame.light0Dir.xyz), l1 = craftUnit(frame.light1Dir.xyz);

  if (skin == 3.0) {
    // Iridescent: a thin film whose colour turns with the angle, over the body colour (stronger at grazing angles).
    const float peak = max(max(albedo.r, albedo.g), max(albedo.b, 0.08));
    const float phase = 1.7 * nv + dot(albedo, float3(0.9, 0.5, 0.2));
    const float3 film = 0.5 + 0.5 * cos(6.2831853 * (phase + float3(0.0, 0.33, 0.67)));
    albedo = mix(albedo, film * max(peak, 0.55), amount * (0.45 + 0.5 * (1.0 - nv)));
    gloss = max(gloss, 0.55 * amount);
  } else if (skin == 4.0) {
    // Wet: darker, richer body under a clear coat.
    albedo = pow(albedo, float3(1.0 + 0.45 * amount)) * (1.0 - 0.12 * amount);
  }

  // Diffuse: the scene lights and a hemisphere fill, like Plume/Kit; metals keep little of it.
  const float3 light = tbLambertLight(n, frame);
  const float3 fill = frame.ambientColor.rgb * (0.18 + 0.14 * n.y);
  float3 rgb = albedo * (light + fill) * (1.0 - 0.75 * metal);

  // Highlights from both scene lights; tighter and stronger as gloss rises.
  const float power = mix(6.0, 220.0, gloss * gloss);
  const float strength = gloss * (0.18 + 0.6 * gloss);
  const float3 specTint = mix(float3(1.0), albedo, metal);
  const float3 spec = frame.light0Color.rgb * craftSpecular(n, v, l0, power)
                    + frame.light1Color.rgb * craftSpecular(n, v, l1, power);
  rgb += spec * specTint * strength;

  if (skin == 1.0) {
    // Translucent: the lights behind shine through in a deeper, richer tint, and a little fill wraps round.
    const float3 deep = pow(albedo, float3(1.6)) * 1.1;
    const float3 through = frame.light0Color.rgb * craftTransmit(n, v, l0) + frame.light1Color.rgb * craftTransmit(n, v, l1);
    rgb += deep * (through * 0.75 + frame.ambientColor.rgb * 0.1) * amount;
  } else if (skin == 2.0) {
    // Velvet: fibres catch the light at the rim and soften the centre.
    const float rim = pow(1.0 - nv, 2.5);
    rgb *= 1.0 - 0.18 * amount * nv;
    rgb += mix(albedo, float3(1.0), 0.35) * (light + fill) * rim * 0.75 * amount;
  } else if (skin == 4.0) {
    // Wet: a tight white highlight from each light and a clear reflection at grazing angles.
    const float3 coat = frame.light0Color.rgb * craftSpecular(n, v, l0, 900.0)
                      + frame.light1Color.rgb * craftSpecular(n, v, l1, 900.0);
    rgb += coat * 0.55 * amount;
  }

  // A soft sky reflection: brighter above the horizon. Metals show it in their own colour; glossy dielectrics only
  // at grazing angles (Schlick).
  const float3 r = reflect(-v, n);
  const float3 sky = mix(frame.ambientColor.rgb * 0.55, frame.ambientColor.rgb * 1.25 + frame.light0Color.rgb * 0.25,
                         smoothstep(-0.3, 0.6, r.y));
  const float fresnel = 0.04 + 0.96 * pow(1.0 - nv, 5.0);
  rgb += sky * mix(float3(fresnel * gloss * 0.8), albedo * (0.55 + 0.45 * fresnel), metal);
  if (skin == 4.0) { rgb += sky * fresnel * 0.6 * amount; }

  // Glow: the colour itself, a little above 1 so it blooms without clipping to white (the hue must survive), with a
  // hotter, paler core where the surface faces the eye.
  if (glow > 0.0) {
    const float peak = max(max(albedo.r, albedo.g), max(albedo.b, 1e-3));
    const float3 hue = albedo / peak;
    const float3 emit = mix(hue, float3(1.0), 0.3 * pow(nv, 4.0)) * (1.05 + 0.3 * nv);
    rgb = mix(rgb, emit, glow);
  }
  return brushOut(float4(tbApplyFog(rgb, frame.fogColor.rgb, in.viewDepth, frame), 1.0), in.viewDepth);
}
