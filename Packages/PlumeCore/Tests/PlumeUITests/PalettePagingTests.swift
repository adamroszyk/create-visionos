import XCTest
import simd
@testable import PlumeUI
import PlumeMath

/// GUF-31: the brush grid's chevrons carry real page actions and paging works in the logic layer.
final class PalettePagingTests: XCTestCase {
  let tuning = PaletteTuning()
  let panel = TrTransform.TR(Vec3(0, 1.0, -0.45), .identity)
  let guids = (0 ..< 30).map { _ in UUID() }

  func input(page: Int = 0, count: Int = 30, large: Bool = false) -> PaletteLayoutInput {
    var i = PaletteLayoutInput()
    i.tab = .brushes
    i.brushPage = page
    i.largeTargets = large
    i.brushes = (0 ..< count).map { n in (n < guids.count ? guids[n] : UUID(), "Brush \(n)") }
    return i
  }

  func layout(_ i: PaletteLayoutInput) -> PaletteLayout {
    PaletteLayout.build(i, tuning: i.largeTargets ? .largeTargets : tuning)
  }

  func chevron(_ l: PaletteLayout, _ icon: String) -> PlumeUI.UIControl { l.controls.first { $0.icon == icon }! }

  func worldPoint(_ local: Vec2, z: Float) -> Vec3 { panel.multiplyPoint(Vec3(local.x, local.y, z)) }

  func poke(_ d: inout PokeDetector, at p: Vec2, l: PaletteLayout, t0: Double) -> [PaletteEvent] {
    var events: [PaletteEvent] = []
    var t = t0
    for z: Float in [0.05, 0.03, 0.02, 0.012, 0.006, 0.0, -0.002, -0.002, 0.004, 0.009, 0.015, 0.03] {
      events += d.update(fingertip: worldPoint(p, z: z), panel: panel, layout: l, interactive: true, time: t)
      t += 1.0 / 90
    }
    return events
  }

  func testChevronsCarryPageActionsNotThePlaceholder() {
    let l = layout(input(page: 1))
    XCTAssertEqual(chevron(l, "ui.page.prev").action, .page(.previous))
    XCTAssertEqual(chevron(l, "ui.page.next").action, .page(.next))
    XCTAssertFalse(l.controls.contains { $0.action == .stepSize(0) })
    XCTAssertEqual(PaletteAction.page(.next).kind, .page)
    XCTAssertTrue(PaletteActionKind.allCases.contains(.page))
    XCTAssertFalse(PaletteActionKind.page.isP0, "palette-only: the ornament scrolls the whole list")
    XCTAssertEqual(PageDirection.allCases.map(\.step), [-1, 1])
  }

  func testApplyPagesAndClampsAtBothEnds() {
    var i = input()
    XCTAssertEqual(i.brushPageCount, 4)    // 30 brushes, 4 x 2 per page
    XCTAssertTrue(i.apply(.page(.previous)))
    XCTAssertEqual(i.brushPage, 0, "no wrap before the first page")
    for expected in [1, 2, 3, 3, 3] {
      XCTAssertTrue(i.apply(.page(.next)))
      XCTAssertEqual(i.brushPage, expected)
    }
    XCTAssertTrue(i.apply(.page(.previous)))
    XCTAssertEqual(i.brushPage, 2)
  }

  func testApplyIgnoresActionsThatAreNotNavigation() {
    var i = input(page: 2)
    XCTAssertFalse(i.apply(.undo))
    XCTAssertFalse(i.apply(.stepSize(1)))
    XCTAssertFalse(i.apply(.selectBrush(guids[0])))
    XCTAssertEqual(i.brushPage, 2)
  }

  func testPageContentFollowsThePage() {
    var i = input()
    func firstBrushCell(_ l: PaletteLayout) -> String? {
      l.controls.first { if case .selectBrush = $0.action { return true } else { return false } }?.accessibilityLabel
    }
    XCTAssertEqual(firstBrushCell(layout(i)), "Brush 0")
    i.apply(.page(.next))
    XCTAssertEqual(firstBrushCell(layout(i)), "Brush 8")
    i.apply(.page(.next)); i.apply(.page(.next))
    let last = layout(i)
    XCTAssertEqual(firstBrushCell(last), "Brush 24")
    XCTAssertEqual(last.controls.filter { if case .selectBrush = $0.action { return true } else { return false } }.count, 6,
                   "30 brushes: the last page holds 6")
    XCTAssertEqual(last.brushPageCount, 4)
    XCTAssertEqual(last.brushesPerPage, 8)
  }

