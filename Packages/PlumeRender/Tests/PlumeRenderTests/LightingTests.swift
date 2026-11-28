// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The scene light rig (ENV-01 / ENV-02 / ENV-03) and the StandardSpecular BRDF of Standard.metal checked against a CPU port
// of the same equations (UnityStandardBRDF `BRDF1_Unity_PBS`, gamma space).

import simd
import XCTest
import BrushKit
import StrokeKit
@testable import PlumeRender

final class LightingTests: XCTestCase {
  private typealias T = RenderTestSupport

  // MARK: The rig

  func testTheDefaultRigIsTiltBrushsStandardEnvironment() throws {
    XCTAssertEqual(RenderSettings().lighting, SceneLighting.passthrough, "the default rig is the Standard lights without fog until an environment renders")
    XCTAssertEqual(SceneLighting.passthrough.light0Color, SceneLighting.standard.light0Color)
    XCTAssertEqual(SceneLighting(), SceneLighting.standard)
    let l = SceneLighting.standard
    // Standard.asset: light 0 (0.486, 0.510, 0.620) x 1.6, light 1 (0.714, 0.702, 0.576) x 0.6, ambient 0.392.
    XCTAssertEqual(l.light0Color.x, 0.4862745 * 1.6, accuracy: 1e-4)
    XCTAssertEqual(l.light0Color.z, 0.61960787 * 1.6, accuracy: 1e-4)
    XCTAssertEqual(l.light1Color.y, 0.7019608 * 0.6, accuracy: 1e-4)
    XCTAssertEqual(l.ambientColor.x, 0.39215687, accuracy: 1e-5)
    XCTAssertEqual(l.reflection.x, 0.3, accuracy: 1e-6)
    // Key light from above and behind the viewer (who looks along +z), fill from above and in front.
    XCTAssertEqual(l.light0Dir.y, 0.866, accuracy: 0.001)
    XCTAssertEqual(l.light0Dir.z, -0.5, accuracy: 0.001)
    XCTAssertEqual(l.light1Dir.y, 0.643, accuracy: 0.001)
    XCTAssertEqual(l.light1Dir.z, 0.766, accuracy: 0.001)
    XCTAssertGreaterThan(l.fogColor.w, 0.5)
    XCTAssertEqual(l.fogParams.x, 0.0025, accuracy: 1e-6)
  }

  func testTheWrittenOutFallbackMatchesTheBundledPreset() {
    // `standardFallback` is only used when environments.json cannot be read; it must not drift from the data.
    let a = SceneLighting.standard, b = SceneLighting.standardFallback
    for (x, y) in [(a.light0Dir, b.light0Dir), (a.light0Color, b.light0Color), (a.light1Dir, b.light1Dir), (a.light1Color, b.light1Color),
                   (a.ambientColor, b.ambientColor), (a.fogColor, b.fogColor), (a.fogParams, b.fogParams), (a.reflection, b.reflection)] {
      XCTAssertEqual(simd_distance(x, y), 0, accuracy: 2e-4)
    }
  }

  func testEveryPresetGivesAUsableRig() throws {
    let envs = try EnvironmentCatalog.bundled()
    XCTAssertGreaterThanOrEqual(envs.count, 12)
    for e in envs {
      let l = SceneLighting(environment: e)
      for d in [l.light0Dir, l.light1Dir] {
        XCTAssertEqual(simd_length(SIMD3(d.x, d.y, d.z)), 1, accuracy: 1e-3, "\(e.name): directions are unit vectors")
      }
      for c in [l.light0Color, l.light1Color, l.ambientColor, l.fogColor, l.reflection] {
        XCTAssertTrue(c.x.isFinite && c.y.isFinite && c.z.isFinite && c.x >= 0 && c.y >= 0 && c.z >= 0, e.name)
      }
      XCTAssertEqual(l.fogColor.w > 0.5, e.fog.enabled && e.fog.color != nil, e.name)
    }
  }

  func testPassthroughRigKeepsTheLightsAndDropsTheFog() {
    let p = SceneLighting.passthrough
    XCTAssertEqual(p.light0Color, SceneLighting.standard.light0Color)
    XCTAssertEqual(p.light1Dir, SceneLighting.standard.light1Dir)
    XCTAssertEqual(p.ambientColor, SceneLighting.standard.ambientColor)
    XCTAssertEqual(p.fogColor, .zero)
    XCTAssertEqual(p.fogParams, .zero)
  }

