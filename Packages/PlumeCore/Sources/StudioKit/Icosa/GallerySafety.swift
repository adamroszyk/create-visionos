// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// What the Gallery tab hides (App Review guideline 1.2 safeguards for user-generated content, plan C1.3): the
// artists you chose to hide (kept on this device only) and, with the content filter on, sketches whose title, tags
// or description name a brand or franchise. A CC licence from the uploader cannot clear a company's characters or
// logos, which is why the bundled samples excluded fan art (docs/research/07-sample-sketch-sources.md); the same
// rule keeps them out of the browsing grid. Matching is a whole-word, case-insensitive search: a heuristic, not
// moderation. Curated-only listing and the per-sketch Report link are the other two safeguards.

import Foundation

public struct GallerySafety: Equatable, Sendable {
  /// Author ids (preferred) or names the viewer hid.
  public var hiddenAuthors: Set<String>
  /// Hide sketches that name a brand or franchise.
  public var filtersBrands: Bool

  public init(hiddenAuthors: Set<String> = [], filtersBrands: Bool = true) {
    self.hiddenAuthors = hiddenAuthors
    self.filtersBrands = filtersBrands
  }

  /// Brands and franchises whose characters or logos a CC licence cannot clear. Lowercase; whole-word match.
  public static let brandTerms: [String] = [
    "pokemon", "pokémon", "pikachu", "nintendo", "mario", "zelda", "disney", "pixar", "marvel", "avengers",
    "spiderman", "spider-man", "batman", "superman", "dc comics", "star wars", "darth vader", "mandalorian", "yoda",
    "harry potter", "hogwarts", "simpsons", "minecraft", "fortnite", "overwatch", "hello kitty", "gundam",
    "evangelion", "naruto", "dragon ball", "one piece", "venom", "joker", "deadpool", "transformers", "lego",
    "coca-cola", "coca cola", "mcdonald's", "nike", "adidas",
  ]

  public func hides(_ asset: IcosaAsset) -> Bool {
    if let id = asset.authorId, hiddenAuthors.contains(id) { return true }
    if let name = asset.authorName, hiddenAuthors.contains(name) { return true }
    return filtersBrands && Self.namesBrand(asset)
  }

  public func visible(_ assets: [IcosaAsset]) -> [IcosaAsset] { assets.filter { !hides($0) } }

  /// The key to hide this asset's author under (the id, which a renamed account keeps).
  public static func authorKey(_ asset: IcosaAsset) -> String? { asset.authorId ?? asset.authorName }

  public static func namesBrand(_ asset: IcosaAsset) -> Bool {
    let text = ([asset.displayName ?? "", asset.description ?? ""] + (asset.tags ?? [])).joined(separator: " \n ")
    return brandTerms.contains { containsWord($0, in: text) }
  }

  /// `term` in `text` with no letter or digit right before or after it.
  static func containsWord(_ term: String, in text: String) -> Bool {
    let haystack = text.lowercased()
    var searchRange = haystack.startIndex ..< haystack.endIndex
    while let r = haystack.range(of: term, options: [.diacriticInsensitive], range: searchRange) {
      let before = r.lowerBound == haystack.startIndex ? nil : haystack[haystack.index(before: r.lowerBound)]
      let after = r.upperBound == haystack.endIndex ? nil : haystack[r.upperBound]
      let isBoundary: (Character?) -> Bool = { c in c.map { !($0.isLetter || $0.isNumber) } ?? true }
      if isBoundary(before) && isBoundary(after) { return true }
      searchRange = r.upperBound ..< haystack.endIndex
    }
    return false
  }
}
