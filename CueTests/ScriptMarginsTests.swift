import XCTest
@testable import Cue

final class ScriptMarginsTests: XCTestCase {

    func testTheMarginAlwaysChangesTheInset() {
        // The defect this replaced: as a floor, every value below the ~47pt
        // landscape safe-area inset did nothing, so the slider felt dead.
        let noCutout = (0...4).map { ScriptMargins.inset(safeArea: 0, margin: CGFloat($0) * 20) }
        let notchSide = (0...4).map { ScriptMargins.inset(safeArea: 47, margin: CGFloat($0) * 20) }
        XCTAssertEqual(noCutout, noCutout.sorted())
        XCTAssertEqual(notchSide, notchSide.sorted())
        XCTAssertEqual(Set(noCutout).count, 5, "every step must move the text")
        XCTAssertEqual(Set(notchSide).count, 5, "including on the notch side")
    }

    func testSafeAreaIsAlwaysHonouredUnderneath() {
        // Content can never be drawn under a cutout, whatever the margin.
        XCTAssertGreaterThanOrEqual(ScriptMargins.inset(safeArea: 47, margin: 0), 47)
        XCTAssertEqual(ScriptMargins.inset(safeArea: 47, margin: 20), 67)
    }

    func testTextIsNeverFlushAgainstTheGlass() {
        // A phone with no cutout reports zero insets — an iPhone SE in
        // landscape is the case that catches a pure safe-area rule.
        XCTAssertGreaterThanOrEqual(ScriptMargins.inset(safeArea: 0, margin: 0),
                                    ScriptMargins.minimumGap)
    }

    func testTheRailIsAddedOnTop() {
        // The rail is occupied space, not a margin — text must clear both.
        XCTAssertEqual(ScriptMargins.inset(safeArea: 0, margin: 8, rail: 56), 72)
        XCTAssertEqual(ScriptMargins.inset(safeArea: 47, margin: 8, rail: 56), 111)
    }

    func testNegativeInputsCannotPullTextOffScreen() {
        XCTAssertEqual(ScriptMargins.inset(safeArea: -10, margin: -10), ScriptMargins.minimumGap)
        XCTAssertEqual(ScriptMargins.inset(safeArea: 0, margin: 8, rail: -5), 16)
    }

    func testTheOfferedRangeContainsTheDefault() {
        XCTAssertTrue(ScriptMargins.range.contains(ScriptMargins.default))
    }

    // #24: at the maximum on a wide Mac window the text barely moved in,
    // because the margin was a point value sized for a phone. The maximum is
    // now a narrow column in the middle, under the lens.
    func testTheMaximumIsANarrowCentreColumnOnAWideWindow() {
        let width: CGFloat = 1400
        let side = ScriptMargins.inset(safeArea: 0, margin: ScriptMargins.range.upperBound,
                                       width: width, fontSize: 40)
        XCTAssertEqual(width - 2 * side, width * ScriptMargins.narrowestShare, accuracy: 0.001)
    }

    // The defect this replaced: the column was clamped to a fixed minimum, so
    // on an upright iPhone at a large font the slider stopped doing anything
    // part-way along. Every step must now narrow the column, on every screen.
    func testEveryStepNarrowsTheColumnOnEveryScreen() {
        let steps = stride(from: CGFloat(0), through: ScriptMargins.range.upperBound, by: 4)
        for width in stride(from: CGFloat(320), through: 2000, by: 40) {
            for fontSize in stride(from: CGFloat(16), through: 80, by: 8) {
                // Side safe areas and the rail only occur sideways, where the
                // screen is at least 568pt wide.
                let sides: [(CGFloat, CGFloat)] = width < 568
                    ? [(0, 0)] : [(0, 0), (62, 0), (0, 56), (62, 56)]
                for (safeArea, rail) in sides {
                    let columns = steps.map { margin -> CGFloat in
                        let side = ScriptMargins.inset(safeArea: safeArea, margin: margin, rail: rail,
                                                       width: width, fontSize: fontSize)
                        return width - 2 * side
                    }
                    for (wider, narrower) in zip(columns, columns.dropFirst()) {
                        XCTAssertLessThan(narrower, wider,
                            "dead step at width \(width), font \(fontSize), safe area \(safeArea), rail \(rail)")
                    }
                }
            }
        }
    }

