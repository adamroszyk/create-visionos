import XCTest
import simd
@testable import PlumeUI
import PlumeInput
import PlumeMath

/// The palette must not sit on the hand that carries it. The system composites the real hand against our depth, so any
/// overlap, in front of the panel or behind it, as seen from the head makes the panel flicker with the hand's outline.
final class PaletteClearanceTests: XCTestCase {
  let head = HandFixtures.head

  /// Smallest distance (m) from any joint of `hand`, projected from the head onto the panel plane, to the panel's rectangle.
  /// Negative when a joint lies inside it.
  func clearance(_ hand: HandPose, tuning: PaletteTuning = PaletteTuning(), size: Vec2 = Vec2(0.140, 0.176)) -> Float {
    let anchor = PaletteAnchor(tuning: tuning)
    let pose = anchor.targetPose(hand: PaletteHandFrame(hand)!, head: head)
    let inv = pose.inverse
    let rect = UIRect(center: .zero, size: size)
    var best = Float.greatestFiniteMagnitude
    for (_, j) in hand.joints {
      let o = inv.multiplyPoint(head.position)
      let d = inv.multiplyVector(j - head.position)
      guard abs(d.z) > 1e-6 else { continue }
      let t = -o.z / d.z
      guard t > 0 else { continue }
      let hit = o + d * t
      let xy = Vec2(hit.x, hit.y)
      best = min(best, rect.contains(xy) ? -min(size.x / 2 - abs(xy.x), size.y / 2 - abs(xy.y)) : rect.distanceOutside(xy))
    }
    return best
  }

  func testThePanelClearsTheCarryingHandAsSeenFromTheHead() {
    for (name, frame) in [("raised", HandFixtures.raisedLeft()),
                          ("raised, wrist 10 cm higher", HandFixtures.raisedLeft(offset: Vec3(0, 0.10, 0))),
                          ("raised, wrist 15 cm to the right", HandFixtures.raisedLeft(offset: Vec3(0.15, 0, 0)))] {
      for curl: Float in [0, 0.5] {
        let hand = HandFixtures.canonical(.left, frame: frame, curl: curl)
        let c = clearance(hand)
        print("clearance \(name) curl \(curl): \(Int(c * 1000)) mm")
        XCTAssertGreaterThanOrEqual(c, 0.020, "\(name), curl \(curl): the panel overlaps the hand by \(Int(-c * 1000)) mm or clears it by under 20 mm")
      }
    }
  }

  func testTheOldAnchorOverlappedTheHand() {
    var old = PaletteTuning()
    old.lateralOffset = 0.070
    old.alongOffset = -0.010
    old.upOffset = 0
    old.towardHeadOffset = 0.030
    let c = clearance(HandFixtures.canonical(.left, frame: HandFixtures.raisedLeft()), tuning: old)
    print("old anchor clearance: \(Int(c * 1000)) mm")
    XCTAssertLessThan(c, 0.0, "the reported collision is reproduced by the fixture")
  }
}
