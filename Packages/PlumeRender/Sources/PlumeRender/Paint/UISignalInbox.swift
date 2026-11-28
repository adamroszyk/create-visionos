// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Where pinches go (input-ui-tools-spec 1.5.4, 1.6, ADR 0012). The main actor reports every pinch it sees (the
// CompositorLayer's spatial events, the Studio window's gesture); the render thread drains them once per frame and
// stamps them with the frame time, so no two clocks are compared. The stroke controller's `PinchArbiter` turns them
// into "this pinch paints" or "this pinch is UI".

import Foundation
import PlumeUI

public final class UISignalInbox: @unchecked Sendable {
  private let lock = NSLock()
  private var queue: [UISignal] = []
  /// A render thread that stalls (the app in the background) must not let this grow without bound.
  private static let capacity = 256

  public init() {}

  /// Any thread.
  public func post(_ signal: UISignal) {
    lock.lock()
    queue.append(signal)
    if queue.count > Self.capacity { queue.removeFirst(queue.count - Self.capacity) }
    lock.unlock()
  }

  /// Render thread: everything posted since the last drain, in order, stamped with `time`.
  public func drain(at time: Double) -> [UISignal] {
    lock.lock()
    var out = queue
    queue.removeAll(keepingCapacity: true)
    lock.unlock()
    for i in out.indices { out[i].time = time }
    return out
  }
}

/// The hand palette as the stroke controller sees it: updated once per frame, before the pinch is arbitrated, so
/// a pinch that only wants to confirm a control is claimed before it can start a stroke.
public protocol HandUILayer: AnyObject {
  /// Render thread. `input.signals` come back in the output with `claimedByUI` set where the palette took them.
  func updateHandUI(_ input: PaletteFrameInput) -> PaletteFrameOutput
}
