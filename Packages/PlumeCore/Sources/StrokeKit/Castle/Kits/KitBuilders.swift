// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The builders of the pieces beyond the original Castle family, by piece name. Each theme file
// (CastleBuilder+<Theme>.swift) declares `static let <theme>Builders`; add it to `table` here.

/// Builds one piece into the builder's mesh.
typealias KitBuild = @Sendable (inout CastleBuilder) -> Void

enum KitBuilders {
  static let table: [String: KitBuild] = {
    var out: [String: KitBuild] = [:]
    for themeTable: [String: KitBuild] in [
      CastleBuilder.fairyBuilders, CastleBuilder.pirateBuilders, CastleBuilder.westBuilders, CastleBuilder.spaceBuilders,
      CastleBuilder.reefBuilders, CastleBuilder.dinoBuilders, CastleBuilder.cityBuilders, CastleBuilder.egyptBuilders,
      CastleBuilder.japanBuilders, CastleBuilder.candyBuilders, CastleBuilder.winterBuilders,
      CastleBuilder.waterBuilders,
    ] {
      out.merge(themeTable) { a, _ in a }
    }
    return out
  }()
}
