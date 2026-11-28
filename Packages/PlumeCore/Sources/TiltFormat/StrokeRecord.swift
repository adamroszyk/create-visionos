// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// File-level stroke representation for data.sketch (Assets/Scripts/Save/SketchWriter.cs).
// All values are in Tilt Brush canvas space: Unity left-handed axes, decimeters.

import Foundation
import simd
import PlumeMath

/// One control point, laid out exactly like Tilt Brush's on-disk record when the
/// control-point extension mask is Pressure|Timestamp (0b11): 36 bytes.
/// Do not use SIMD3/SIMD4 fields here (their stride is 16 bytes).
@frozen
public struct ControlPoint: Equatable, Sendable {
  public var px: Float, py: Float, pz: Float
  public var qx: Float, qy: Float, qz: Float, qw: Float
  public var pressure: Float
  public var timestampMs: UInt32

  public init(position: Vec3, orientation: Quat, pressure: Float = 1, timestampMs: UInt32 = 0) {
    px = position.x; py = position.y; pz = position.z
    qx = orientation.imag.x; qy = orientation.imag.y; qz = orientation.imag.z; qw = orientation.real
    self.pressure = pressure
    self.timestampMs = timestampMs
  }

  @inlinable public var position: Vec3 {
    get { Vec3(px, py, pz) }
    set { px = newValue.x; py = newValue.y; pz = newValue.z }
  }

  @inlinable public var orientation: Quat {
    get { Quat(ix: qx, iy: qy, iz: qz, r: qw) }
    set { qx = newValue.imag.x; qy = newValue.imag.y; qz = newValue.imag.z; qw = newValue.real }
  }
}

/// Stroke extension bits (SketchWriter.cs StrokeExtension; Open Brush additions marked).
public struct StrokeExtension: OptionSet, Sendable, Hashable {
  public let rawValue: UInt32
  public init(rawValue: UInt32) { self.rawValue = rawValue }
  public static let flags = StrokeExtension(rawValue: 1 << 0)
  public static let scale = StrokeExtension(rawValue: 1 << 1)
  public static let group = StrokeExtension(rawValue: 1 << 2)
  public static let seed = StrokeExtension(rawValue: 1 << 3)
  /// Open Brush: layer index (0 = main canvas).
  public static let layer = StrokeExtension(rawValue: 1 << 4)
  /// Open Brush: length-prefixed per-control-point color overrides.
  public static let controlPointColors = StrokeExtension(rawValue: 1 << 16)
}

/// Control point extension bits.
public struct ControlPointExtension: OptionSet, Sendable, Hashable {
  public let rawValue: UInt32
  public init(rawValue: UInt32) { self.rawValue = rawValue }
  public static let pressure = ControlPointExtension(rawValue: 1 << 0)
  public static let timestamp = ControlPointExtension(rawValue: 1 << 1)
  public static let standard: ControlPointExtension = [.pressure, .timestamp]
}

/// Stroke flags (SketchMemoryScript.StrokeFlags).
public struct StrokeFlags: OptionSet, Sendable, Hashable {
  public let rawValue: UInt32
  public init(rawValue: UInt32) { self.rawValue = rawValue }
  public static let deprecated1 = StrokeFlags(rawValue: 1 << 0)
  /// This stroke continues the undo group of the previous stroke (e.g. mirrored strokes).
  public static let isGroupContinue = StrokeFlags(rawValue: 1 << 1)
}

/// Open Brush per-control-point color overrides.
public struct ColorOverride: Equatable, Sendable {
  public enum Mode: UInt32, Sendable { case none = 0, replace = 1, multiply = 2, add = 3 }
  public var mode: Mode
  /// One entry per control point; nil = no override for that point. RGBA8 (Color32).
  public var colors: [SIMD4<UInt8>?]

  public init(mode: Mode, colors: [SIMD4<UInt8>?]) {
    self.mode = mode
    self.colors = colors
  }

  init(parsing blob: Data) throws {
    var r = ByteReader(blob)
    guard let m = Mode(rawValue: try r.u32()) else { throw TiltError.corrupt("ColorOverride mode") }
    let count = Int(try r.i32())
    guard count >= 0, count <= blob.count * 8 else { throw TiltError.corrupt("ColorOverride count") }
    let bits = try r.bytes((count + 7) / 8)
    var out = [SIMD4<UInt8>?](repeating: nil, count: count)
    for i in 0 ..< count where (bits[bits.startIndex + i / 8] >> UInt8(i % 8)) & 1 == 1 {
      let v = try r.u32()
      out[i] = SIMD4<UInt8>(UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24))
    }
    mode = m
    colors = out
  }

  func encoded() -> Data {
    var w = ByteWriter()
    w.u32(mode.rawValue)
    w.i32(Int32(colors.count))
    var bits = [UInt8](repeating: 0, count: (colors.count + 7) / 8)
    for (i, c) in colors.enumerated() where c != nil { bits[i / 8] |= 1 << UInt8(i % 8) }
    w.bytes(Data(bits))
    for c in colors.compactMap({ $0 }) {
      w.u32(UInt32(c.x) | UInt32(c.y) << 8 | UInt32(c.z) << 16 | UInt32(c.w) << 24)
    }
    return w.data
  }
}

/// An extension we do not understand, preserved for lossless round-trips.
public enum UnknownExtension: Equatable, Sendable {
  /// Bits 0-15: exactly one 32-bit word.
  case word(bit: UInt32, value: UInt32)
  /// Bits 16-31: length-prefixed blob.
  case blob(bit: UInt32, data: Data)

  var bit: UInt32 {
    switch self { case .word(let b, _), .blob(let b, _): return b }
  }
}

/// One stroke as stored in data.sketch.
public struct StrokeRecord: Equatable, Sendable {
  /// Index into metadata `BrushIndex`.
  public var brushIndex: Int32
  /// sRGB-encoded ("gamma") RGBA floats as Tilt Brush stores them.
  public var color: SIMD4<Float>
  /// Pointer (room-space) brush size when drawn.
  public var brushSize: Float
  /// Pointer-to-canvas scale. Canvas-space size = brushSize * brushScale.
  public var brushScale: Float = 1
  public var flags: StrokeFlags = []
  /// 0 = no group.
  public var group: UInt32 = 0
  /// RNG seed for procedural brushes. `seedWasBackfilled` is true when the file had none.
  public var seed: Int32 = 0
  public var seedWasBackfilled = false
  /// Open Brush layer index. 0 = main canvas.
  public var layer: UInt32 = 0
  public var colorOverride: ColorOverride?
  public var controlPoints: [ControlPoint]

  /// Masks as found in the file (used to reproduce unedited files byte-for-byte).
  public var sourceStrokeMask: UInt32?
  public var sourceControlPointMask: UInt32?
  public var unknownStrokeExtensions: [UnknownExtension] = []
  /// Unknown control point extension words, `controlPoints.count * popcount(unknownBits)`.
  public var unknownControlPointWords: [UInt32] = []

  public init(brushIndex: Int32, color: SIMD4<Float>, brushSize: Float,
              controlPoints: [ControlPoint]) {
    self.brushIndex = brushIndex
    self.color = color
    self.brushSize = brushSize
    self.controlPoints = controlPoints
  }

  /// Canvas-space brush size.
  public var canvasSize: Float { brushSize * brushScale }
  public var headTimestampMs: UInt32 { controlPoints.first?.timestampMs ?? 0 }
}
