// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Device, queue and shader library. `makeDefaultLibrary(bundle:)` finds the metallib that Xcode
// builds from Shaders/*.metal. Command-line SwiftPM does not compile Metal, so there is a
// development-only fallback that compiles the bundled sources at runtime (renderer-spec 2.2).

import Foundation
import Metal

public enum RenderError: Error, CustomStringConvertible {
  case noDevice
  case noQueue
  case libraryUnavailable(String)
  case pipeline(String)

  public var description: String {
    switch self {
    case .noDevice: return "no Metal device"
    case .noQueue: return "could not create a Metal command queue"
    case .libraryUnavailable(let s): return "shader library unavailable: \(s)"
    case .pipeline(let s): return "pipeline error: \(s)"
    }
  }
}

public final class RenderDevice: @unchecked Sendable {
  public let device: MTLDevice
  public let queue: MTLCommandQueue
  public let library: MTLLibrary
  /// True when the library came from runtime source compilation (command-line builds).
  public let libraryFromSource: Bool
  /// Folder that brush texture paths ("<Brush>-<guid>/MainTex.png") are relative to, injected by
  /// the host: the app passes `Bundle.main.resourceURL/Brushes`, the CLI the repo's
  /// `Resources/Brushes`. nil lets `RenderEngine` look for a default (`TextureLibrary.defaultRoot`).
  public let textureRoot: URL?

  public init(device: MTLDevice? = nil, textureRoot: URL? = nil) throws {
    guard let dev = device ?? MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
    guard let q = dev.makeCommandQueue() else { throw RenderError.noQueue }
    self.device = dev
    self.queue = q
    self.textureRoot = textureRoot
    q.label = "Plume.RenderQueue"
    if let lib = try? dev.makeDefaultLibrary(bundle: Bundle.module),
       lib.functionNames.contains("vs_brush") {
      library = lib
      libraryFromSource = false
    } else {
      library = try Self.compileFromSource(device: dev)
      libraryFromSource = true
    }
  }

  /// Concatenates the bundled .metal sources, inlining the shared header once.
  static func compileFromSource(device: MTLDevice) throws -> MTLLibrary {
    guard let headerURL = Self.headerURL() else {
      throw RenderError.libraryUnavailable("no metallib in the bundle and PlumeShaderTypes.h not found for runtime compile")
    }
    let urls = Bundle.module.urls(forResourcesWithExtension: "metal", subdirectory: nil) ?? []
    return try compile(device: device, header: headerURL, sources: urls)
  }

  /// Builds one library from `sources` (sorted by name), with PlumeShaderTypes.h inlined once.
  /// Every other `#include "X.h"` is replaced by the header's text the first time it is met (looked up
  /// next to the including file, `#pragma once` removed), later ones are dropped, so the shared
  /// `PlumeBrushCommon.h` appears exactly once in the single translation unit. A .metal file must not
  /// rely on a helper defined in another .metal file.
  static func compile(device: MTLDevice, header headerURL: URL, sources: [URL]) throws -> MTLLibrary {
    guard let header = try? String(contentsOf: headerURL, encoding: .utf8) else {
      throw RenderError.libraryUnavailable("cannot read \(headerURL.path)")
    }
    let urls = sources.sorted { $0.lastPathComponent < $1.lastPathComponent }
    guard !urls.isEmpty else { throw RenderError.libraryUnavailable("no .metal sources in the bundle") }
    var source = "// runtime-compiled (development fallback)\n" + header + "\n"
    var inlined: Set<String> = [headerURL.lastPathComponent]
    for u in urls {
      let text = try String(contentsOf: u, encoding: .utf8)
      source += "\n// ---- \(u.lastPathComponent)\n" + expandIncludes(text, directory: u.deletingLastPathComponent(), inlined: &inlined) + "\n"
    }
    do {
      return try device.makeLibrary(source: source, options: nil)
    } catch {
      throw RenderError.libraryUnavailable("runtime compile failed: \(error)")
    }
  }

  /// Source preprocessing for the runtime-compile fallback (see `compile`).
  static func expandIncludes(_ text: String, directory: URL, inlined: inout Set<String>) -> String {
    var out: [Substring] = []
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed == "#pragma once" { continue }
      guard trimmed.hasPrefix("#include \"") else { out.append(line); continue }
      let path = trimmed.dropFirst("#include \"".count).prefix { $0 != "\"" }
      let name = (path as NSString).lastPathComponent
      guard name.hasSuffix(".h"), !inlined.contains(name) else { continue }
      inlined.insert(name)
      let url = directory.appendingPathComponent(String(path)).standardizedFileURL
      if let header = try? String(contentsOf: url, encoding: .utf8) {
        out.append(Substring("// ---- inlined \(name)\n" + expandIncludes(header, directory: url.deletingLastPathComponent(), inlined: &inlined)))
      }
    }
    return out.joined(separator: "\n")
  }

  /// PlumeShaderTypes.h next to this source file (works from a source checkout only).
  private static func headerURL() -> URL? {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 3 { url.deleteLastPathComponent() }   // .../Sources (this file is Sources/PlumeRender/Core/RenderDevice.swift)
    let h = url.appendingPathComponent("PlumeShaderTypes/include/PlumeShaderTypes.h")
    return FileManager.default.fileExists(atPath: h.path) ? h : nil
  }
}
