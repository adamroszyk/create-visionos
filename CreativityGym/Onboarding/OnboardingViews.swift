// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The onboarding cards (state machine: OnboardingFlow.swift, the host that feeds them: OnboardingHost.swift). They sit
// pinned under the Studio window's header, so they stay in view while you try each step in the space. The cards take
// plain values, never the app model, so they also render on their own (previews, tests, the headless gallery). Everything animated honours Reduce Motion (a still
// frame), every control has an accessibility label, and nothing here uses a third-party name or logo.

import SwiftUI

// MARK: - Cards

private struct CardChrome<Content: View>: View {
  var tint: Color = .accentColor
  @ViewBuilder var content: Content

  var body: some View {
    content
      .padding(20)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
      .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(tint.opacity(0.35), lineWidth: 1))
  }
}

struct WelcomeCard: View {
  let flow: OnboardingFlow
  let animated: Bool
  let start: () -> Void

  var body: some View {
    CardChrome(tint: .pink) {
      VStack(alignment: .leading, spacing: 16) {
        ZStack(alignment: .bottomLeading) {
          PlumeRibbons(animated: animated)
          LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
          VStack(alignment: .leading, spacing: 2) {
            Text(flow.isReturning ? "New in Create Brush" : "Welcome to Create Brush")
              .font(.title.weight(.bold))
              .accessibilityAddTraits(.isHeader)
            Text("Paint with light in your room.")
              .font(.headline)
              .foregroundStyle(.white.opacity(0.85))
          }
          .padding(18)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)

        Text(flow.isReturning
             ? "A few things are new since you last looked. It takes under a minute, and you can skip it."
             : "Your hands are the brush. A one-minute tour shows you how, and you can skip it at any point.")
          .font(.callout)
          .foregroundStyle(.secondary)

        HStack(spacing: 12) {
          Button(action: start) { Label("Start painting", systemImage: "wand.and.stars") }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityHint("Starts the short tour")
          Button("Skip") { flow.skipAll() }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityHint("Goes straight to the studio. You can replay the tour from Help")
        }
      }
    }
  }
}

struct PermissionPrimerCard: View {
  let flow: OnboardingFlow
  let proceed: () -> Void

  var body: some View {
    CardChrome(tint: .cyan) {
      VStack(alignment: .leading, spacing: 14) {
        Text("Before we step in")
          .font(.title2.weight(.bold))
          .accessibilityAddTraits(.isHeader)
        Text("Create Brush will ask for two permissions the first time you enter. Here is what they are for.")
          .font(.callout)
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 12) {
          PrimerRow(symbol: "hand.pinch.fill", tint: .pink, title: "Hand tracking",
                    text: "Your hands are the brush: a pinch paints, a raised hand opens the palette.")
          PrimerRow(symbol: "cube.transparent.fill", tint: .cyan, title: "Room sensing",
                    text: "Finds your floor so scenes stand on it, and keeps your painting where you left it.")
          PrimerRow(symbol: "lock.shield.fill", tint: .green, title: "Private",
                    text: "Nothing leaves your device. No accounts, no tracking.")
        }
        HStack(spacing: 12) {
          Button(action: proceed) { Label("Continue", systemImage: "arrow.right.circle.fill") }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
          Button("Skip tutorial") { flow.skipAll() }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
      }
    }
  }
}

private struct PrimerRow: View {
  let symbol: String
  let tint: Color
  let title: LocalizedStringKey
  let text: LocalizedStringKey

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      Image(systemName: symbol)
        .font(.title2)
        .foregroundStyle(tint)
        .frame(width: 36)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(text).font(.footnote).foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

struct TutorialCard: View {
  let flow: OnboardingFlow
  let step: OnboardingStep
  let index: Int
  let count: Int
  let animated: Bool
  /// "left" for a right-handed painter: the hand that opens the palette.
  let otherHand: String
  let spaceOpen: Bool
  let inTransition: Bool
  let trackingDenied: Bool
  let enterSpace: () -> Void
  let openSettings: () -> Void

  private var needsSpace: Bool { step != .scene }

