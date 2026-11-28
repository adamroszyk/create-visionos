// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// plume-render: offscreen render of a .tilt on the Mac GPU, through the same RenderEngine the
// headset uses. Lets the renderer be checked visually without a headset.
//
//   swift run plume-render <sketch.tilt> <out.png> [--size 1024x1024] [--stereo] [--mixed]
//                                                   [--yaw 30] [--frames 3] [--textures DIR]
//                                                   [--alpha | --checker] [--no-materials] [--no-bloom]
//                                                   [--time SECONDS] [--no-audio]
//                                                   [--view-zoom K | --nest K [--periods P | --zoom-loop N]]
//
//   --view-zoom K    magnify the painting K times about its middle (the environment stays)
//   --nest K         zoom K times, then "Nest here": the picture contains a 1/K copy of itself, forever
//   --periods P      with --nest: zoom P levels further along the nest (P = 1 returns to the same image: a seamless loop)
//   --zoom-loop N    with --nest: <out> is a folder; writes N frames frame-0000.png ... that zoom exactly one level, so the
//                    last frame leads back into the first (scripts/zoom-loop.sh encodes them as a looping video)
//   --no-materials   draw every brush with the fallback material (the look before the wave-0
//                    material table), for before/after comparisons
//   --textures DIR   brush texture root (default: $PLUME_BRUSH_TEXTURES, then the repo's Resources/Brushes)
//   --time SECONDS   freeze the shader clock (and the synthetic audio groove) at this time, so animated brushes
//                    (Fire, Rainbow, the pulsing ones) can be compared frame by frame
//   --no-audio       audio-reactive brushes run without music (AUDIO_REACTIVE off); default is the built-in 120 bpm groove
//   --alpha          write an RGBA PNG that keeps the composite's alpha (colour premultiplied)
//   --checker        composite premultiplied-over a checkerboard, so mixed-immersion coverage
//                    (what shows over passthrough, ADR 0006) can be inspected: use with --mixed

import BrushKit
import Foundation
import PlumeInput
import PlumeMath
import PlumeRender
import simd

/// How a PNG is written: `--alpha` keeps alpha, `--checker` composites over a checkerboard.
func alphaOutput(alpha: Bool, checker: Bool) -> OffscreenViewProvider.AlphaOutput {
  if checker { return .overCheckerboard(tile: 16) }
  return alpha ? .premultipliedRGBA : .dropped
}

/// `plume-render --paint out.png [--brush Light] [--color r,g,b] [--size 0.4] [--hover] [--mixed]`: a
/// synthetic hand pinches and draws a circle in the air, through the real stroke controller and
/// renderer. `--hover` keeps the hand moving without pinching, to show the size ring and preview line.
func paintDemo(_ rest: [String]) throws {
  var args = rest
  guard !args.isEmpty else { usage() }
  let output = URL(fileURLWithPath: args.removeFirst())
  var brushName = "Marker", color = SIMD4<Float>(1, 0.2, 0.2, 1), size: Float = 0.4
  var hover = false
  var table: Float?
  var mixed = false, alpha = false, checker = false, noMaterials = false, noBloom = false
  var textures: URL?
  var time: Float?, noAudio = false
  while !args.isEmpty {
    switch args.removeFirst() {
    case "--time": time = Float(args.isEmpty ? "" : args.removeFirst())
    case "--no-audio": noAudio = true
    case "--brush": brushName = args.isEmpty ? brushName : args.removeFirst()
    case "--size": size = Float(args.isEmpty ? "" : args.removeFirst()) ?? size
    case "--color":
      let c = (args.isEmpty ? "" : args.removeFirst()).split(separator: ",").compactMap { Float($0) }
      if c.count == 3 { color = SIMD4(c[0], c[1], c[2], 1) }
    case "--mixed": mixed = true
    case "--alpha": alpha = true
    case "--checker": checker = true
    case "--no-materials": noMaterials = true
    case "--no-bloom": noBloom = true
    case "--textures": textures = args.isEmpty ? nil : URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
    case "--hover": hover = true
    case "--table": table = Float(args.isEmpty ? "" : args.removeFirst())
    default: usage()
    }
  }
  let catalog = try BrushCatalog.bundled()
  guard let brush = catalog.descriptor(named: brushName) else { throw RenderError.pipeline("unknown brush \(brushName)") }
  let box = PaintSettingsBox(PaintSettings(brush: brush.guid, color: color, size: size))
  var settings = RenderSettings()
  settings.immersion = mixed ? .mixed : .full
  settings.bloom.enabled = !noBloom
  settings.placement = .worldOrigin
  settings.timeOverride = time
  if noAudio { settings.audio = .off }
  let rd = try RenderDevice(textureRoot: textures)
  let engine = RenderEngine(renderDevice: rd, settings: settings, catalog: noMaterials ? BrushCatalog(brushes: []) : nil)
  let controller = StrokeController(catalog: catalog, hands: hover ? PaintDemo.hoverHands() : PaintDemo.circleHands(), settings: box)
  engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
  engine.inbox.post(.setPlacement(.worldOrigin))
  if let table {
    // A pretend table top this high (metres) under the hand, for the Castle brushes to land on.
    let surface = SupportSurface(height: table, center: SIMD2(0, -0.5), size: SIMD2(1.2, 0.8))
    controller.surfaces = { [surface] }
  }
  engine.inbox.post(.setLiveStrokeSource(controller))
  let provider = OffscreenViewProvider(device: rd.device, width: 800, height: 800)
  if let table { provider.supportSurfaces = [SupportSurface(height: table, center: SIMD2(0, -0.5), size: SIMD2(1.2, 0.8))] }
  for _ in 0 ..< Int(2.2 * 90) { engine.renderOnce(on: provider) }
  rd.queue.makeCommandBuffer().map { $0.commit(); $0.waitUntilCompleted() }
  try provider.writePNG(to: output, alpha: alphaOutput(alpha: alpha, checker: checker))
  let st = engine.stats
  print("painted with \(brush.name): \(st.strokes) stroke(s), \(st.vertices) vertices; wrote \(output.path)")
}

