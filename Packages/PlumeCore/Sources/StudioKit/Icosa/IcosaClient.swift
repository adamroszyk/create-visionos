// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Browsing and downloading from the Icosa Gallery (app-model-persistence-spec 6.3). Read-only and anonymous: no
// sign-in, no upload. The network is reached through `HTTPFetching`, so tests feed fixture JSON and the app passes a
// URLSession. The app creates a client only when the Gallery tab opens, so nothing touches the network before that.
//
// Rules from docs/research/07-sample-sketch-sources.md: list curated TILT assets only; prefer the
// `POLYGONE_TILT_FORMAT` download; never send a `Range` header (the Wayback copy 404s on one).

import Foundation
import MiniZip
import TiltFormat

/// Anything that can perform one HTTP GET. `maxBytes` caps the body: a longer one fails with
/// `IcosaError.tooLarge` without being read to the end.
public protocol HTTPFetching: Sendable {
  func fetch(_ request: URLRequest, maxBytes: Int?) async throws -> (Data, HTTPURLResponse)
}

public enum IcosaError: Error, Equatable, LocalizedError {
  case badStatus(Int)
  case notJSON
  case badAssetID
  case noTiltFile
  case tooLarge(limit: Int)
  case notATilt(String)
  case offline

  public var errorDescription: String? {
    switch self {
    case .badStatus(let code): return "The Icosa Gallery answered with an error (\(code))."
    case .notJSON: return "The Icosa Gallery sent something Plume could not read."
    case .badAssetID: return "That is not an Icosa Gallery sketch."
    case .noTiltFile: return "This sketch has no Tilt Brush file to download."
    case .tooLarge(let limit): return "This sketch is larger than \(limit / (1024 * 1024)) MB, too big to open here."
    case .notATilt(let why): return "The download is not a sketch Plume can open (\(why))."
    case .offline: return "Plume could not reach the Icosa Gallery. Check the connection and try again."
    }
  }
}

/// `HTTPFetching` over a URLSession: the body is streamed so the size cap stops a huge download early.
public struct URLSessionFetcher: HTTPFetching {
  public let session: URLSession

  public init(session: URLSession = .shared) { self.session = session }

  public func fetch(_ request: URLRequest, maxBytes: Int?) async throws -> (Data, HTTPURLResponse) {
    let (bytes, response): (URLSession.AsyncBytes, URLResponse)
    do {
      (bytes, response) = try await session.bytes(for: request)
    } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                                         .timedOut, .dataNotAllowed].contains(error.code) {
      throw IcosaError.offline
    }
    guard let http = response as? HTTPURLResponse else { throw IcosaError.notJSON }
    if let maxBytes, http.expectedContentLength > Int64(maxBytes) { throw IcosaError.tooLarge(limit: maxBytes) }
    var data = Data()
    if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
    var chunk = [UInt8]()
    chunk.reserveCapacity(64 * 1024)
    for try await byte in bytes {
      chunk.append(byte)
      if chunk.count == 64 * 1024 {
        data.append(contentsOf: chunk)
        chunk.removeAll(keepingCapacity: true)
        if let maxBytes, data.count > maxBytes { throw IcosaError.tooLarge(limit: maxBytes) }
      }
    }
    data.append(contentsOf: chunk)
    if let maxBytes, data.count > maxBytes { throw IcosaError.tooLarge(limit: maxBytes) }
    return (data, http)
  }
}

public struct IcosaClient: Sendable {
  public enum Order: String, Sendable, CaseIterable {
    case mostLiked = "-LIKES"
    case best = "BEST"
    case newest = "NEWEST"
  }

  public static let apiBase = URL(string: "https://api.icosa.gallery/v1/")!
  /// The largest `.tilt` the Gallery downloads (plan C1).
  public static let maxDownloadBytes = 64 * 1024 * 1024
  /// API pages are small JSON; anything over this is not a page.
  static let maxJSONBytes = 8 * 1024 * 1024

  public var fetcher: HTTPFetching
  public var base: URL
  public var pageSize: Int

  public init(fetcher: HTTPFetching = URLSessionFetcher(), base: URL = IcosaClient.apiBase, pageSize: Int = 30) {
    self.fetcher = fetcher
    self.base = base
    self.pageSize = pageSize
  }

  // MARK: Requests (pure, tested)