  func testLargeTargetsUseASmallerGrid() {
    var i = input(large: true)
    XCTAssertEqual(PaletteLayout.gridBrushesPerPage(largeTargets: true), 6)
    XCTAssertEqual(i.brushPageCount, 5)
    for _ in 0 ..< 9 { i.apply(.page(.next)) }
    XCTAssertEqual(i.brushPage, 4)
  }

  func testNoChevronsWhenEverythingFitsOnOnePage() {
    let l = layout(input(count: 8))
    XCTAssertFalse(l.controls.contains { $0.icon == "ui.page.next" || $0.icon == "ui.page.prev" })
    var i = input(count: 8)
    i.apply(.page(.next))
    XCTAssertEqual(i.brushPage, 0)
  }

  func testChevronsAreInertAtTheEnds() {
    let first = layout(input(page: 0))
    XCTAssertFalse(chevron(first, "ui.page.prev").isEnabled)
    XCTAssertTrue(chevron(first, "ui.page.next").isEnabled)
    let mid = layout(input(page: 1))
    XCTAssertTrue(chevron(mid, "ui.page.prev").isEnabled)
    XCTAssertTrue(chevron(mid, "ui.page.next").isEnabled)
    let last = layout(input(page: 3))
    XCTAssertTrue(chevron(last, "ui.page.prev").isEnabled)
    XCTAssertFalse(chevron(last, "ui.page.next").isEnabled)
    // An inert chevron falls through to the panel body when hit-testing.
    let prev = chevron(first, "ui.page.prev")
    XCTAssertEqual(first.hitTest(prev.rect.center, margin: 0)?.kind, .background)
    XCTAssertNil(first.action(for: .click(controlID: prev.id)))
  }

  func testPokingTheNextChevronTurnsThePage() {
    var state = input()
    var d = PokeDetector(tuning: tuning)
    var t = 0.0
    for expectedPage in [1, 2, 3] {
      let l = layout(state)
      let next = chevron(l, "ui.page.next")
      let events = poke(&d, at: next.rect.center, l: l, t0: t)
      t += 1
      let actions = events.compactMap { l.action(for: $0) }
      XCTAssertEqual(actions, [.page(.next)])
      state.apply(actions[0])
      XCTAssertEqual(state.brushPage, expectedPage)
    }
    // On the last page the next chevron is inert: the poke produces no action at all.
    let l = layout(state)
    let events = poke(&d, at: chevron(l, "ui.page.next").rect.center, l: l, t0: t)
    XCTAssertTrue(events.compactMap { l.action(for: $0) }.isEmpty)
    XCTAssertEqual(state.brushPage, 3)
  }

  func testGazePinchOnChevronsFollowsTheSameRules() {
    var state = input(page: 0)
    var g = GazePinchHandler(tuning: tuning)
    var l = layout(state)
    let prev = chevron(l, "ui.page.prev")
    XCTAssertEqual(g.handle(phase: .began, controlID: prev.id, rayHit: nil, devicePose: nil, panel: panel, layout: l), [],
                   "inert chevron: claimed, nothing happens")
    XCTAssertEqual(g.handle(phase: .ended, controlID: nil, rayHit: nil, devicePose: nil, panel: panel, layout: l), [])
    let next = chevron(l, "ui.page.next")
    _ = g.handle(phase: .began, controlID: next.id, rayHit: nil, devicePose: nil, panel: panel, layout: l)
    let events = g.handle(phase: .ended, controlID: nil, rayHit: nil, devicePose: nil, panel: panel, layout: l)
    XCTAssertEqual(events.compactMap { l.action(for: $0) }, [.page(.next)])
    state.apply(.page(.next))
    l = layout(state)
    XCTAssertEqual(state.brushPage, 1)
    XCTAssertTrue(chevron(l, "ui.page.prev").isEnabled)
  }

  func testPageIsClampedWhenTheBrushListShrinks() {
    var i = input(page: 3)
    i.brushes = Array(i.brushes.prefix(10))
    XCTAssertEqual(i.brushPageCount, 2)
    XCTAssertEqual(i.clampedBrushPage, 1)
    i.apply(.page(.next))
    XCTAssertEqual(i.brushPage, 1)
    i.apply(.page(.previous))
    XCTAssertEqual(i.brushPage, 0)
  }

  func testShowBrushJumpsToItsPage() {
    var i = input()
    i.showBrush(guids[17])
    XCTAssertEqual(i.brushPage, 2)
    i.showBrush(UUID())
    XCTAssertEqual(i.brushPage, 2, "unknown brush: unchanged")
  }
}