  var body: some View {
    CardChrome(tint: step.tint) {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text("Step \(index + 1) of \(count)")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
          Spacer()
          ProgressDots(index: index, count: count, tint: step.tint)
        }
        .accessibilityElement(children: .combine)

        HStack(alignment: .top, spacing: 16) {
          StepIllustration(step: step, animated: animated && !flow.stepDone)
            .frame(width: 150, height: 120)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 18))
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 6) {
            Text(step.title)
              .font(.title3.weight(.bold))
              .accessibilityAddTraits(.isHeader)
            Text(step.instruction(dominant: otherHand))
              .font(.callout)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        if flow.stepDone {
          DoneBanner(step: step, animated: animated)
        } else if needsSpace && !spaceOpen {
          HStack {
            Button(action: enterSpace) { Label("Enter your space", systemImage: "visionpro") }
              .buttonStyle(.borderedProminent)
              .disabled(inTransition)
            Text("Step into the room to try it.").font(.footnote).foregroundStyle(.secondary)
          }
        } else {
          Label(step.waiting, systemImage: "ellipsis")
            .font(.footnote.weight(.medium))
            .foregroundStyle(step.tint)
            .symbolEffect(.pulse, isActive: animated)
        }

        if trackingDenied {
          HStack(alignment: .firstTextBaseline) {
            Text("Hand tracking was not allowed, so Create Brush cannot see your hands.")
              .font(.footnote).foregroundStyle(.red)
            Button("Open Settings", action: openSettings)
              .buttonStyle(.bordered)
          }
        }

        HStack(spacing: 12) {
          Button(index + 1 < count ? "Skip step" : "Finish") { flow.advance() }
            .buttonStyle(.bordered)
          Button("Skip tutorial") { flow.skipAll() }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
      }
    }
  }
}

private struct DoneBanner: View {
  let step: OnboardingStep
  let animated: Bool

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "checkmark.circle.fill")
        .font(.title)
        .foregroundStyle(.green)
        .symbolEffect(.bounce, value: animated)
      Text(step.celebration).font(.headline)
      Spacer()
    }
    .padding(12)
    .background(
      ZStack {
        RoundedRectangle(cornerRadius: 16).fill(Color.green.opacity(0.16))
        SparkleBurst(animated: animated)
      }
    )
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
    .task { AccessibilityNotification.Announcement(step.celebration).post() }
  }
}

struct FinishedCard: View {
  let flow: OnboardingFlow
  let animated: Bool

  var body: some View {
    CardChrome(tint: .green) {
      VStack(alignment: .leading, spacing: 14) {
        ZStack(alignment: .bottomLeading) {
          PlumeRibbons(animated: animated)
          SparkleBurst(animated: animated, repeating: true)
          VStack(alignment: .leading, spacing: 2) {
            Text("You're ready").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text("Go paint something.").font(.headline).foregroundStyle(.white.opacity(0.85))
          }
          .padding(18)
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        Text("Change brush, colour and size in the Studio window or on the palette. Replay this tour any time from Help.")
          .font(.callout)
          .foregroundStyle(.secondary)
        Button { flow.finish() } label: { Label("Start painting", systemImage: "paintbrush.pointed.fill") }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
      }
    }
  }
}

private struct ProgressDots: View {
  let index: Int
  let count: Int
  let tint: Color

  var body: some View {
    HStack(spacing: 6) {
      ForEach(0 ..< count, id: \.self) { i in
        Capsule()
          .fill(i <= index ? tint : Color.white.opacity(0.2))
          .frame(width: i == index ? 26 : 10, height: 8)
      }
    }
    .accessibilityHidden(true)
  }
}

// MARK: - Step colour (the wording is in OnboardingCopy.swift)

extension OnboardingStep {
  var tint: Color {
    switch self {
    case .paint: .pink
    case .build: .orange
    case .palette: .purple
    case .scene: .cyan
    }
  }
}

// MARK: - Animated art

/// Glowing ribbons that drift like brush strokes: the Welcome and finish hero. Additive blending on a dark
/// ground, a soft blurred layer under a thin bright core, as Light brush strokes look.
private struct PlumeRibbons: View {
  let animated: Bool

  private static let hues: [(Color, Color)] = [
    (Color(red: 1.00, green: 0.35, blue: 0.75), Color(red: 0.65, green: 0.40, blue: 1.00)),
    (Color(red: 0.45, green: 0.45, blue: 1.00), Color(red: 0.25, green: 0.85, blue: 1.00)),
    (Color(red: 1.00, green: 0.65, blue: 0.35), Color(red: 1.00, green: 0.35, blue: 0.60)),
    (Color(red: 0.30, green: 0.95, blue: 0.80), Color(red: 0.40, green: 0.60, blue: 1.00)),
    (Color(red: 0.85, green: 0.40, blue: 1.00), Color(red: 1.00, green: 0.55, blue: 0.80)),
  ]

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { timeline in
      Canvas { context, size in
        let t = animated ? timeline.date.timeIntervalSinceReferenceDate : 4.0
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [Color(red: 0.05, green: 0.04, blue: 0.12), Color(red: 0.10, green: 0.05, blue: 0.20)]),
                                           startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
        for (i, colors) in Self.hues.enumerated() {
          let path = ribbon(index: i, time: t, size: size)
          let gradient = Gradient(colors: [colors.0, colors.1])
          let shading = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
          context.drawLayer { layer in
            layer.blendMode = .plusLighter
            layer.addFilter(.blur(radius: 14))
            layer.stroke(path, with: shading, style: StrokeStyle(lineWidth: 16, lineCap: .round))
          }
          context.drawLayer { layer in
            layer.blendMode = .plusLighter
            layer.stroke(path, with: shading, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
          }
        }
      }
    }
    .accessibilityHidden(true)
  }

