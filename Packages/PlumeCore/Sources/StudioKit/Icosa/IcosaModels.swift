// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The Icosa Gallery's public asset API as Plume reads it (app-model-persistence-spec 6.3; recipe and gotchas in
// docs/research/07-sample-sketch-sources.md). Only the fields the Gallery tab shows or needs are decoded, and every
// one of them is optional on the wire so a field Icosa drops or adds never breaks browsing. Shape verified against
// the live API on 2026-10-19 (`Fixtures/Icosa/*.json` are trimmed copies of those responses).

import Foundation

/// One file of a format (`root` or a resource): where it lives and what it is.
public struct IcosaFile: Codable, Hashable, Sendable {
  public var relativePath: String?
  public var contentType: String?
  public var url: URL?

  public init(relativePath: String? = nil, contentType: String? = nil, url: URL? = nil) {
    self.relativePath = relativePath
    self.contentType = contentType
    self.url = url
  }
}

/// One downloadable representation of an asset. A Tilt Brush sketch has two `TILT` entries: `POLYGONE_TILT_FORMAT`
/// (Icosa's own mirror) and `TILT_FORMAT` (the Wayback Machine, slower, and 404s on a `Range` request).
public struct IcosaFormat: Codable, Hashable, Sendable {
  public var root: IcosaFile?
  public var formatType: String?
  public var role: String?

  public init(root: IcosaFile? = nil, formatType: String? = nil, role: String? = nil) {
    self.root = root
    self.formatType = formatType
    self.role = role
  }
}

/// An Icosa asset (`GET /v1/assets/{id}`, or one entry of a page).
public struct IcosaAsset: Codable, Hashable, Sendable, Identifiable {
  public var assetId: String
  public var displayName: String?
  public var authorName: String?
  public var authorId: String?
  public var description: String?
  /// "CREATIVE_COMMONS_BY", "CREATIVE_COMMONS_0", "CREATIVE_COMMONS_BY_ND", ... (the API's license enum).
  public var license: String?
  /// "3.0", "4.0" or null.
  public var licenseVersion: String?
  public var tags: [String]?
  public var isCurated: Bool?
  public var thumbnail: IcosaFile?
  public var formats: [IcosaFormat]?
  public var triangleCount: Int?
  public var createTime: String?

  public var id: String { assetId }

  public init(assetId: String, displayName: String? = nil, authorName: String? = nil, license: String? = nil,
              licenseVersion: String? = nil, formats: [IcosaFormat]? = nil) {
    self.assetId = assetId
    self.displayName = displayName
    self.authorName = authorName
    self.license = license
    self.licenseVersion = licenseVersion
    self.formats = formats
  }

  /// The title to show ("Untitled" when the gallery has none).
  public var title: String {
    let t = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return t.isEmpty ? "Untitled" : t
  }

  /// The artist to show.
  public var artist: String {
    let a = authorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return a.isEmpty ? "Unknown artist" : a
  }

  /// The asset's page on icosa.gallery: the attribution link and where "Report" goes.
  public var pageURL: URL { URL(string: "https://icosa.gallery/view/\(assetId)")! }

  /// The card picture: the asset's thumbnail.
  public var thumbnailURL: URL? { thumbnail?.url }

  /// Where to download the `.tilt` from: Icosa's mirror (`POLYGONE_TILT_FORMAT`) first, the Wayback copy
  /// (`TILT_FORMAT`) otherwise, then any other `TILT` entry. Only https URLs are used (default ATS).
  public var tiltURL: URL? {
    let tilts = (formats ?? []).filter { $0.formatType?.uppercased() == "TILT" && $0.root?.url?.scheme == "https" }
    for role in ["POLYGONE_TILT_FORMAT", "TILT_FORMAT"] {
      if let hit = tilts.first(where: { $0.role == role }) { return hit.root?.url }
    }
    return tilts.first?.root?.url
  }

  /// The licence in words: "CC BY 3.0", "CC BY 4.0", "CC0 1.0"; nil for a licence Plume does not show.
  public var licenseName: String? { IcosaLicense(apiValue: license)?.name(version: licenseVersion) }

  /// The licence deed.
  public var licenseURL: URL? { IcosaLicense(apiValue: license)?.deedURL(version: licenseVersion) }
}

/// The licences the Gallery lists: the ones that allow opening, changing and saving a copy with credit. "No
/// derivatives" licences are left out, because painting over a sketch makes a derivative.
public enum IcosaLicense: String, Sendable, CaseIterable {
  case ccBy = "CREATIVE_COMMONS_BY"
  case ccBy3 = "CREATIVE_COMMONS_BY_3_0"
  case ccBy4 = "CREATIVE_COMMONS_BY_4_0"
  case cc0 = "CREATIVE_COMMONS_0"

  public init?(apiValue: String?) {
    guard let apiValue, let l = IcosaLicense(rawValue: apiValue.uppercased()) else { return nil }
    self = l
  }

  private func resolvedVersion(_ version: String?) -> String {
    switch self {
    case .ccBy3: return "3.0"
    case .ccBy4: return "4.0"
    case .cc0: return "1.0"
    case .ccBy: return (version?.isEmpty == false ? version! : "3.0")
    }
  }

  public func name(version: String?) -> String {
    self == .cc0 ? "CC0 1.0" : "CC BY \(resolvedVersion(version))"
  }

  public func deedURL(version: String?) -> URL {
    self == .cc0 ? URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!
                 : URL(string: "https://creativecommons.org/licenses/by/\(resolvedVersion(version))/")!
  }
}

/// One page of `GET /v1/assets`.
public struct IcosaPage: Codable, Hashable, Sendable {
  public var assets: [IcosaAsset]
  public var totalSize: Int?
  /// The token for the next page; nil or empty on the last page.
  public var nextPageToken: String?

  public init(assets: [IcosaAsset], totalSize: Int? = nil, nextPageToken: String? = nil) {
    self.assets = assets
    self.totalSize = totalSize
    self.nextPageToken = nextPageToken
  }

  public var hasMore: Bool { !(nextPageToken ?? "").isEmpty }
}