  // MARK: The BRDF against a CPU port

  /// `BRDF1_Unity_PBS` with `UNITY_COLORSPACE_GAMMA`, the main light plus flat ambient and spherical-harmonics light 1
  /// (see Standard.metal `stdShade`). The reflection probe is the same gradient.
  private func cpuStandard(n n0: SIMD3<Float>, v: SIMD3<Float>, albedo: SIMD3<Float>, spec: SIMD3<Float>, smoothness: Float,
                           lighting l: SceneLighting) -> SIMD3<Float> {
    func pow5(_ x: Float) -> Float { x * x * x * x * x }
    func sat(_ x: Float) -> Float { min(max(x, 0), 1) }
    let oneMinusReflectivity = 1 - max(spec.x, spec.y, spec.z)
    let diffColor = albedo * oneMinusReflectivity
    let perceptualRoughness = 1 - smoothness
    let roughness = max(perceptualRoughness * perceptualRoughness, 0.002)
    let light = SIMD3(l.light0Dir.x, l.light0Dir.y, l.light0Dir.z)
    let lightColor = SIMD3(l.light0Color.x, l.light0Color.y, l.light0Color.z)
    let ambient = SIMD3(l.ambientColor.x, l.ambientColor.y, l.ambientColor.z)
    var n = n0
    let shift = simd_dot(n, v)
    let reflUVW = simd_reflect(-v, n0)
    if shift < 0 { n = n + v * (-shift + 1e-5) }
    let hv = light + v
    let h = hv / sqrt(max(0.001, simd_dot(hv, hv)))
    let nv = sat(simd_dot(n, v)), nl = sat(simd_dot(n, light)), nh = sat(simd_dot(n, h)), lh = sat(simd_dot(light, h))
    let fd90 = 0.5 + 2 * lh * lh * perceptualRoughness
    let diffuse = (1 + (fd90 - 1) * pow5(1 - nl)) * (1 + (fd90 - 1) * pow5(1 - nv)) * nl
    let lambdaV = nl * (nv * (1 - roughness) + roughness), lambdaL = nv * (nl * (1 - roughness) + roughness)
    let vis = 0.5 / (lambdaV + lambdaL + 1e-5)
    let a2 = roughness * roughness
    let d = (nh * a2 - nh) * nh + 1
    let ggx = (1 / Float.pi) * a2 / (d * d + 1e-7)
    var specTerm = sqrt(max(1e-4, vis * ggx * Float.pi))
    specTerm = max(0, specTerm * nl)
    if spec == .zero { specTerm = 0 }
    let surfaceReduction = 1 - 0.28 * roughness * perceptualRoughness
    let grazing = sat(smoothness + (1 - oneMinusReflectivity))
    let specGray = simd_dot(spec, SIMD3(0.3, 0.59, 0.11))
    let l1 = sat(simd_dot(n0, SIMD3(l.light1Dir.x, l.light1Dir.y, l.light1Dir.z))) * (1 - specGray)
    let sh = SIMD3(l.light1Color.x, l.light1Color.y, l.light1Color.z) * l1
    // The probe stand-in.
    let sky = ambient, horizon = ambient * 0.6, ground = ambient * 0.3
    let c = reflUVW.y > 0 ? simd_mix(horizon, sky, SIMD3(repeating: reflUVW.y)) : simd_mix(horizon, ground, SIMD3(repeating: -reflUVW.y))
    let blur = sat(perceptualRoughness * (1.7 - 0.7 * perceptualRoughness))
    let env = simd_mix(c, horizon, SIMD3(repeating: blur)) * l.reflection.x
    func fresnel(_ cosA: Float) -> SIMD3<Float> { spec + (SIMD3(repeating: 1) - spec) * pow5(1 - cosA) }
    let fresnelLerp = simd_mix(spec, SIMD3(repeating: grazing), SIMD3(repeating: pow5(1 - nv)))
    return diffColor * (ambient + sh + lightColor * diffuse) + specTerm * lightColor * fresnel(lh) + surfaceReduction * env * fresnelLerp
  }

