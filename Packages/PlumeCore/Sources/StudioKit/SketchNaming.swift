// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// How sketches are named on disk (app-model-persistence-spec 4.1): "Untitled n" for a new sketch, collisions
// append " 2", " 3", names carry no path separators or leading dots and stay under 120 characters.

import Foundation

public enum SketchNaming {
  public static let maxLength = 120
  public static let untitledBase = "Untitled"

  /// The file name stem for a name the user typed: path separators and control characters become "-",
  /// leading dots and surrounding spaces go, and the result is cut to `maxLength`. An empty result is "Untitled".
  public static func sanitize(_ name: String) -> String {
    let forbidden: Set<Character> = ["/", ":", "\\", "\0"]
    var cleaned = String(name.map { ch -> Character in
      if forbidden.contains(ch) { return "-" }
      if ch.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return "-" }
      return ch
    })
    cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    while cleaned.hasPrefix(".") { cleaned.removeFirst() }
    cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.count > maxLength { cleaned = String(cleaned.prefix(maxLength)).trimmingCharacters(in: .whitespaces) }
    return cleaned.isEmpty ? untitledBase : cleaned
  }

  /// `base`, or "base 2", "base 3", ... : the first that is not in `existing`. Names compare ignoring case, like
  /// the file system the sketches live on.
  public static func unique(_ base: String, avoiding existing: Set<String>) -> String {
    let taken = Set(existing.map { $0.lowercased() })
    if !taken.contains(base.lowercased()) { return base }
    var n = 2
    while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
    return "\(base) \(n)"
  }

  /// "Untitled 1", "Untitled 2", ...: the lowest number not in use.
  public static func nextUntitled(avoiding existing: Set<String>) -> String {
    let taken = Set(existing.map { $0.lowercased() })
    var n = 1
    while taken.contains("\(untitledBase) \(n)".lowercased()) { n += 1 }
    return "\(untitledBase) \(n)"
  }
}
