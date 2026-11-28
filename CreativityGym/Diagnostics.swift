// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Help > Copy diagnostics: a short technical report on the pasteboard, for a bug report. Nothing is sent anywhere; the
// person pastes it into a message or TestFlight feedback. It holds the build, the system and device model, how hands
// and pinches are doing, the scene, brush and zoom state, and the autosave state. It holds no room geometry, hand
// positions, file names or anything you painted.

import Foundation
import os
import PlumeInput
import PlumeRender
import UIKit

extension AppDefaults {
  /// The Help toggle that shows the developer lines of the Studio status (pinch counters, tracking, frame counts).
  static let showDiagnosticsKey = "PlumeShowDiagnostics"
}

/// Plain values for the report, so its format is testable without a model or a headset.
struct DiagnosticsSnapshot: Equatable {
  var app = "Create Brush"
  var version = ""
  var build = ""
  var system = ""
  var device = ""
  var thermal = ""
  var memoryAvailableMB: Int?

  var spaceOpen = false
  var immersion = ""
  var scene = ""
  var brush = ""
  var strokes = 0

  var trigger = ""
  var paintingHand = ""
  var tracking = ""
  var leftTracked = false
  var rightTracked = false
  var pinchVerdict = ""
  var pinchesPainted = 0
  var pinchesBlocked = 0
  var pinchesBlockedByPalette = 0
  var pinchesBlockedByWindow = 0
  var pinchesWithoutSystemEvent = 0
  var pinchesFromCanvas = 0
  var confirmLagMs: Int?

  var frames: Int?
  var lastFrameMs: Double?
  var zoomScale = 1.0
  var zoomDepth = 0
  var nestRatio: Double?
  var levelsDrawn = 1
  var autoZoom = 0.0
  var autosave = ""
  var load = ""
}

enum DiagnosticsReport {
  static func text(_ s: DiagnosticsSnapshot) -> String {
    var lines: [String] = []
    lines.append("\(s.app) \(s.version) (\(s.build))")
    lines.append("System: \(s.system) · \(s.device) · thermal \(s.thermal)" + (s.memoryAvailableMB.map { " · \($0) MB free" } ?? ""))
    lines.append("Space: \(s.spaceOpen ? "open" : "closed") · \(s.immersion) · scene \(s.scene) · brush \(s.brush) · \(s.strokes) strokes")
    lines.append("Hands: left \(s.leftTracked ? "tracked" : "not seen"), right \(s.rightTracked ? "tracked" : "not seen") · \(s.tracking)")
    lines.append("Pinch: trigger \(s.trigger) · painting hand \(s.paintingHand) · now \(s.pinchVerdict)")
    var counts = "Pinches: \(s.pinchesPainted) painted · \(s.pinchesBlocked) went to UI (palette \(s.pinchesBlockedByPalette), window \(s.pinchesBlockedByWindow), no system event \(s.pinchesWithoutSystemEvent)) · \(s.pinchesFromCanvas) from the canvas"
    if let lag = s.confirmLagMs { counts += " · confirm lag \(lag) ms" }
    lines.append(counts)
    if let frames = s.frames {
      lines.append("Render: \(frames) frames" + (s.lastFrameMs.map { String(format: " · last frame %.1f ms", $0) } ?? ""))
    }
    var zoom = String(format: "Zoom: %.4g×, level %d", s.zoomScale, s.zoomDepth)
    if let ratio = s.nestRatio {
      zoom += String(format: " · nested, copy %.4g× the size, %d drawn", ratio, s.levelsDrawn)
      if s.autoZoom != 0 { zoom += String(format: " · auto %.2f levels/s", s.autoZoom) }
    } else {
      zoom += " · no nest"
    }
    lines.append(zoom)
    lines.append("Saving: \(s.autosave) · \(s.load)")
    return lines.joined(separator: "\n")
  }
}

extension AppModel {
  func diagnosticsSnapshot() -> DiagnosticsSnapshot {
    var d = DiagnosticsSnapshot()
    d.version = ReleaseInfo.version
    d.build = ReleaseInfo.build
    let os = ProcessInfo.processInfo
    d.system = "visionOS \(os.operatingSystemVersionString)"
    d.device = Self.deviceModel()
    d.thermal = Self.thermalName(os.thermalState)
    let free = os_proc_available_memory()
    d.memoryAvailableMB = free > 0 ? free / 1_048_576 : nil

    d.spaceOpen = spaceState == .open
    d.immersion = immersion.title
    d.scene = environments.selectedPreset?.displayName ?? "none"
    d.brush = brush?.displayName ?? "none"
    d.strokes = document.strokeCount

    let p = session.paintStatus
    d.trigger = paintTrigger == .handTracking ? "hand tracking only" : "system pinch"
    d.paintingHand = dominant == .right ? "right" : "left"
    d.tracking = session.trackingSummary
    d.leftTracked = p.leftTracked
    d.rightTracked = p.rightTracked
    d.pinchVerdict = String(describing: p.pinchVerdict)
    let c = p.uiCounters
    d.pinchesPainted = c.painted
    d.pinchesBlocked = c.blocked
    d.pinchesBlockedByPalette = c.blockedPalette
    d.pinchesBlockedByWindow = c.blockedWindow + c.blockedTrackingArea
    d.pinchesWithoutSystemEvent = c.blockedNoSystemPinch
    d.pinchesFromCanvas = c.layerPinches
    d.confirmLagMs = c.lastConfirmLag.map { Int($0 * 1000) }

    if let stats = session.engine?.stats {
      d.frames = stats.frames
      d.lastFrameMs = stats.lastFrameMilliseconds
    }
    let z = session.zoomStatus
    d.zoomScale = z.scale
    d.zoomDepth = z.depth
    d.nestRatio = z.nest?.ratio
    d.levelsDrawn = z.levelsDrawn
    d.autoZoom = z.autoPeriodsPerSecond

    switch autosave?.status {
    case .none: d.autosave = "off"
    case .some(.idle): d.autosave = "nothing to save"
    case .some(.saving): d.autosave = "saving"
    case .some(.saved(let date)): d.autosave = "saved \(Int(Date().timeIntervalSince(date))) s ago"
    case .some(.failed(let message)): d.autosave = "FAILED (\(message))"
    }
    switch loadState {
    case .idle: d.load = "no sketch loading"
    case .loading: d.load = "loading a sketch"
    case .loaded(_, let strokes, let vertices, let seconds, let skipped):
      d.load = "last open: \(strokes) strokes, \(vertices) vertices, \(String(format: "%.1f", seconds)) s, \(skipped) skipped"
    case .failed(let message): d.load = "last open FAILED (\(message))"
    }
    return d
  }

  /// Puts the report on the pasteboard and returns it.
  @discardableResult
  func copyDiagnostics() -> String {
    let text = DiagnosticsReport.text(diagnosticsSnapshot())
    UIPasteboard.general.string = text
    return text
  }

  private static func deviceModel() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
  }

  private static func thermalName(_ s: ProcessInfo.ThermalState) -> String {
    switch s {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "unknown"
    }
  }
}