  func testTheShaderMatchesTheCPUPortOfTheBRDF() throws {
    let catalog = try T.catalog()
    let table = BrushMaterialTable(catalog: catalog)
    // Ink (DS): spec 0.235, shininess 0.4. WetPaint: spec 0.14, shininess 0.85. DuctTape: _Color 0.706, spec 0.537.
    let names = ["Ink", "WetPaint", "DuctTape"]
    let lightings: [SceneLighting] = [SceneLighting.standard, {
      var l = SceneLighting.standard
      l.light0Dir = SIMD4(simd_normalize(SIMD3<Float>(0.5, 0.3, -0.8)), 0)
      l.reflection = SIMD4(1.5, 0, 0, 0)
      return l
    }()]
    for name in names {
      let guid = try T.guid(name, catalog)
      let slot = try XCTUnwrap(table.slot(for: guid), name)
      let u = slot.uniforms
      for lighting in lightings {
        // A white, opaque vertex colour and texture; the quad's normal is -z (towards the camera), the camera is at the origin
        // 0.5 m in front of its centre, so the centre pixel's view vector is (0, 0, -1) to within a fraction of a degree.
        var stroke = T.quad(brush: guid, blend: .cutout, rgba: (255, 255, 255, 255))
        stroke.indices = [0, 2, 1, 0, 3, 2]
        stroke.vertices.withUnsafeMutableBytes { raw in
          for i in 0 ..< 4 { raw.storeBytes(of: Float(-1), toByteOffset: i * 56 + 36, as: Float.self) }
        }
        let root = T.tempDirectory("brdf")
        if let p = slot.textures[.main] { T.writePNG(root.appendingPathComponent(p), width: 8, height: 8) { _, _ in (255, 255, 255, 255) } }
        let scene = try T.render([stroke], textureRoot: root, catalog: catalog) { $0.lighting = lighting; $0.immersion = .full }
        let got = try T.hdrCenter(scene)
        let expect = cpuStandard(n: SIMD3(0, 0, -1), v: SIMD3(0, 0, -1), albedo: SIMD3(u.color.x, u.color.y, u.color.z),
                                 spec: SIMD3(u.specColor.x, u.specColor.y, u.specColor.z), smoothness: u.shininess, lighting: lighting)
        XCTAssertEqual(got.x, expect.x, accuracy: 0.015, "\(name) r")
        XCTAssertEqual(got.y, expect.y, accuracy: 0.015, "\(name) g")
        XCTAssertEqual(got.z, expect.z, accuracy: 0.015, "\(name) b")
      }
    }
  }

  func testTheDefaultRigLightsAStandardBrushWithoutAnyConfiguration() throws {
    // Nothing configured: RenderSettings() lights the stroke with the Standard rig (the old placeholder was a fixed
    // half-Lambert scale of the vertex colour). White Ink facing the camera, key light at N.L = 0.5 from above and behind it.
    let catalog = try T.catalog()
    let table = BrushMaterialTable(catalog: catalog)
    let ink = try T.guid("Ink", catalog)
    let u = try XCTUnwrap(table.slot(for: ink)).uniforms
    var s = T.quad(brush: ink, blend: .cutout)
    s.indices = [0, 2, 1, 0, 3, 2]
    s.vertices.withUnsafeMutableBytes { raw in
      for i in 0 ..< 4 { raw.storeBytes(of: Float(-1), toByteOffset: i * 56 + 36, as: Float.self) }
    }
    let got = try T.hdrCenter(try T.render([s], catalog: catalog))
    let expect = cpuStandard(n: SIMD3(0, 0, -1), v: SIMD3(0, 0, -1), albedo: SIMD3(u.color.x, u.color.y, u.color.z),
                             spec: SIMD3(u.specColor.x, u.specColor.y, u.specColor.z), smoothness: u.shininess, lighting: .standard)
    XCTAssertEqual(got.x, expect.x, accuracy: 0.02)
    XCTAssertEqual(got.y, expect.y, accuracy: 0.02)
    XCTAssertEqual(got.z, expect.z, accuracy: 0.02)
    // The cool key light tints it blue-ish; the placeholder's grey scale could not.
    XCTAssertGreaterThan(got.z, got.x)
  }
}
