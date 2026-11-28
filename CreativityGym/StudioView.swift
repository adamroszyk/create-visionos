// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The main window (app-model-persistence-spec APP-06/08; layout in docs/ui-restructure-plan.md). Before you paint it
// is three tabs: Home (the way in), Sketchbook (your sketches and the samples as dioramas) and Settings. Once the
// painting space is open it shrinks to the session bar (Studio/SessionBar.swift), because painting happens on the
// hand palette; the bar folds open a Tools, Sketchbook or Settings panel when you need one.

import BrushKit
import PlumeInput
import PlumeRender
import PlumeUI
import SwiftUI

struct StudioView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.openImmersiveSpace) private var openImmersiveSpace
  @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var openError: String?

  /// Window sizes: the tabs, the bar alone, and the bar with a panel open. The window follows its content
  /// (`.windowResizability(.contentSize)` in PlumeApp), so switching modes resizes it.
  static let tabsSize = CGSize(width: 1040, height: 720)
  static let barWidth: CGFloat = 900

  var body: some View {
    @Bindable var model = model
    Group {
      if model.spaceState == .open {
        SessionBarView(leave: { await toggleSpace() })
          .frame(width: model.sessionPanel == nil ? Self.barWidth : Self.tabsSize.width)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        TabView(selection: $model.studioTab) {
          HomeView(enterSpace: { if model.spaceState == .closed { await toggleSpace() } }, openError: openError)
            .tabItem { Label("Home", systemImage: "house") }
            .tag(StudioTab.home)
          SketchbookView()
            .tabItem { Label("Sketchbook", systemImage: "square.grid.2x2") }
            .tag(StudioTab.sketchbook)
          SettingsView()
            .tabItem { Label("Settings", systemImage: "gearshape") }
            .tag(StudioTab.settings)
        }
        .frame(width: Self.tabsSize.width, height: Self.tabsSize.height)
      }
    }
    // One look for every card, and the window wears the colour you are painting with.
    .groupBoxStyle(PlumeCardStyle())
    .tint(StudioAccent.color(forBrush: model.color))
    .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: model.color)
    .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.spaceState)
    .onChange(of: model.dominant) { _, _ in model.applyPaintSettings() }
    .onChange(of: model.paintingEnabled) { _, _ in model.applyPaintSettings() }
    .onChange(of: model.paintTrigger) { _, _ in
      UserDefaults.standard.set(model.paintTrigger == .handTracking ? "hand" : "system", forKey: PaletteDefaults.paintTriggerKey)
      model.applyPaintSettings()
    }
    .onChange(of: model.paletteEnabled) { _, _ in
      UserDefaults.standard.set(model.paletteEnabled, forKey: PaletteDefaults.paletteKey)
      model.publishPalette()
    }
    // Opening a sketch from the Sketchbook tab takes you back Home, to the way in.
    .onChange(of: model.loadState) { _, state in
      if case .loaded = state, model.spaceState == .closed, model.studioTab == .sketchbook { model.studioTab = .home }
    }
    // Every pinch the system routes to this window is reported to the canvas side as "not a stroke": the pinch that
    // clicks a button here must never also paint (ADR 0012).
    .simultaneousGesture(SpatialEventGesture()
      .onChanged { model.noteWindowPinches($0) }
      .onEnded { model.noteWindowPinches($0) })
    .task { await launchArguments() }
  }

  // MARK: Actions

  private func toggleSpace() async {
    openError = nil
    if model.spaceState == .open {
      model.spaceState = .inTransition
      await dismissImmersiveSpace()
      return
    }
    model.spaceState = .inTransition
    model.sessionPanel = nil
    model.immersionStyle = model.immersion.style
    model.applyPaintSettings()
    switch await openImmersiveSpace(id: AppModel.immersiveSpaceID) {
    case .opened:
      // The render session reports .open as soon as the frame loop starts; do not stay stuck in
      // "transition" if that report is late.
      if model.spaceState == .inTransition {
        try? await Task.sleep(for: .seconds(2))
        if model.spaceState == .inTransition { model.spaceState = .open }
      }
    case .userCancelled:
      model.spaceState = .closed
    case .error:
      model.spaceState = .closed
      openError = String(localized: "Could not open the space.")
    @unknown default:
      model.spaceState = .closed
    }
  }

  /// Launch arguments for automated runs (simulator and device):
  ///   -PlumeSketch <name> -PlumeImmersion mixed|full -PlumeAutoEnter YES -PlumeBrush <name>
  ///   -PlumeEnvironment <name> (DressForm, Pedestal, Standard, ...)
  ///   -PlumeOpenSketchbook YES (opens the Sketchbook tab)
  ///   -PlumeTab home|sketchbook|settings (the tab shown at launch)
  ///   -PlumePanel tools|sketchbook|settings (the panel open under the session bar once painting)
  ///   -PlumeExperimentalBrushes YES (the experimental picker; -PlumeBrush also turns it on for an experimental brush)
  private func launchArguments() async {
    let d = UserDefaults.standard
    if let raw = d.string(forKey: "PlumeImmersion"), let c = ImmersionChoice(rawValue: raw) { model.immersion = c }
    model.setImmersion(model.immersion)
    // A new canvas resets brush, size and colour to the Tilt Brush defaults, so choose the brush after it. A normal
    // launch reopens the sketch the last session ended on instead (scripted launches never do).
    var restored = false
    if !AppModel.isAutomatedRun { restored = await model.restoreLastSketch() }
    if !restored { model.newCanvas() }
    if let name = d.string(forKey: "PlumeEnvironment") { model.environments.choose(named: name) }
    if let name = d.string(forKey: "PlumeBrush") {
      func matches(_ b: BrushDescriptor) -> Bool { b.name == name || b.displayName == name }
      // A brush that only the experimental list has turns the (unsaved) experimental mode on.
      if !model.brushes.contains(where: matches), model.catalog.experimentalPickerBrushes.contains(where: matches) {
        model.setExperimentalBrushes(true, persist: false)
      }
      if let b = model.brushes.first(where: matches) {
        model.selectBrush(b.guid)
        model.picker.showPage(containing: b.guid)
      }
    }
    model.applyPaintSettings()
    if let name = d.string(forKey: "PlumeSketch"), let s = model.sketches.first(where: { $0.name == name }) {
      model.select(s)
    }
    if let raw = d.string(forKey: "PlumeTab"), let tab = StudioTab(rawValue: raw) { model.studioTab = tab }
    // -PlumeOpenSketchbook YES opens the Sketchbook tab at launch (screenshots, demos).
    if d.bool(forKey: "PlumeOpenSketchbook") { model.studioTab = .sketchbook }
    if d.bool(forKey: "PlumeAutoEnter") {
      while case .loading = model.loadState { try? await Task.sleep(for: .milliseconds(100)) }
      if model.spaceState == .closed { await toggleSpace() }
      if let raw = d.string(forKey: "PlumePanel"), let panel = SessionPanel(rawValue: raw) { model.sessionPanel = panel }
      await zoomLaunchArguments(d)
    }
  }

  /// Scripted zoom for simulator runs and screenshots, once the space is open and the sketch has streamed in:
  ///   -PlumeZoom <factor> (zoom in about the middle of the painting)
  ///   -PlumeNest YES (then "Nest here"), -PlumeAutoZoom <levels per second> (needs -PlumeNest)
  private func zoomLaunchArguments(_ d: UserDefaults) async {
    guard let factor = d.object(forKey: "PlumeZoom") as? Double ?? Double(d.string(forKey: "PlumeZoom") ?? "") else { return }
    for _ in 0 ..< 100 where model.session.engine?.stats.placed != true { try? await Task.sleep(for: .milliseconds(100)) }
    try? await Task.sleep(for: .seconds(2))
    model.session.zoom(.zoom(factor: factor, pivot: .content))
    guard d.bool(forKey: "PlumeNest") else { return }
    try? await Task.sleep(for: .milliseconds(300))
    model.session.zoom(.nestHere)
    if let rate = d.object(forKey: "PlumeAutoZoom") as? Double ?? Double(d.string(forKey: "PlumeAutoZoom") ?? "") {
      try? await Task.sleep(for: .milliseconds(300))
      model.session.zoom(.setAutoZoom(periodsPerSecond: rate))
    }
  }
}