    func testTheMaximumOnAnUprightIPhoneIsAReadableColumn() {
        // iPhone 15 Pro upright, large font: the column at 100% leaves room
        // for a long word, and is narrower than at 50%.
        let full = 393 - 2 * ScriptMargins.inset(safeArea: 0, margin: 80, width: 393, fontSize: 48)
        let half = 393 - 2 * ScriptMargins.inset(safeArea: 0, margin: 40, width: 393, fontSize: 48)
        XCTAssertEqual(full, 393 * ScriptMargins.widestShare, accuracy: 0.001)
        XCTAssertGreaterThan(half, full)
    }

    func testTheLabelIsAPercentOfTheRange() {
        XCTAssertEqual(ScriptMargins.percent(0), 0)
        XCTAssertEqual(ScriptMargins.percent(4), 5)
        XCTAssertEqual(ScriptMargins.percent(8), 10)
        XCTAssertEqual(ScriptMargins.percent(80), 100)
        XCTAssertEqual(ScriptMargins.percent(200), 100)
    }

    func testTheRailAndSafeAreaAreNotScaled() {
        XCTAssertEqual(ScriptMargins.inset(safeArea: 47, margin: 0, rail: 56, width: 1400), 47 + 56)
    }

    // MARK: - shifted

    func testShiftedAtZeroIsTheIdentity() {
        let sides: [(CGFloat, CGFloat)] = [(0, 0), (47, 47), (47, 0), (21, 59)]
        let widths: [CGFloat] = [393, 852, 1400]
        for width in widths {
            for margin in stride(from: CGFloat(0), through: ScriptMargins.range.upperBound, by: 20) {
                for (safeLeading, safeTrailing) in sides {
                    if width < 568, safeLeading != 0 || safeTrailing != 0 { continue }
                    let leading = ScriptMargins.inset(safeArea: safeLeading, margin: margin,
                                                     width: width, fontSize: 32)
                    let trailing = ScriptMargins.inset(safeArea: safeTrailing, margin: margin,
                                                      width: width, fontSize: 32)
                    let moved = ScriptMargins.shifted(
                        leading: leading, trailing: trailing,
                        minLeading: max(safeLeading, ScriptMargins.minimumGap),
                        minTrailing: max(safeTrailing, ScriptMargins.minimumGap),
                        position: 0)
                    XCTAssertEqual(moved.leading, leading, accuracy: 0.0001)
                    XCTAssertEqual(moved.trailing, trailing, accuracy: 0.0001)
                }
            }
        }
    }

    func testShiftedKeepsTheMinimumsAndColumnWidthAtEveryPosition() {
        let widths: [CGFloat] = [320, 393, 568, 852, 1024, 1400, 2000]
        let margins = stride(from: CGFloat(0), through: ScriptMargins.range.upperBound, by: 8)
        let positions = stride(from: CGFloat(-1), through: 1, by: 0.125)
        let sides: [(leading: CGFloat, trailing: CGFloat)] = [
            (0, 0), (47, 47), (47, 0), (0, 47), (62, 21),
        ]
        for width in widths {
            for margin in margins {
                for (safeLeading, safeTrailing) in sides {
                    if width < 568, safeLeading != 0 || safeTrailing != 0 { continue }
                    let leading = ScriptMargins.inset(safeArea: safeLeading, margin: margin,
                                                     width: width, fontSize: 32)
                    let trailing = ScriptMargins.inset(safeArea: safeTrailing, margin: margin,
                                                      width: width, fontSize: 32)
                    let minLeading = max(safeLeading, ScriptMargins.minimumGap)
                    let minTrailing = max(safeTrailing, ScriptMargins.minimumGap)
                    XCTAssertGreaterThanOrEqual(leading, minLeading, "input is meant to clear the minimum")
                    XCTAssertGreaterThanOrEqual(trailing, minTrailing, "input is meant to clear the minimum")
                    var previous: (leading: CGFloat, trailing: CGFloat)?
                    for position in positions {
                        let moved = ScriptMargins.shifted(
                            leading: leading, trailing: trailing,
                            minLeading: minLeading, minTrailing: minTrailing,
                            position: position)
                        let context = "width \(width), margin \(margin), sides \(safeLeading)/\(safeTrailing), position \(position)"
                        XCTAssertGreaterThanOrEqual(moved.leading, minLeading - 1e-9, context)
                        XCTAssertGreaterThanOrEqual(moved.trailing, minTrailing - 1e-9, context)
                        XCTAssertEqual(moved.leading + moved.trailing, leading + trailing,
                                       accuracy: 1e-9, "column width changed at \(context)")
                        if let previous = previous {
                            XCTAssertGreaterThanOrEqual(moved.leading + 1e-9, previous.leading,
                                                        "leading must not move back left at \(context)")
                            XCTAssertLessThanOrEqual(moved.trailing, previous.trailing + 1e-9,
                                                     "trailing must not move back right at \(context)")
                        }
                        previous = moved
                    }
                }
            }
        }
    }

