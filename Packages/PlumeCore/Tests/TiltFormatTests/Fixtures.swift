import Foundation

/// Locates shared fixtures in Packages/PlumeCore/Fixtures relative to this source file.
enum Fixtures {
  static let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // TiltFormatTests
    .deletingLastPathComponent()   // Tests
    .deletingLastPathComponent()   // PlumeCore
    .appendingPathComponent("Fixtures")

  static func tiltBrush(_ name: String) -> URL { root.appendingPathComponent("TiltBrush/\(name)") }

  static var perfTestSketches: [URL] {
    let dir = root.appendingPathComponent("TiltBrush/PerfTest")
    return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
      .filter { $0.pathExtension == "tilt" }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  struct Golden: Decodable {
    let file: String
    let zipPrefixDelta: Int
    let entries: [String]
    let sketchVersion: Int
    let sketchBytes: Int
    let sketchSha1: String
    let numStrokes: Int
    let totalControlPoints: Int
    let firstTimestamp: UInt32?
    let lastTimestamp: UInt32?
    let brushIndex: [String]?
    let environment: String?
    let schemaVersion: Int?
  }

  static let goldens: [String: Golden] = {
    let data = try! Data(contentsOf: root.appendingPathComponent("TiltBrush/goldens.json"))
    let list = try! JSONDecoder().decode([Golden].self, from: data)
    return Dictionary(uniqueKeysWithValues: list.map { ($0.file, $0) })
  }()
}