  /// `GET /v1/assets`: curated TILT sketches under a licence that allows a credited copy (`REMIXABLE` = the CC BY
  /// family and CC0; `IcosaLicense` re-checks each asset). `query` is a keyword search.
  public func listRequest(query: String?, pageToken: String?, orderBy: Order) -> URLRequest {
    var c = URLComponents(url: base.appendingPathComponent("assets"), resolvingAgainstBaseURL: false)!
    var items = [
      URLQueryItem(name: "format", value: "TILT"),
      URLQueryItem(name: "curated", value: "true"),
      URLQueryItem(name: "license", value: "REMIXABLE"),
      URLQueryItem(name: "orderBy", value: orderBy.rawValue),
      URLQueryItem(name: "pageSize", value: String(pageSize)),
    ]
    let q = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !q.isEmpty { items.append(URLQueryItem(name: "keywords", value: String(q.prefix(100)))) }
    if let pageToken, !pageToken.isEmpty { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
    c.queryItems = items
    return Self.get(c.url!, accept: "application/json")
  }

  /// `GET /v1/assets/{id}`. Nil for an id that is not a plain Icosa id (letters, digits, `_`, `-`).
  public func assetRequest(id: String) -> URLRequest? {
    guard Self.isValidAssetID(id) else { return nil }
    return Self.get(base.appendingPathComponent("assets").appendingPathComponent(id), accept: "application/json")
  }

  public static func isValidAssetID(_ id: String) -> Bool {
    !id.isEmpty && id.count <= 64 && id.unicodeScalars.allSatisfy {
      CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "_" || $0 == "-"
    }
  }

  /// A plain GET: no `Range`, no cookies, no credentials.
  static func get(_ url: URL, accept: String?) -> URLRequest {
    var r = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
    r.httpMethod = "GET"
    r.httpShouldHandleCookies = false
    if let accept { r.setValue(accept, forHTTPHeaderField: "Accept") }
    return r
  }

  // MARK: Calls

  /// One page of sketches. Assets under a licence Plume does not list, or without a downloadable `.tilt`, are dropped.
  public func list(query: String? = nil, pageToken: String? = nil, orderBy: Order = .mostLiked) async throws -> IcosaPage {
    var page: IcosaPage = try await getJSON(listRequest(query: query, pageToken: pageToken, orderBy: orderBy))
    page.assets = page.assets.filter(Self.isListable)
    return page
  }

  public func asset(id: String) async throws -> IcosaAsset {
    guard let request = assetRequest(id: id) else { throw IcosaError.badAssetID }
    return try await getJSON(request)
  }

  /// Downloads the asset's `.tilt` and checks it is one (the `tilT` header, a zip with `data.sketch` and
  /// `metadata.json`), refusing anything over `maxDownloadBytes`.
  public func downloadTilt(_ asset: IcosaAsset) async throws -> Data {
    guard let url = asset.tiltURL else { throw IcosaError.noTiltFile }
    let (data, response) = try await fetcher.fetch(Self.get(url, accept: nil), maxBytes: Self.maxDownloadBytes)
    guard (200 ..< 300).contains(response.statusCode) else { throw IcosaError.badStatus(response.statusCode) }
    try Self.validateTilt(data)
    return data
  }

  public static func isListable(_ asset: IcosaAsset) -> Bool {
    IcosaLicense(apiValue: asset.license) != nil && asset.tiltURL != nil && isValidAssetID(asset.assetId)
  }

  /// The checks a downloaded `.tilt` must pass before it is written anywhere.
  public static func validateTilt(_ data: Data) throws {
    guard data.count > 16 + 22 else { throw IcosaError.notATilt("too short") }
    guard data.count <= maxDownloadBytes else { throw IcosaError.tooLarge(limit: maxDownloadBytes) }
    let sentinel = data.prefix(4).withUnsafeBytes { raw in raw.loadUnaligned(as: UInt32.self) }
    guard UInt32(littleEndian: sentinel) == TiltFile.headerSentinel else { throw IcosaError.notATilt("no tilT header") }
    let zip: ZipReader
    do { zip = try ZipReader(data: data) } catch { throw IcosaError.notATilt("not a zip") }
    guard zip.contains(TiltFile.Entry.sketch) else { throw IcosaError.notATilt("no data.sketch") }
    guard zip.contains(TiltFile.Entry.metadata) || zip.contains(TiltFile.Entry.legacyMetadata) else {
      throw IcosaError.notATilt("no metadata.json")
    }
  }

  private func getJSON<T: Decodable>(_ request: URLRequest) async throws -> T {
    let (data, response) = try await fetcher.fetch(request, maxBytes: Self.maxJSONBytes)
    guard (200 ..< 300).contains(response.statusCode) else { throw IcosaError.badStatus(response.statusCode) }
    do { return try JSONDecoder().decode(T.self, from: data) } catch { throw IcosaError.notJSON }
  }
}
