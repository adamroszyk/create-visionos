// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import BrushKit
import Foundation
import PlumeRender
import TiltFormat

/// `plume-render --diorama <sketch.tilt> <out.png> [--size WxH] [--yaw DEG] [--pitch DEG] [--zoom Z] [--fov DEG]
/// [--scene NAME | --no-scene] [--turntable N]`: the sketch in miniature, orbited from outside, with its own scene
/// (the environment its file names) behind it. `--turntable N` writes N pictures around it (`out-00.png` ...).
func dioramaDemo(_ rest: [String]) throws {
  var args = rest
  guard args.count >= 2 else { usage() }
  let input = URL(fileURLWithPath: args.removeFirst())
  let output = URL(fileURLWithPath: args.removeFirst())
  var width = 800, height = 600
  var camera = DioramaCamera()
  var sceneName: String?, noScene = false
  var turntable = 0
  var textures: URL?
  while !args.isEmpty {
    switch args.removeFirst() {
    case "--size":
      let p = (args.isEmpty ? "" : args.removeFirst()).split(separator: "x").compactMap { Int($0) }
      guard p.count == 2 else { usage() }
      width = p[0]; height = p[1]
    case "--yaw": camera.yaw = (Float(args.isEmpty ? "" : args.removeFirst()) ?? 0) * .pi / 180
    case "--pitch": camera.pitch = (Float(args.isEmpty ? "" : args.removeFirst()) ?? 0) * .pi / 180
    case "--zoom": camera.zoom = Float(args.isEmpty ? "" : args.removeFirst()) ?? 1
    case "--fov": camera.fovDegrees = Float(args.isEmpty ? "" : args.removeFirst()) ?? camera.fovDegrees
    case "--scene": sceneName = args.isEmpty ? nil : args.removeFirst()
    case "--no-scene": noScene = true
    case "--turntable": turntable = Int(args.isEmpty ? "" : args.removeFirst()) ?? 0
    case "--textures": textures = args.isEmpty ? nil : URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
    default: usage()
    }
  }
  let t0 = Date()
  let document = try TiltDocument(contentsOf: input)
  let sketch = try SketchLoader.load(document: document)
  let presets = (try? EnvironmentCatalog.bundled()) ?? []
  var preset = noScene ? nil : EnvironmentCatalog.selectablePreset(guid: document.metadata.environmentPreset, in: presets)
  if let sceneName {
    preset = presets.first { $0.name.lowercased() == sceneName.lowercased() }
    if preset == nil { throw RenderError.pipeline("unknown scene \(sceneName)") }
  }
  let renderer = try DioramaRenderer(textureRoot: textures)
  renderer.show(sketch, environment: preset)
  let shots = max(turntable, 1)
  for i in 0 ..< shots {
    var c = camera
    if turntable > 0 { c.yaw += Float(i) / Float(turntable) * 2 * .pi }
    guard let image = renderer.renderImage(width: width, height: height, camera: c) else { throw RenderError.pipeline("render failed") }
    let target = turntable > 0
      ? output.deletingLastPathComponent().appendingPathComponent(
        output.deletingPathExtension().lastPathComponent + String(format: "-%02d.png", i))
      : output
    guard let png = DioramaRenderer.encodePNG(image) else { throw RenderError.pipeline("PNG encode failed") }
    try png.write(to: target)
  }
  let st = sketch.stats
  print("diorama of \(input.lastPathComponent): \(st.strokesGenerated) strokes, \(st.vertexCount) verts, scene \(preset?.name ?? "none"), "
        + "\(shots) picture(s) in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s; wrote \(output.path)")
}
