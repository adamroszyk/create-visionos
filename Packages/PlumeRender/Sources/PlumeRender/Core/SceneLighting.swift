// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The scene light rig the brush shaders read through PLFrameUniforms (ENV-01 / ENV-02): two
// directional lights (HDR colour = colour x intensity), a flat ambient colour, the fog and the
// reflection strength of an environment preset (Environment.cs, `environments.json`).
//
// Directions are "surface towards the light" unit vectors in TB room space (Unity left-handed): an
// upstream light shines along `rotation * +Z`, so the vector the shaders want is its negation.
// Upstream parents the two scene lights to the environment transform, not to the canvas, so they
// stay fixed in the room while the user moves or rotates the sketch: no scene pose is applied here.
//
// The default rig (`SceneLighting()`, and so `RenderSettings.lighting`) is Tilt Brush's "Standard"
// environment: a cool key light from above and behind the viewer, a warm fill from above and in
// front, a mid-grey ambient. The StandardSpecular shading (Standard.metal) and the Lambert family
// read exactly these values.

import Foundation
import simd
import BrushKit

public struct SceneLighting: Sendable, Equatable {
  /// Light 0: the main light (per-pixel upstream; it also carries the specular highlight).
  public var light0Dir: SIMD4<Float>
  public var light0Color: SIMD4<Float>
  /// Light 1: the secondary light (per-vertex / spherical harmonics upstream: diffuse only).
  public var light1Dir: SIMD4<Float>
  public var light1Color: SIMD4<Float>
  public var ambientColor: SIMD4<Float>
  /// xyz fog colour, w 1 when the preset has fog.
  public var fogColor: SIMD4<Float>
  /// x exponential density (Tilt Brush units), yzw reserved.
  public var fogParams: SIMD4<Float>
  /// x reflection intensity (`RenderSettings.reflectionIntensity`).
  public var reflection: SIMD4<Float>

  /// Tilt Brush's default environment (`SceneLighting.standard`).
  public init() { self = SceneLighting.standard }

  /// A rig with explicit values; fog and reflection default to "none" and 0.3 (the Standard preset's).
  public init(light0Dir: SIMD4<Float>, light0Color: SIMD4<Float>, light1Dir: SIMD4<Float>, light1Color: SIMD4<Float>,
              ambientColor: SIMD4<Float>, fogColor: SIMD4<Float> = .zero, fogParams: SIMD4<Float> = .zero,
              reflection: SIMD4<Float> = SIMD4(0.3, 0, 0, 0)) {
    self.light0Dir = light0Dir
    self.light0Color = light0Color
    self.light1Dir = light1Dir
    self.light1Color = light1Color
    self.ambientColor = ambientColor
    self.fogColor = fogColor
    self.fogParams = fogParams
    self.reflection = reflection
  }

  /// The rig of an environment preset.
  public init(environment e: EnvironmentPreset) {
    func direction(_ l: EnvironmentPreset.Light) -> SIMD4<Float> {
      // A few presets carry a zero quaternion for a light that is switched off (colour 0); Unity reads it as identity.
      var r = l.rotation ?? [0, 0, 0, 1]
      if r.count < 4 || r.contains(where: { !$0.isFinite }) || simd_length(SIMD4(r[0], r[1], r[2], r[3])) < 1e-4 { r = [0, 0, 0, 1] }
      let q = simd_normalize(simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3]))
      let towardsLight = -q.act(SIMD3<Float>(0, 0, 1))
      return SIMD4(simd_normalize(towardsLight), 0)
    }
    var rig = SceneLighting.neutral
    let directional = e.lights.filter { ($0.type ?? 1) == 1 }
    if let l = directional.first { rig.light0Dir = direction(l); rig.light0Color = l.hdrColor }
    if directional.count > 1 { rig.light1Dir = direction(directional[1]); rig.light1Color = directional[1].hdrColor } else { rig.light1Color = .zero }
    if let a = e.ambientColor, a.count >= 3 { rig.ambientColor = SIMD4(a[0], a[1], a[2], 1) }
    if e.fog.enabled, let c = e.fog.color, c.count >= 3 {
      rig.fogColor = SIMD4(c[0], c[1], c[2], 1)
      rig.fogParams = SIMD4(e.fog.density ?? 0, 0, 0, 0)
    }
    rig.reflection = SIMD4(e.reflection.intensity ?? 0.3, 0, 0, 0)
    self = rig
  }

  /// Tilt Brush's default ("Standard") environment, `environments.json` entry `ab080599-...`. Falls back to
  /// `standardFallback` (the same numbers, written out) when the bundled catalog cannot be read.
  public static let standard: SceneLighting = {
    if let envs = try? EnvironmentCatalog.bundled(), let std = envs.first(where: { $0.guid == EnvironmentCatalog.standardGuid }) {
      return SceneLighting(environment: std)
    }
    return standardFallback
  }()

  /// The Standard rig for passthrough (ENV-03): the same two lights and ambient, without fog (the real room has
  /// none), so a stroke 10 m away is not tinted.
  public static let passthrough: SceneLighting = standard.withoutFog()

  /// The rig with the fog switched off.
  public func withoutFog() -> SceneLighting {
    var l = self
    l.fogColor = .zero
    l.fogParams = .zero
    return l
  }

  /// A neutral white key light, what an environment without lights starts from.
  private static let neutral = SceneLighting(
    light0Dir: SIMD4(simd_normalize(SIMD3<Float>(0.35, 0.8, -0.45)), 0), light0Color: SIMD4(1, 1, 1, 0),
    light1Dir: SIMD4(simd_normalize(SIMD3<Float>(-0.4, 0.3, 0.8)), 0), light1Color: .zero,
    ambientColor: SIMD4(0.25, 0.25, 0.25, 1))

  /// `standard` with its numbers written out (Standard.asset: light 0 colour (0.486, 0.510, 0.620) x 1.6 at rotation
  /// (0.487, -0.112, 0.195, 0.844); light 1 colour (0.714, 0.702, 0.576) x 0.6 at (0.883, -0.321, 0.117, 0.321);
  /// ambient 0.392 grey; Exp2 fog colour (0.165, 0.165, 0.208), density 0.0025; reflection intensity 0.3).
  static let standardFallback = SceneLighting(
    light0Dir: SIMD4(0, 0.8660254, -0.5, 0), light0Color: SIMD4(0.7780392, 0.8156863, 0.9913726, 1),
    light1Dir: SIMD4(0, 0.6427876, 0.7660444, 0), light1Color: SIMD4(0.4282353, 0.4211765, 0.3458824, 1),
    ambientColor: SIMD4(0.39215687, 0.39215687, 0.39215687, 1),
    fogColor: SIMD4(0.16470589, 0.16470589, 0.20784314, 1), fogParams: SIMD4(0.0025, 0, 0, 0),
    reflection: SIMD4(0.3, 0, 0, 0))
}
