// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Paint Together: the SharePlay activity. People on a FaceTime call share one painting in one immersive space, with
// their spatial Personas around it (PaintTogether.swift, docs/shareplay.md).

import CoreTransferable
import Foundation
@preconcurrency import GroupActivities

nonisolated struct PaintTogetherActivity: GroupActivity, Transferable {
  static let activityIdentifier = "com.100visionapps.plume.paint-together"

  var metadata: GroupActivityMetadata {
    var m = GroupActivityMetadata()
    m.title = String(localized: "Paint Together")
    m.subtitle = String(localized: "Paint with light in one shared space")
    m.type = .createTogether
    return m
  }
}
