import XCTest
import simd
@testable import PlumeUI
import PlumeInput
import PlumeMath

final class PaletteToolsLayoutTests: XCTestCase {
  let head = HandFixtures.head

  private func input(_ tab: PaletteTab) -> PaletteLayoutInput {
    var i = PaletteLayoutInput()
    i.tab = tab
    i.brushes = (0 ..< 30).map { (UUID(), "Brush \($0)") }
    i.environments = (0 ..< 12).map { (UUID(), "Scene \($0)") }
    return i
  }

  func testSceneTabPagesThroughTheEnvironmentsWithoutMovingTheBrushPage() {
    var i = input(.scene)
    i.brushPage = 2
    let l = PaletteLayout.build(i, tuning: PaletteTuning())
    let picks = l.controls.compactMap { c -> UUID? in if case .pickEnvironment(let g)? = c.action { return g } else { return nil } }
    XCTAssertEqual(picks, i.environments.prefix(8).map(\.guid), "first page: eight scenes in order")
    XCTAssertEqual(i.scenePageCount, 2)
    XCTAssertTrue(i.apply(.page(.next)))
    XCTAssertEqual(i.scenePage, 1)
    XCTAssertEqual(i.brushPage, 2, "the brush grid keeps its page")
    i.apply(.page(.next))
    XCTAssertEqual(i.scenePage, 1, "no wrap")
  }

  func testToolsTabHasEveryToolAndTheImmersiveToggleFollowsTheView() {
    var i = input(.tools)
    var l = PaletteLayout.build(i, tuning: PaletteTuning())
    let actions = Set(l.controls.compactMap(\.action))
    for a: PaletteAction in [.setTool(.paint), .setTool(.erase), .setTool(.dropper), .setTool(.straightEdge), .toggleMirror,
                             .recenter, .save, .openSketchbook, .setImmersion(.environment)] {
      XCTAssertTrue(actions.contains(a), "\(a)")
    }
    i.immersive = true
    l = PaletteLayout.build(i, tuning: PaletteTuning())
    XCTAssertTrue(l.controls.contains { $0.action == .setImmersion(.passthrough) }, "immersive: the toggle goes back")
  }

  func testFourTabsAcrossTheTop() {
    let l = PaletteLayout.build(input(.brushes), tuning: PaletteTuning())
    let tabs = l.controls.filter { if case .tab = $0.kind { return true } else { return false } }
    XCTAssertEqual(tabs.map(\.accessibilityLabel), ["Brushes", "Color", "Tools", "Scene"])
  }

  func testAlwaysShownIgnoresWhichWayThePalmFaces() {
    var c = PaletteController()
    let palmUp = HandFixtures.palmUp(HandFixtures.raisedLeft(), chirality: .left, amount: 1)
    let f = PaletteHandFrame(HandFixtures.canonical(.left, frame: palmUp))!
    XCTAssertFalse(c.conditionsHold(f, head: head, interaction: .init(), lenient: false), "palm up: not the summon pose")
    c.alwaysShown = true
    XCTAssertTrue(c.conditionsHold(f, head: head, interaction: .init(), lenient: false), "always shown: raised is enough")
    var fist = PaletteInteractionState()
    fist.gripOrWorldGrab = true
    XCTAssertFalse(c.conditionsHold(f, head: head, interaction: fist, lenient: true), "a fist still puts it away")
    let lowered = PaletteHandFrame(HandFixtures.canonical(.left, frame: HandFixtures.loweredLeft()))!
    XCTAssertFalse(c.conditionsHold(lowered, head: head, interaction: .init(), lenient: true), "hand down at the hip")
  }
}