    func testShiftedSpendsOnlyTheSpareRoomOnTheSideItMovesToward() {
        let left = ScriptMargins.shifted(leading: 100, trailing: 80,
                                         minLeading: 20, minTrailing: 20, position: -1)
        XCTAssertEqual(left.leading, 20)
        XCTAssertEqual(left.trailing, 160)
        let right = ScriptMargins.shifted(leading: 100, trailing: 80,
                                          minLeading: 20, minTrailing: 20, position: 1)
        XCTAssertEqual(right.leading, 160)
        XCTAssertEqual(right.trailing, 20)
        let half = ScriptMargins.shifted(leading: 100, trailing: 80,
                                         minLeading: 20, minTrailing: 20, position: 0.5)
        XCTAssertEqual(half.leading, 130)
        XCTAssertEqual(half.trailing, 50)
    }

    func testShiftedStaysPutWhenTheSideHasNoRoom() {
        // Already at the leading minimum: moving left has no travel, while
        // the room on the trailing side still lets it move right.
        let left = ScriptMargins.shifted(leading: 20, trailing: 80,
                                         minLeading: 20, minTrailing: 20, position: -1)
        XCTAssertEqual(left.leading, 20)
        XCTAssertEqual(left.trailing, 80)
        let right = ScriptMargins.shifted(leading: 20, trailing: 80,
                                          minLeading: 20, minTrailing: 20, position: 1)
        XCTAssertEqual(right.leading, 80)
        XCTAssertEqual(right.trailing, 20)
    }

    func testShiftedClampsThePositionToTheEnds() {
        let right = ScriptMargins.shifted(leading: 100, trailing: 80,
                                          minLeading: 20, minTrailing: 20, position: 1)
        let beyondRight = ScriptMargins.shifted(leading: 100, trailing: 80,
                                                minLeading: 20, minTrailing: 20, position: 4)
        XCTAssertEqual(beyondRight.leading, right.leading)
        XCTAssertEqual(beyondRight.trailing, right.trailing)
        let left = ScriptMargins.shifted(leading: 100, trailing: 80,
                                         minLeading: 20, minTrailing: 20, position: -1)
        let beyondLeft = ScriptMargins.shifted(leading: 100, trailing: 80,
                                               minLeading: 20, minTrailing: 20, position: -4)
        XCTAssertEqual(beyondLeft.leading, left.leading)
        XCTAssertEqual(beyondLeft.trailing, left.trailing)
    }

    // MARK: - LandscapeTextPosition

    func testCameraRelativePositionFollowsTheStripSide() {
        // Strip on the leading edge puts the camera on the right, so "toward
        // the camera" (+1 stored) is the right edge physically.
        XCTAssertEqual(LandscapeTextPosition.physical(stored: 1, stripOnLeading: true), 1)
        XCTAssertEqual(LandscapeTextPosition.physical(stored: -0.5, stripOnLeading: true), -0.5)
        // Strip trailing puts the camera on the left, so the sign flips.
        XCTAssertEqual(LandscapeTextPosition.physical(stored: 1, stripOnLeading: false), -1)
        XCTAssertEqual(LandscapeTextPosition.physical(stored: -0.5, stripOnLeading: false), 0.5)
    }

    func testCameraRelativeAndPhysicalRoundTripForBothStripSides() {
        for stripOnLeading in [true, false] {
            for stored in [CGFloat(-1), -0.4, 0, 0.4, 1] {
                let physical = LandscapeTextPosition.physical(
                    stored: stored, stripOnLeading: stripOnLeading)
                XCTAssertEqual(LandscapeTextPosition.stored(
                    physical: physical, stripOnLeading: stripOnLeading),
                               stored, accuracy: 0.0001)
            }
        }
    }
}
