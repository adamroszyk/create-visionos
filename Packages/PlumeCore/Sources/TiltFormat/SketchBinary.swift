// Copyright 2026 100visionapps. Portions derived from Tilt Brush, Copyright 2020 Google LLC.
// Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
//
// data.sketch codec. Port of Assets/Scripts/Save/SketchWriter.cs (format comment :15-40,
// write :150-223, read :278-427) with the Open Brush extensions (Layer bit 4,
// ControlPointColors bit 16). Spec: docs/05-tilt-format-spec.md.

import Foundation

public struct SketchBinary: Equatable, Sendable {
  public static let sentinel: UInt32 = 0xC576_A5CD
  /// Tilt Brush and Open Brush both write 5. 6 is reserved and accepted on read.
  public static let writeVersion: Int32 = 5

  public var version: Int32 = writeVersion
  public var extraHeader = Data()
  public var strokes: [StrokeRecord] = []

  public init(strokes: [StrokeRecord] = []) { self.strokes = strokes }

  // MARK: Read

  /// Parses data.sketch. `brushGuids` (metadata BrushIndex) is only needed to backfill
  /// seeds for old files that don't store them.
  public static func read(_ data: Data, brushGuids: [UUID] = []) throws -> SketchBinary {
    var r = ByteReader(data)
    let sentinel = try r.u32()
    guard sentinel == Self.sentinel else { throw TiltError.badSketchSentinel(sentinel) }
    var out = SketchBinary()
    out.version = try r.i32()
    guard (5 ... 6).contains(out.version) else { throw TiltError.unsupportedSketchVersion(out.version) }
    _ = try r.i32()  // reserved
    let extraSize = Int(try r.u32())
    out.extraHeader = try r.bytes(extraSize)
    let n = Int(try r.i32())
    guard n >= 0, n <= r.remaining / 32 else { throw TiltError.corrupt("numStrokes \(n)") }
    out.strokes.reserveCapacity(n)

    for i in 0 ..< n {
      let brushIndex = try r.i32()
      let color = SIMD4<Float>(try r.f32(), try r.f32(), try r.f32(), try r.f32())
      let size = try r.f32()
      var s = StrokeRecord(brushIndex: brushIndex, color: color, brushSize: size, controlPoints: [])
      let strokeMask = try r.u32()
      let cpMask = try r.u32()
      s.sourceStrokeMask = strokeMask
      s.sourceControlPointMask = cpMask

      if strokeMask & StrokeExtension.seed.rawValue == 0 {
        let guid: UUID? = (brushIndex >= 0 && Int(brushIndex) < brushGuids.count) ? brushGuids[Int(brushIndex)] : nil
        s.seed = DotNetHash.backfillSeed(strokeIndex: Int32(truncatingIfNeeded: i),
                                         brushGuid: guid, color: color, brushSize: size)
        s.seedWasBackfilled = true
      }

      var bits = strokeMask
      while bits != 0 {
        let bit = bits & (0 &- bits)
        bits &= bits &- 1
        switch bit {
        case StrokeExtension.flags.rawValue: s.flags = StrokeFlags(rawValue: try r.u32())
        case StrokeExtension.scale.rawValue: s.brushScale = try r.f32()
        case StrokeExtension.group.rawValue: s.group = try r.u32()
        case StrokeExtension.seed.rawValue: s.seed = try r.i32()
        case StrokeExtension.layer.rawValue: s.layer = try r.u32()
        case StrokeExtension.controlPointColors.rawValue:
          let blob = try r.bytes(Int(try r.u32()))
          if let co = try? ColorOverride(parsing: blob) {
            s.colorOverride = co
          } else {
            s.unknownStrokeExtensions.append(.blob(bit: bit, data: blob))
          }
        default:
          if bit & 0xFFFF != 0 {
            s.unknownStrokeExtensions.append(.word(bit: bit, value: try r.u32()))
          } else {
            s.unknownStrokeExtensions.append(.blob(bit: bit, data: try r.bytes(Int(try r.u32()))))
          }
        }
      }

      let nCP = Int(try r.i32())
      let cpBytes = 4 * (7 + cpMask.nonzeroBitCount)
      guard nCP >= 0, nCP <= r.remaining / cpBytes else { throw TiltError.truncated(at: r.offset) }

      if cpMask == ControlPointExtension.standard.rawValue && isLittleEndianHost {
        s.controlPoints = try r.array(of: ControlPoint.self, count: nCP)
      } else {
        s.controlPoints.reserveCapacity(nCP)
        for _ in 0 ..< nCP {
          var cp = ControlPoint(position: .init(try r.f32(), try r.f32(), try r.f32()),
                                orientation: .init(ix: try r.f32(), iy: try r.f32(), iz: try r.f32(), r: try r.f32()))
          var b = cpMask
          while b != 0 {
            let bit = b & (0 &- b)
            b &= b &- 1
            switch bit {
            case ControlPointExtension.pressure.rawValue: cp.pressure = try r.f32()
            case ControlPointExtension.timestamp.rawValue: cp.timestampMs = try r.u32()
            default: s.unknownControlPointWords.append(try r.u32())
            }
          }
          s.controlPoints.append(cp)
        }
      }
      out.strokes.append(s)
    }
    return out
  }