  /// One flowing ribbon: two summed sines across the width, slowly drifting.
  private func ribbon(index i: Int, time t: Double, size: CGSize) -> Path {
    var path = Path()
    let fi = Double(i)
    let baseY = size.height * (0.22 + 0.14 * fi)
    let amp = size.height * (0.16 + 0.03 * Double(i % 3))
    let speed = 0.35 + 0.08 * fi
    let steps = 48
    for s in 0 ... steps {
      let u = Double(s) / Double(steps)
      let x = size.width * (-0.05 + 1.1 * u)
      let wave = sin(u * 5.2 + t * speed + fi * 1.3) * 0.65 + sin(u * 9.1 - t * speed * 0.7 + fi) * 0.35
      let y = baseY + amp * wave * (0.55 + 0.45 * sin(u * .pi))
      if s == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    return path
  }
}

/// A short burst of sparkles when a step is completed (or a slow loop on the finish card).
private struct SparkleBurst: View {
  let animated: Bool
  var repeating = false
  @State private var start = Date()

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { timeline in
      Canvas { context, size in
        guard animated else { return }
        let elapsed = timeline.date.timeIntervalSince(start)
        let loop = repeating ? elapsed.truncatingRemainder(dividingBy: 2.4) : elapsed
        guard loop < 1.4 else { return }
        let progress = loop / 1.4
        let center = CGPoint(x: repeating ? size.width * 0.8 : 44, y: size.height * 0.5)
        for k in 0 ..< 14 {
          let angle = Double(k) / 14 * 2 * .pi + Double(k % 3) * 0.2
          let reach = (28 + Double((k * 37) % 40)) * (0.3 + progress) * (repeating ? 1.6 : 1)
          let p = CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach)
          let alpha = (1 - progress) * (0.6 + 0.4 * sin(Double(k) * 1.7))
          let r = 2.0 + Double(k % 3)
          context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                       with: .color(Color.white.opacity(alpha)))
        }
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onAppear { start = Date() }
  }
}

/// The small looping illustration for each step.
private struct StepIllustration: View {
  let step: OnboardingStep
  let animated: Bool

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { timeline in
      let t = animated ? timeline.date.timeIntervalSinceReferenceDate : 1.2
      let phase = (t.truncatingRemainder(dividingBy: 3.2)) / 3.2   // 0...1, loops every 3.2 s
      switch step {
      case .paint: PaintIllustration(phase: phase)
      case .build: BuildIllustration(phase: phase)
      case .palette: PaletteIllustration(phase: phase)
      case .scene: SceneIllustration(phase: phase, time: t)
      }
    }
  }
}

