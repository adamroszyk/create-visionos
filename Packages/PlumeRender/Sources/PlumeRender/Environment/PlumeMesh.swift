// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// `.plumemesh`: one baked Tilt Brush environment (renderer-spec 6.2). Written by
// Tools/import_content.py, which documents the byte layout; this is the reader.
//
//   "PLMS" | u32 version (1) | u32 jsonLength | u32 vertexCount | u32 indexCount | u32 0
//   json, space padded to a multiple of 16 | vertexCount x 44 bytes | indexCount x u32
//
// Vertices (`PLEnvVertex`): f32 position[3], f32 normal[3], f32 uv0[2], f32 uv1[2], u8 color[4].
// Positions and normals are in TB room space (Unity left-handed, 1 unit = 10 cm) with the prefab
// transforms already applied; triangles keep Unity's winding (clockwise from the front).

import Foundation

public enum PlumeMeshError: Error, CustomStringConvertible {
  case notAPlumeMesh
  case unsupportedVersion(UInt32)
  case truncated
  case badIndex(Int)

  public var description: String {
    switch self {
    case .notAPlumeMesh: return "not a .plumemesh file"
    case .unsupportedVersion(let v): return "unsupported .plumemesh version \(v)"
    case .truncated: return ".plumemesh file is truncated"
    case .badIndex(let i): return ".plumemesh index \(i) is out of range"
    }
  }
}

public struct PlumeMesh: Sendable {
  public static let vertexStride = 44

  /// What a submesh looks like (a Unity material reduced to what `fs_env` uses).
  public struct Material: Codable, Sendable, Equatable {
    public var name: String?
    public var shader: String?
    /// `diffuse`, `diffuseLightmap` (baked light multiplied in through uv1), `black` (flat colour, no light) or
    /// `emissive` (unlit, in `color`: the sun).
    public var kind: String
    /// `_Color` (u_BaseColorFactor).
    public var color: [Float]
    /// Path relative to the environment root ("Textures/stockman_woman_b.jpg").
    public var baseColorTex: String?
    public var lightMapTex: String?
    /// `_MainTex` scale (xy) and offset (zw): glTF `u_UvAdjust`.
    public var uvAdjust: [Float]?
    public var specColor: [Float]?
    public var gloss: Float?
  }

  public struct Submesh: Codable, Sendable, Equatable {
    public var name: String
    public var mesh: String?
    public var firstIndex: Int
    public var indexCount: Int
    /// `prop`: stands in the room over passthrough too. `stage`: part of the full environment only.
    public var scope: String
    /// `any`, `high` (only while the head is inside the environment bounds) or `low` (outside; not exported).
    public var lod: String
    public var material: Material
    public var isProp: Bool { scope == "prop" }
  }

  /// A Unity ParticleSystem reduced to a closed-form recipe (the renderer keeps no simulation state).
  public struct ParticleSystem: Codable, Sendable, Equatable {
    public var name: String
    public var lod: String
    /// `dust` (bokeh motes, `ParticleDustBokeh`) or `additive` (snow, stars: legacy `Particles/Additive`).
    public var kind: String
    /// Emitter centre (TB room, decimetres).
    public var position: [Float]
    /// `box`, `sphere` (volume) or `sphereShell`.
    public var shape: String
    /// The box's size along the world axes, and the sphere's radius (decimetres).
    public var boxSize: [Float]
    public var radius: Float
    public var lifetime: Float
    public var rate: Float
    public var maxParticles: Int
    /// Steady-state number of particles: `min(maxParticles, rate * lifetime)`.
    public var count: Int
    /// Start size range in decimetres (random between the two) and the size over lifetime keys, [time, value].
    public var sizeMin: Float
    public var sizeMax: Float
    public var sizeCurve: [[Float]]?
    /// Start colour, random between the two.
    public var colorA: [Float]
    public var colorB: [Float]
    /// Drift along `direction` in decimetres per second (dust).
    public var speed: Float
    public var direction: [Float]
    /// Terminal fall speed (decimetres per second), sideways sway amplitude (decimetres) and its period.
    public var fall: Float
    public var sway: Float
    public var swayPeriod: Float
    /// Random start roll (radians, +-) and spin (radians per second, +-).
    public var rollStart: Float
    public var spin: Float
    public var tint: [Float]?
    public var bokehDistance: Float?
    public var texture: String?
  }

  public struct Bounds: Codable, Sendable, Equatable {
    public var min: [Float]
    public var max: [Float]
  }

  /// A soft contact shadow for props that stand on the floor (drawn over passthrough only).
  public struct Shadow: Codable, Sendable, Equatable {
    /// Centre on the floor (TB room x, z) and radius in decimetres; peak opacity.
    public var center: [Float]
    public var radius: Float
    public var opacity: Float
  }

  struct Header: Codable {
    var name: String
    var bounds: Bounds
    var submeshes: [Submesh]
    var particles: [ParticleSystem]?
    var shadow: Shadow?
  }

  public let name: String
  public let bounds: Bounds
  public let submeshes: [Submesh]
  public let particles: [ParticleSystem]
  public let shadow: Shadow?
  public let vertexCount: Int
  public let indexCount: Int
  /// `vertexCount * 44` bytes.
  public let vertexData: Data
  /// `indexCount * 4` bytes (u32).
  public let indexData: Data

  /// Every triangle of a submesh set, for tests and CPU-side bounds queries.
  public var triangleCount: Int { indexCount / 3 }
  public var propSubmeshes: [Submesh] { submeshes.filter(\.isProp) }

  public static func load(url: URL) throws -> PlumeMesh {
    try parse(Data(contentsOf: url, options: .mappedIfSafe))
  }

  public static func parse(_ data: Data) throws -> PlumeMesh {
    guard data.count >= 24 else { throw PlumeMeshError.truncated }
    func u32(_ offset: Int) -> UInt32 {
      data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }
    guard data.prefix(4) == Data("PLMS".utf8) else { throw PlumeMeshError.notAPlumeMesh }
    let version = u32(4)
    guard version == 1 else { throw PlumeMeshError.unsupportedVersion(version) }
    let jsonLength = Int(u32(8)), vertexCount = Int(u32(12)), indexCount = Int(u32(16))
    let jsonStart = 24
    let vertexStart = jsonStart + jsonLength
    let indexStart = vertexStart + vertexCount * vertexStride
    guard data.count >= indexStart + indexCount * 4 else { throw PlumeMeshError.truncated }

    let header = try JSONDecoder().decode(Header.self, from: data.subdata(in: jsonStart ..< vertexStart))
    for s in header.submeshes where s.firstIndex < 0 || s.firstIndex + s.indexCount > indexCount {
      throw PlumeMeshError.badIndex(s.firstIndex + s.indexCount)
    }
    let indices = data.subdata(in: indexStart ..< indexStart + indexCount * 4)
    let maxIndex = indices.withUnsafeBytes { raw -> Int in
      raw.bindMemory(to: UInt32.self).reduce(0) { max($0, Int($1)) }
    }
    if indexCount > 0, maxIndex >= vertexCount { throw PlumeMeshError.badIndex(maxIndex) }
    return PlumeMesh(name: header.name, bounds: header.bounds, submeshes: header.submeshes,
                     particles: header.particles ?? [], shadow: header.shadow, vertexCount: vertexCount, indexCount: indexCount,
                     vertexData: data.subdata(in: vertexStart ..< indexStart), indexData: indices)
  }
}