/// `plume-render --environment NAME out.png [--mixed] [--size WxH] [--eye x,y,z] [--look x,y,z] [--fov 70]
/// [--time S] [--stereo] [--alpha | --checker]`: renders a Tilt Brush environment (DressForm, Pedestal, ...)
/// with no strokes, from a chosen viewpoint (metres, world space: the origin is on the floor, the room
/// +Z axis points along world -Z). `--mixed` shows only the props over a transparent background.
func environmentDemo(_ rest: [String]) throws {
  var args = rest
  guard args.count >= 2 else { usage() }
  let name = args.removeFirst()
  let output = URL(fileURLWithPath: args.removeFirst())
  var width = 1000, height = 800, mixed = false, stereo = false, alpha = false, checker = false, noBloom = false
  var eye = SIMD3<Float>(0, 1.5, 0), look = SIMD3<Float>(0, 1.1, -0.5), fov: Float = 70, time: Float?
  func triple(_ s: String) -> SIMD3<Float>? {
    let v = s.split(separator: ",").compactMap { Float($0) }
    return v.count == 3 ? SIMD3(v[0], v[1], v[2]) : nil
  }
  while !args.isEmpty {
    switch args.removeFirst() {
    case "--size":
      let p = (args.isEmpty ? "" : args.removeFirst()).split(separator: "x").compactMap { Int($0) }
      guard p.count == 2 else { usage() }
      width = p[0]; height = p[1]
    case "--mixed": mixed = true
    case "--stereo": stereo = true
    case "--alpha": alpha = true
    case "--checker": checker = true
    case "--no-bloom": noBloom = true
    case "--eye": eye = triple(args.isEmpty ? "" : args.removeFirst()) ?? eye
    case "--look": look = triple(args.isEmpty ? "" : args.removeFirst()) ?? look
    case "--fov": fov = Float(args.isEmpty ? "" : args.removeFirst()) ?? fov
    case "--time": time = Float(args.isEmpty ? "" : args.removeFirst())
    default: usage()
    }
  }
  guard let preset = try EnvironmentCatalog.bundled().first(where: { $0.name.lowercased() == name.lowercased() }) else {
    throw RenderError.pipeline("unknown environment \(name)")
  }
  var settings = RenderSettings()
  settings.immersion = mixed ? .mixed : .full
  settings.bloom.enabled = !noBloom
  settings.placement = .worldOrigin
  settings.timeOverride = time
  let rd = try RenderDevice()
  let engine = RenderEngine(renderDevice: rd, settings: settings)
  let zAxis = simd_normalize(eye - look)
  let xAxis = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), zAxis))
  let yAxis = simd_cross(zAxis, xAxis)
  let pose = simd_float4x4(columns: (SIMD4(xAxis, 0), SIMD4(yAxis, 0), SIMD4(zAxis, 0), SIMD4(eye, 1)))
  let provider = OffscreenViewProvider(device: rd.device, width: width, height: height, stereo: stereo,
                                       headPose: pose, fovDegrees: fov)
  engine.inbox.post(.resetSketch(boundsMin: .zero, boundsMax: .zero))
  engine.inbox.post(.setPlacement(.worldOrigin))
  engine.inbox.post(.setEnvironment(EnvironmentSelection(preset: preset, instant: true)))
  engine.renderOnce(on: provider)
  let loaded = engine.waitForEnvironmentContent()
  for _ in 0 ..< 4 { engine.renderOnce(on: provider) }
  rd.queue.makeCommandBuffer().map { $0.commit(); $0.waitUntilCompleted() }
  try provider.writePNG(to: output, alpha: alphaOutput(alpha: alpha, checker: checker))
  let st = engine.environmentStatus
  print("environment \(preset.name) (\(mixed ? "mixed: props only" : "full")): \(loaded ? (st.contentLoaded ? "content loaded" : "sky and lights only") : "LOAD FAILED"), \(st.triangles) tris, props \(st.hasProps); wrote \(output.path)")
}

