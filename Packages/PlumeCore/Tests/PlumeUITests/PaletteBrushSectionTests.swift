import XCTest
@testable import PlumeUI

/// The brush grid split into named sections (Recent, Paint, Light, ...): each starts on its own page.
final class PaletteBrushSectionTests: XCTestCase {
  let tuning = PaletteTuning()

  /// Recent 3, Paint 10, Light 8, an empty section, Shapes 1.
  func input() -> PaletteLayoutInput {
    var i = PaletteLayoutInput()
    i.tab = .brushes
    let all = (0 ..< 20).map { (UUID(), "Brush \($0)") }
    i.brushes = Array(all[17 ..< 20]) + Array(all[0 ..< 10]) + Array(all[10 ..< 18]) + [all[19]]
    i.brushSections = [PaletteBrushSection(title: "Recent", count: 3), PaletteBrushSection(title: "Paint", count: 10),
                       PaletteBrushSection(title: "Light", count: 8), PaletteBrushSection(title: "Empty", count: 0),
                       PaletteBrushSection(title: "Shapes", count: 1)]
    return i
  }

  func picks(_ l: PaletteLayout) -> [UUID] {
    l.controls.compactMap { c -> UUID? in if case .selectBrush(let g)? = c.action { return g } else { return nil } }
  }

  func testEachSectionStartsOnItsOwnPage() {
    var i = input()
    XCTAssertEqual(i.brushPageCount, 5, "Recent 1 + Paint 2 + Light 1 + Shapes 1; the empty section has none")
    XCTAssertEqual(picks(PaletteLayout.build(i, tuning: tuning)), i.brushes[0 ..< 3].map(\.guid))
    i.brushPage = 1
    XCTAssertEqual(picks(PaletteLayout.build(i, tuning: tuning)), i.brushes[3 ..< 11].map(\.guid))
    i.brushPage = 2
    XCTAssertEqual(picks(PaletteLayout.build(i, tuning: tuning)), i.brushes[11 ..< 13].map(\.guid))
    i.brushPage = 4
    XCTAssertEqual(picks(PaletteLayout.build(i, tuning: tuning)), [i.brushes[21].guid])
  }

  func testPageInfoNamesTheSectionAndThePlaceInIt() {
    let i = input()
    XCTAssertEqual(i.brushPageInfo(0).title, "Recent")
    XCTAssertEqual(i.brushPageInfo(2).title, "Paint")
    XCTAssertEqual(i.brushPageInfo(2).index, 1)
    XCTAssertEqual(i.brushPageInfo(2).count, 2)
    XCTAssertEqual(i.brushPageInfo(4).title, "Shapes")
    var plain = PaletteLayoutInput()
    plain.brushes = (0 ..< 9).map { (UUID(), "B\($0)") }
    XCTAssertNil(plain.brushPageInfo(0).title, "no sections: no title")
  }

  func testShowBrushPrefersItsFirstListing() {
    var i = input()
    i.brushPage = 3
    i.showBrush(i.brushes[0].guid)
    XCTAssertEqual(i.brushPage, 0, "a recent brush shows on the Recent page")
    i.showBrush(i.brushes[12].guid)
    XCTAssertEqual(i.brushPage, 2)
  }

  func testPagingCrossesSections() {
    var i = input()
    for expected in [1, 2, 3, 4, 4] {
      i.apply(.page(.next))
      XCTAssertEqual(i.brushPage, expected)
    }
  }

  func testToolsPageHasTheScaleToolInsteadOfZoomSteps() {
    var i = input()
    i.tab = .tools
    let actions = Set(PaletteLayout.build(i, tuning: tuning).controls.compactMap(\.action))
    for a: PaletteAction in [.setTool(.scale), .resetZoom] { XCTAssertTrue(actions.contains(a), "\(a)") }
    for a: PaletteAction in [.zoomIn, .zoomOut] { XCTAssertFalse(actions.contains(a), "\(a)") }
  }
}