/// A stroke being drawn by a pinching hand.
private struct PaintIllustration: View {
  let phase: Double

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width, h = geo.size.height
      let path = Path { p in
        p.move(to: CGPoint(x: w * 0.12, y: h * 0.70))
        p.addCurve(to: CGPoint(x: w * 0.88, y: h * 0.38),
                   control1: CGPoint(x: w * 0.30, y: h * 0.15), control2: CGPoint(x: w * 0.55, y: h * 0.95))
      }
      let drawn = min(1, phase / 0.75)               // draw for 75 % of the loop, then hold and fade
      let fade = phase < 0.85 ? 1.0 : max(0, 1 - (phase - 0.85) / 0.15)
      ZStack {
        path.trimmedPath(from: 0, to: drawn)
          .stroke(LinearGradient(colors: [.pink, .purple, .cyan], startPoint: .leading, endPoint: .trailing),
                  style: StrokeStyle(lineWidth: 7, lineCap: .round))
          .blur(radius: 6)
          .opacity(fade)
        path.trimmedPath(from: 0, to: drawn)
          .stroke(LinearGradient(colors: [.pink, .purple, .cyan], startPoint: .leading, endPoint: .trailing),
                  style: StrokeStyle(lineWidth: 3, lineCap: .round))
          .opacity(fade)
        Image(systemName: phase < 0.78 ? "hand.pinch.fill" : "hand.point.up.fill")
          .font(.system(size: 30))
          .foregroundStyle(.white)
          .shadow(color: .pink.opacity(0.8), radius: 8)
          .position(handPosition(on: path, at: drawn, size: geo.size))
      }
    }
  }

  /// A point on the curve (cubic Bezier) so the hand rides the stroke's tip.
  private func handPosition(on path: Path, at u: Double, size: CGSize) -> CGPoint {
    let w = size.width, h = size.height
    let p0 = CGPoint(x: w * 0.12, y: h * 0.70), p1 = CGPoint(x: w * 0.30, y: h * 0.15)
    let p2 = CGPoint(x: w * 0.55, y: h * 0.95), p3 = CGPoint(x: w * 0.88, y: h * 0.38)
    let v = 1 - u
    let x = v * v * v * p0.x + 3 * v * v * u * p1.x + 3 * v * u * u * p2.x + u * u * u * p3.x
    let y = v * v * v * p0.y + 3 * v * v * u * p1.y + 3 * v * u * u * p2.y + u * u * u * p3.y
    return CGPoint(x: x + 12, y: y + 20)
  }
}

/// A raised hand with a palette unfolding next to it.
private struct PaletteIllustration: View {
  let phase: Double

  var body: some View {
    let open = phase > 0.25 ? min(1, (phase - 0.25) / 0.2) : 0
    let tilt = phase < 0.25 ? phase / 0.25 : 1
    HStack(spacing: 8) {
      Image(systemName: "hand.raised.fill")
        .font(.system(size: 46))
        .foregroundStyle(.white)
        .rotationEffect(.degrees(-24 + 24 * tilt))
        .shadow(color: .purple.opacity(0.8), radius: 10)
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 6), count: 3), spacing: 6) {
        ForEach(0 ..< 6, id: \.self) { i in
          RoundedRectangle(cornerRadius: 6)
            .fill([Color.pink, .purple, .cyan, .orange, .green, .blue][i])
            .frame(width: 22, height: 22)
            .scaleEffect(open > Double(i) / 8 ? 1 : 0.2)
            .opacity(open > Double(i) / 8 ? 1 : 0)
        }
      }
      .animation(.spring(duration: 0.4), value: open > 0.5)
    }
  }
}

/// Scene icons trading the spotlight.
private struct SceneIllustration: View {
  let phase: Double
  let time: Double

  var body: some View {
    let symbols = ["figure.stand", "snowflake", "moon.stars.fill"]
    let colors: [Color] = [.pink, .cyan, .yellow]
    let active = Int(phase * 3) % 3
    HStack(spacing: 10) {
      ForEach(0 ..< 3, id: \.self) { i in
        Image(systemName: symbols[i])
          .font(.system(size: 28))
          .foregroundStyle(i == active ? colors[i] : Color.white.opacity(0.35))
          .scaleEffect(i == active ? 1.25 : 0.9)
          .shadow(color: colors[i].opacity(i == active ? 0.9 : 0), radius: 8)
          .animation(.spring(duration: 0.35), value: active)
      }
    }
  }
}

/// A wall rising merlon by merlon along a line, for the Build step.
private struct BuildIllustration: View {
  let phase: Double

  var body: some View {
    Canvas { ctx, size in
      let n = 7
      let w = size.width * 0.7 / CGFloat(n)
      let x0 = size.width * 0.15
      let ground = size.height * 0.78
      ctx.fill(Path(roundedRect: CGRect(x: x0 - 8, y: ground, width: size.width * 0.7 + 16, height: 4), cornerRadius: 2),
               with: .color(.white.opacity(0.35)))
      for i in 0 ..< n {
        let t = min(1, max(0, phase * 1.6 * Double(n) - Double(i)))
        guard t > 0 else { continue }
        let h = size.height * 0.36 * CGFloat(t)
        let x = x0 + CGFloat(i) * w
        ctx.fill(Path(CGRect(x: x, y: ground - h, width: w - 1, height: h)), with: .color(.orange.opacity(0.85)))
        if i % 2 == 0, t >= 1 {
          ctx.fill(Path(CGRect(x: x + w * 0.15, y: ground - h - w * 0.5, width: w * 0.7, height: w * 0.5)),
                   with: .color(.orange))
        }
      }
    }
    .accessibilityHidden(true)
  }
}