func usage() -> Never {
  FileHandle.standardError.write(Data("""
    usage: plume-render <sketch.tilt> <out.png> [--size WxH] [--stereo] [--mixed] [--yaw DEG] [--tabletop [--fov DEG] [--pitch RAD] [--fit METRES | --scale M_PER_UNIT] [--mood day|golden|dusk] [--eye-height M] [--eye-back M] [--anchor FULL.tilt]] [--frames N] [--textures DIR] [--alpha | --checker] [--no-materials] [--no-bloom] [--time SECONDS] [--no-audio] [--view-zoom K | --nest K [--periods P]]
           plume-render --environment <NAME> <out.png> [--mixed] [--size WxH] [--eye x,y,z] [--look x,y,z] [--fov DEG] [--time S] [--stereo] [--alpha | --checker]
           plume-render --diorama <sketch.tilt> <out.png> [--size WxH] [--yaw DEG] [--pitch DEG] [--zoom Z] [--fov DEG] [--scene NAME | --no-scene] [--turntable N] [--textures DIR]
           plume-render --castle <out.tilt> [--piece NAME | --theme NAME] [--white]
           plume-render --showcase <out.tilt> <scene> | --showcase --list
           plume-render --sounds <out.wav> [--gain G]
           plume-render --palette <out.png> [--tab brushes|color|tools] [--page N] [--hover N] [--press N] [--cursor] [--hsv h,s,v] [--motion SECONDS] ...
           plume-render --paint <out.png> [--brush NAME] [--color r,g,b] [--size S] [--hover] [--table Y] [--mixed] [--textures DIR] [--alpha | --checker] [--no-materials] [--no-bloom] [--time SECONDS] [--no-audio]

    """.utf8))
  exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
if args.first == "--environment" {
  do { try environmentDemo(Array(args.dropFirst())) } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
if args.first == "--paint" {
  do { try paintDemo(Array(args.dropFirst())) } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
if args.first == "--diorama" {
  do { try dioramaDemo(Array(args.dropFirst())) } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
if args.first == "--showcase" {
  do { try showcaseDemo(Array(args.dropFirst())) } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
if args.first == "--craft" {
  do { try craftDemo(Array(args.dropFirst())) } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
if args.first == "--castle" {
  do { try castleDemo(Array(args.dropFirst())) } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
if args.first == "--sounds" {
  do { try soundDemo(Array(args.dropFirst())) } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
if args.first == "--palette" {
  do { try MainActor.assumeIsolated { try paletteDemo(Array(args.dropFirst())) } } catch { FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1) }
  exit(0)
}
guard args.count >= 2 else { usage() }
let input = URL(fileURLWithPath: args.removeFirst())
let output = URL(fileURLWithPath: args.removeFirst())
var width = 1024, height = 1024, stereo = false, mixed = false, yaw: Float = 0, frames = 3
var alpha = false, checker = false, noMaterials = false, noBloom = false
var textures: URL?
var time: Float?, noAudio = false
var viewZoom: Double?, nestZoom: Double?, nestPeriods = 0.0, loopFrames = 0
var tabletop = false
var fov: Float = 90
/// Tabletop: the widest the sketch may be on the table, metres.
var fit: Float = 0.8
/// Tabletop: a fixed size instead, metres per canvas unit (keeps pieces the same size from scene to scene).
var scale: Float?
/// The light rig by time of day (`SceneLighting.mood`).
var mood: String?
/// Tabletop eye: height above the floor and distance back from the table centre, metres.
var eyeHeight: Float = 1.55, eyeBack: Float = 0.9
/// Tabletop: place by this sketch's bounds instead (frames of a time-lapse stay put).
var anchor: URL?
/// Tabletop camera pitch in radians (down is negative).
var pitch: Float = -0.72
while !args.isEmpty {
  switch args.removeFirst() {
  case "--time": time = Float(args.isEmpty ? "" : args.removeFirst())
  case "--no-audio": noAudio = true
  case "--size":
    let p = (args.isEmpty ? "" : args.removeFirst()).split(separator: "x").compactMap { Int($0) }
    guard p.count == 2 else { usage() }
    width = p[0]; height = p[1]
  case "--stereo": stereo = true
  case "--mixed": mixed = true
  case "--alpha": alpha = true
  case "--checker": checker = true
  case "--no-materials": noMaterials = true
  case "--no-bloom": noBloom = true
  case "--textures": textures = args.isEmpty ? nil : URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
  case "--yaw": yaw = Float(args.isEmpty ? "" : args.removeFirst()) ?? 0
  case "--tabletop": tabletop = true
  case "--eye-height": eyeHeight = Float(args.isEmpty ? "" : args.removeFirst()) ?? eyeHeight
  case "--eye-back": eyeBack = Float(args.isEmpty ? "" : args.removeFirst()) ?? eyeBack
  case "--anchor": anchor = args.isEmpty ? nil : URL(fileURLWithPath: args.removeFirst())
  case "--mood": mood = args.isEmpty ? nil : args.removeFirst()
  case "--scale": scale = Float(args.isEmpty ? "" : args.removeFirst())
  case "--fit": fit = Float(args.isEmpty ? "" : args.removeFirst()) ?? fit
  case "--fov": fov = Float(args.isEmpty ? "" : args.removeFirst()) ?? fov
  case "--pitch": pitch = Float(args.isEmpty ? "" : args.removeFirst()) ?? pitch
  case "--frames": frames = Int(args.isEmpty ? "" : args.removeFirst()) ?? 3
  case "--view-zoom": viewZoom = Double(args.isEmpty ? "" : args.removeFirst())
  case "--nest": nestZoom = Double(args.isEmpty ? "" : args.removeFirst())
  case "--periods": nestPeriods = Double(args.isEmpty ? "" : args.removeFirst()) ?? 0
  case "--zoom-loop": loopFrames = Int(args.isEmpty ? "" : args.removeFirst()) ?? 0
  default: usage()
  }
}

do {
  let t0 = Date()
  let sketch = try SketchLoader.load(url: input)
  let s = sketch.stats
  print("loaded \(input.lastPathComponent): \(s.strokesGenerated)/\(s.strokeRecords) strokes, \(s.vertexCount) verts, \(s.triangleCount) tris in \(String(format: "%.2f", s.seconds)) s")
  if !s.skippedReasons.isEmpty { print("skipped: \(s.skippedReasons)") }
  print("bounds (dm): \(sketch.boundsMin) .. \(sketch.boundsMax)")

  var settings = RenderSettings()
  settings.immersion = mixed ? .mixed : .full
  settings.bloom.enabled = !noBloom
  settings.placement = .frontOfUser(distance: 1.0, maxSize: 1.5, yawDegrees: yaw)
  settings.timeOverride = time
  if noAudio { settings.audio = .off }
  if let mood, let rig = SceneLighting.mood(mood) { settings.lighting = rig }
  let rd = try RenderDevice(textureRoot: textures)
  print("device: \(rd.device.name), shader library from \(rd.libraryFromSource ? "runtime source" : "metallib")")
  let engine = RenderEngine(renderDevice: rd, settings: settings, catalog: noMaterials ? BrushCatalog(brushes: []) : nil)
  let provider = OffscreenViewProvider(device: rd.device, width: width, height: height, stereo: stereo, fovDegrees: fov)
  if tabletop {
    // The sketch standing on a table (top at 0.75 m, 0.9 m ahead, at most 0.8 m across), which plane detection would
    // report, seen from a standing eye looking down at it: for checking shadows on real surfaces.
    let frame = try anchor.map { try SketchLoader.load(url: $0) } ?? sketch
    let ext = frame.boundsMax - frame.boundsMin
    let k = scale.map { $0 / 0.1 } ?? min(1, fit / max(max(ext.x, ext.z), 1e-3) / 0.1)
    let c = (frame.boundsMin + frame.boundsMax) * 0.5
    let bottom = SIMD3<Float>(c.x, frame.boundsMin.y, c.z)
    let turn = simd_float4x4(simd_quatf(angle: yaw * .pi / 180, axis: SIMD3(0, 1, 0)))
    settings.placement = .fixed(RenderEngine.translation(SIMD3(0, 0.75, -0.9)) * turn * AxisConvention.unityToRealityKit
      * simd_float4x4(diagonal: SIMD4(0.1 * k, 0.1 * k, 0.1 * k, 1)) * RenderEngine.translation(-bottom))
    engine.inbox.post(.setPlacement(settings.placement))
    provider.headPose = RenderEngine.translation(SIMD3(0, eyeHeight, -0.9 + eyeBack)) * simd_float4x4(simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0)))
    provider.supportSurfaces = [SupportSurface(height: 0.75, center: SIMD2(0, -0.9), size: SIMD2(1.6, 1.1))]
  }
  engine.inbox.post(.resetSketch(boundsMin: sketch.boundsMin, boundsMax: sketch.boundsMax))
  engine.inbox.post(.setSketchClockOffset(milliseconds: sketch.nextTimestampMs == .max ? 0 : sketch.nextTimestampMs))
  engine.inbox.post(.appendStrokes(sketch.strokes))
  if let k = viewZoom { engine.inbox.post(.zoom(.zoom(factor: k, pivot: .content))) }
  if let k = nestZoom {
    engine.inbox.post(.zoom(.zoom(factor: k, pivot: .content)))
    engine.inbox.post(.zoom(.nestHere))
    if nestPeriods != 0 { engine.inbox.post(.zoom(.advance(periods: nestPeriods))) }
  }
  // Strokes stream into the GPU under a per-frame time budget; render until all have arrived.
  var rendered = 0
  while rendered < max(frames, 1) || (engine.stats.strokes < sketch.strokes.count && rendered < 2000) {
    engine.renderOnce(on: provider)
    rendered += 1
  }
  rd.queue.makeCommandBuffer().map { $0.commit(); $0.waitUntilCompleted() }

  let st = engine.stats
  print("engine: \(st.frames) frames, \(st.strokes) strokes, \(st.vertices) verts, last frame \(String(format: "%.2f", st.lastFrameMilliseconds)) ms")
  let mode = alphaOutput(alpha: alpha, checker: checker)
  if loopFrames > 0 {
    guard nestZoom != nil else { throw RenderError.pipeline("--zoom-loop needs --nest K") }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    for i in 0 ..< loopFrames {
      if i > 0 { engine.inbox.post(.zoom(.advance(periods: 1 / Double(loopFrames)))) }
      engine.renderOnce(on: provider)
      engine.renderOnce(on: provider)
      rd.queue.makeCommandBuffer().map { $0.commit(); $0.waitUntilCompleted() }
      try provider.writePNG(to: output.appendingPathComponent(String(format: "frame-%04d.png", i)), alpha: mode)
    }
    print("wrote \(loopFrames) frames to \(output.path) in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s; one zoom level, seamless")
    exit(0)
  }
  try provider.writePNG(to: output, alpha: mode)
  if stereo { try provider.writePNG(to: output.deletingPathExtension().appendingPathExtension("right.png"), slice: 1, alpha: mode) }
  print("wrote \(output.path) in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
} catch {
  FileHandle.standardError.write(Data("error: \(error)\n".utf8))
  exit(1)
}