  // MARK: Write

  public enum MaskPolicy: Sendable, Equatable {
    /// Writer checklist (spec section 1.8): Flags|Seed always, Scale if != 1, Group if != 0,
    /// Layer if requested, ControlPointColors if present; CP mask Pressure|Timestamp.
    case standard(includeLayers: Bool)
    /// Reproduce each stroke's original masks where known (lossless re-save of unedited
    /// strokes; backfilled seeds are not written if the source had none).
    case preserveSource
    /// Unedited strokes (sourceStrokeMask != nil) keep their masks; edited/new strokes use
    /// `.standard`. This is what saving a loaded sketch uses (app spec 2.5 step 6).
    case perStroke(includeLayers: Bool)
  }

  /// Serializes strokes. Unknown extensions are re-emitted in bit order.
  public func write(includeLayers: Bool = true) -> Data {
    write(policy: .standard(includeLayers: includeLayers))
  }

  public func write(policy: MaskPolicy) -> Data {
    let cpTotal = strokes.reduce(0) { $0 + $1.controlPoints.count }
    var w = ByteWriter(capacity: 24 + strokes.count * 64 + cpTotal * 36)
    w.u32(Self.sentinel)
    w.i32(version)
    w.i32(0)
    w.u32(UInt32(extraHeader.count))
    w.bytes(extraHeader)
    w.i32(Int32(strokes.count))

    for s in strokes {
      w.i32(s.brushIndex)
      w.f32(s.color.x); w.f32(s.color.y); w.f32(s.color.z); w.f32(s.color.w)
      w.f32(s.brushSize)

      var raw: UInt32
      var preserve = false
      if case .preserveSource = policy { preserve = true }
      if case .perStroke = policy { preserve = true }
      if preserve, let src = s.sourceStrokeMask {
        raw = src
      } else {
        var includeLayers = false
        if case .standard(let l) = policy { includeLayers = l }
        if case .perStroke(let l) = policy { includeLayers = l }
        var mask: StrokeExtension = [.flags, .seed]
        if s.brushScale != 1 { mask.insert(.scale) }
        if s.group != 0 { mask.insert(.group) }
        if includeLayers { mask.insert(.layer) }
        if s.colorOverride != nil { mask.insert(.controlPointColors) }
        raw = mask.rawValue
        for u in s.unknownStrokeExtensions { raw |= u.bit }
      }

      let unknownCPBits = (s.sourceControlPointMask ?? 0) & ~ControlPointExtension.standard.rawValue
      let keepUnknownCP = unknownCPBits != 0
        && s.unknownControlPointWords.count == s.controlPoints.count * unknownCPBits.nonzeroBitCount
      let cpMask = ControlPointExtension.standard.rawValue | (keepUnknownCP ? unknownCPBits : 0)

      w.u32(raw)
      w.u32(cpMask)

      var bits = raw
      while bits != 0 {
        let bit = bits & (0 &- bits)
        bits &= bits &- 1
        switch bit {
        case StrokeExtension.flags.rawValue: w.u32(s.flags.rawValue)
        case StrokeExtension.scale.rawValue: w.f32(s.brushScale)
        case StrokeExtension.group.rawValue: w.u32(s.group)
        case StrokeExtension.seed.rawValue: w.i32(s.seed)
        case StrokeExtension.layer.rawValue: w.u32(s.layer)
        case StrokeExtension.controlPointColors.rawValue:
          let blob = s.colorOverride?.encoded() ?? Data()
          w.u32(UInt32(blob.count))
          w.bytes(blob)
        default:
          for u in s.unknownStrokeExtensions where u.bit == bit {
            switch u {
            case .word(_, let v): w.u32(v)
            case .blob(_, let d): w.u32(UInt32(d.count)); w.bytes(d)
            }
          }
        }
      }

      w.i32(Int32(s.controlPoints.count))
      if !keepUnknownCP && isLittleEndianHost {
        w.array(s.controlPoints)
      } else {
        let per = keepUnknownCP ? unknownCPBits.nonzeroBitCount : 0
        for (i, cp) in s.controlPoints.enumerated() {
          w.f32(cp.px); w.f32(cp.py); w.f32(cp.pz)
          w.f32(cp.qx); w.f32(cp.qy); w.f32(cp.qz); w.f32(cp.qw)
          w.f32(cp.pressure)
          w.u32(cp.timestampMs)
          for k in 0 ..< per { w.u32(s.unknownControlPointWords[i * per + k]) }
        }
      }
    }
    return w.data
  }
}

let isLittleEndianHost: Bool = 1.littleEndian == 1
