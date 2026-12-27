import XCTest
import SwiftUI
@testable import Cue

/// The reading line's position, which is the setting users complained was
/// lying to them: the slider offered values the line could not take.
final class ReadingLineTests: XCTestCase {

    // A 17 Pro in portrait: 874pt of screen, a 59pt safe area for the
    // Dynamic Island, 34pt for the home indicator.
    private let fullHeight: CGFloat = 967
    private let topInset: CGFloat = 59
    private let fontSize: CGFloat = 32

    /// The home indicator, and nothing else — the reading line is allowed to
    /// run behind the bottom chrome. See `testTheLineMayRunBehindTheBottomChrome`.
    private let bottomInset: CGFloat = 34

    private func y(_ fraction: Double) -> CGFloat {
        PrompterView.cueY(fraction: fraction, fullHeight: fullHeight,
                          topInset: topInset, bottomInset: bottomInset, fontSize: fontSize)
    }

    func testZeroPutsTheLineAsHighAsItCanPhysicallyGo() {
        // Clear of the safe area, plus enough for the word centred on the
        // line not to be clipped by the Dynamic Island.
        XCTAssertEqual(y(0), topInset + fontSize * 0.75, accuracy: 0.001)
    }

    func testEveryStepOfTheSliderMovesTheLine() {
        // The bug this replaced: the setting was a fraction of the *screen*,
        // so everything below the safe area produced the same position and
        // the top of the slider's travel did nothing at all. On a 17 Pro that
        // was the first 8.6% of it.
        var previous = y(0)
        for step in stride(from: 0.05, through: 1.0, by: 0.05) {
            let current = y(step)
            XCTAssertGreaterThan(current, previous, "nothing moved between \(step - 0.05) and \(step)")
            previous = current
        }
    }

    func testTheSameNumberMeansTheSameThingOnEveryDevice() {
        // Halfway down the band is halfway down the band, whether or not the
        // phone has a Dynamic Island — which a fraction of screen height
        // could never promise.
        let island = PrompterView.cueY(fraction: 0.5, fullHeight: fullHeight, topInset: 59, bottomInset: bottomInset, fontSize: fontSize)
        let noIsland = PrompterView.cueY(fraction: 0.5, fullHeight: fullHeight, topInset: 20, bottomInset: bottomInset, fontSize: fontSize)
        let islandBand = island - PrompterView.cueY(fraction: 0, fullHeight: fullHeight, topInset: 59, bottomInset: bottomInset, fontSize: fontSize)
        let plainBand = noIsland - PrompterView.cueY(fraction: 0, fullHeight: fullHeight, topInset: 20, bottomInset: bottomInset, fontSize: fontSize)
        let islandFull = PrompterView.cueY(fraction: 1, fullHeight: fullHeight, topInset: 59, bottomInset: bottomInset, fontSize: fontSize)
            - PrompterView.cueY(fraction: 0, fullHeight: fullHeight, topInset: 59, bottomInset: bottomInset, fontSize: fontSize)
        let plainFull = PrompterView.cueY(fraction: 1, fullHeight: fullHeight, topInset: 20, bottomInset: bottomInset, fontSize: fontSize)
            - PrompterView.cueY(fraction: 0, fullHeight: fullHeight, topInset: 20, bottomInset: bottomInset, fontSize: fontSize)
        XCTAssertEqual(islandBand / islandFull, 0.5, accuracy: 0.001)
        XCTAssertEqual(plainBand / plainFull, 0.5, accuracy: 0.001)
    }

    func testLargerTypeNeedsMoreClearance() {
        // The word is centred on the line, so a bigger script has to start
        // lower or the Dynamic Island clips it.
        XCTAssertGreaterThan(
            PrompterView.cueY(fraction: 0, fullHeight: fullHeight, topInset: topInset, bottomInset: bottomInset, fontSize: 64),
            PrompterView.cueY(fraction: 0, fullHeight: fullHeight, topInset: topInset, bottomInset: bottomInset, fontSize: 20)
        )
    }

    func testDraggingAndTheSettingAgree() {
        // Dragging the line puts it under the finger, and the setting that
        // results puts it back in the same place.
        for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let position = y(fraction)
            let round = PrompterView.cueFraction(
                y: position, fullHeight: fullHeight, topInset: topInset,
                bottomInset: bottomInset, fontSize: fontSize)
            XCTAssertEqual(round, fraction, accuracy: 0.001)
        }
    }

    func testDragsBeyondTheBandAreClamped() {
        XCTAssertEqual(PrompterView.cueFraction(y: -400, fullHeight: fullHeight, topInset: topInset, bottomInset: bottomInset, fontSize: fontSize), 0)
        XCTAssertEqual(PrompterView.cueFraction(y: 9999, fullHeight: fullHeight, topInset: topInset, bottomInset: bottomInset, fontSize: fontSize), 1)
    }

    func testADegenerateLayoutCannotProduceANonsensePosition() {
        // Before the first layout pass there is no height to work from.
        let collapsed = PrompterView.cueY(fraction: 0.5, fullHeight: 0, topInset: 0, bottomInset: 0, fontSize: fontSize)
        XCTAssertEqual(collapsed, fontSize * 0.75, accuracy: 0.001)
        XCTAssertEqual(PrompterView.cueFraction(y: 10, fullHeight: 0, topInset: 0, bottomInset: 0, fontSize: fontSize), 0)
    }

    func testChromeAboveTheLineRaisesItsHighestPosition() {
        // Landscape docks the status bar at the true top, so the line's
        // highest position has to start below it — not merely below the safe
        // area. This is what the old 0.34 landscape floor was guarding, and
        // dropping that floor without replacing the guard scrolled the script
        // behind the bar at 0%.
        let portrait = PrompterView.cueY(
            fraction: 0, fullHeight: fullHeight, topInset: topInset,
            bottomInset: bottomInset, fontSize: fontSize)
        let landscape = PrompterView.cueY(
            fraction: 0, fullHeight: fullHeight, topInset: topInset + 48,
            bottomInset: bottomInset, fontSize: fontSize)
        XCTAssertEqual(landscape - portrait, 48, accuracy: 0.001)
    }

    func testTheBandNarrowsRatherThanInvertingWhenChromeIsDeep() {
        // A short landscape screen with timing shown: the top chrome can eat
        // most of the height. The band must collapse to a point rather than
        // run backwards, or 0% would sit below 100%.
        let squashed = PrompterView.cueY(fraction: 0, fullHeight: 200, topInset: 190, bottomInset: 0, fontSize: fontSize)
        let squashedEnd = PrompterView.cueY(fraction: 1, fullHeight: 200, topInset: 190, bottomInset: 0, fontSize: fontSize)
        XCTAssertEqual(squashed, squashedEnd, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(squashedEnd, squashed)
    }

    // MARK: - What the line has to clear

    // These are the tests that were missing. `cueY` was covered, but nothing
    // checked what the view *fed* it, and that is where the landscape bug
    // was: at 0% the script scrolled behind the landscape status bar.

    func testPortraitOnlyHasToClearTheSafeArea() {
        XCTAssertEqual(
            PrompterView.readingLineTopInset(safeAreaTop: 59, isLandscape: false, showsTiming: true),
            59
        )
    }

    func testLandscapeAlsoHasToClearTheBarDockedAtTheTop() {
        // Landscape docks the status bar at the true top. Clearing only the
        // safe area there puts the reading line behind it — which is what the
        // old 0.34 landscape floor had been quietly guarding against, and what
        // removing that floor reintroduced.
        XCTAssertEqual(
            PrompterView.readingLineTopInset(safeAreaTop: 0, isLandscape: true, showsTiming: false),
            PrompterView.landscapeBarHeight
        )
    }

    func testShowingTimingMakesTheLandscapeBarTallerAndTheLineLower() {
        let without = PrompterView.readingLineTopInset(safeAreaTop: 0, isLandscape: true, showsTiming: false)
        let with = PrompterView.readingLineTopInset(safeAreaTop: 0, isLandscape: true, showsTiming: true)
        XCTAssertGreaterThan(with, without, "the timing row adds a line to the bar")
        XCTAssertEqual(with, PrompterView.landscapeBarHeightWithTiming)
    }

    func testTheHighestLineInLandscapeSitsBelowTheBarAndItsOwnType() {
        // End to end, the way the view composes it: nothing of the active
        // word may overlap the bar.
        let top = PrompterView.readingLineTopInset(safeAreaTop: 0, isLandscape: true, showsTiming: true)
        let highest = PrompterView.cueY(fraction: 0, fullHeight: 390, topInset: top, bottomInset: bottomInset, fontSize: fontSize)
        XCTAssertGreaterThan(
            highest - fontSize * 0.6, PrompterView.landscapeBarHeightWithTiming,
            "the top of the word must clear the bar, not just its centre"
        )
    }

    // MARK: - How far down the line may go

    func testTheBottomEndIsTheSafeAreaInBothOrientations() {
        // Deliberately not symmetric with the top, and the asymmetry is the
        // point: top chrome covers script not yet read, so a line underneath
        // it is unusable; bottom chrome covers script already spoken, so a
        // line behind it costs nothing.
        XCTAssertEqual(PrompterView.readingLineBottomInset(safeAreaBottom: 34), 34)
        XCTAssertEqual(PrompterView.readingLineBottomInset(safeAreaBottom: 21), 21)
    }

    func testTheLineMayRunBehindTheBottomChrome() {
        // Approved on a device after seeing it: in portrait the line passes
        // behind the control panel at the bottom of its travel. The earlier
        // rule stopped it above the panel, and stopping it there is what this
        // test exists to prevent being reinstated.
        let panelHeight: CGFloat = 134
        let lowest = PrompterView.readingLineBand(
            fullHeight: fullHeight, topInset: topInset,
            bottomInset: bottomInset, fontSize: fontSize
        ).lowest
        XCTAssertGreaterThan(
            lowest, fullHeight - bottomInset - panelHeight,
            "the line must be able to travel into the space the control panel occupies"
        )
    }

    func testTheLineStillStopsShortOfTheHomeIndicator() {
        // Full range is not the same as off the screen: the word is centred
        // on the line, so its underside still has to clear the safe area.
        let lowest = PrompterView.readingLineBand(
            fullHeight: fullHeight, topInset: topInset,
            bottomInset: bottomInset, fontSize: fontSize
        ).lowest
        XCTAssertLessThanOrEqual(lowest + fontSize * 0.6, fullHeight - bottomInset + fontSize * 0.2)
    }

    func testTheBandSpansNearlyTheWholeScreen() {
        let band = PrompterView.readingLineBand(
            fullHeight: fullHeight, topInset: topInset,
            bottomInset: bottomInset, fontSize: fontSize)
        XCTAssertGreaterThan(
            (band.lowest - band.highest) / fullHeight, 0.8,
            "the slider should reach most of the screen, not a fraction of it"
        )
    }

    func testLandscapeUsesTheWholeBandAtBothEnds() {
        // End to end in landscape: highest clears the top bar, lowest clears
        // only the home indicator, and the two are not the same place.
        let top = PrompterView.readingLineTopInset(safeAreaTop: 0, isLandscape: true, showsTiming: true)
        let bottom = PrompterView.readingLineBottomInset(safeAreaBottom: 21)
        let band = PrompterView.readingLineBand(
            fullHeight: 402, topInset: top, bottomInset: bottom, fontSize: fontSize)
        XCTAssertGreaterThan(band.lowest - band.highest, 200, "the band must span most of a landscape screen")
    }

    // MARK: - In the picture frame (phones)

    // The script's space is the recorded picture, not the screen. These feed
    // the same statics the view uses with real frames, and pin the end the
    // slider could drive the line out of the picture from.

    private func frame(_ w: CGFloat, _ h: CGFloat,
                       top: CGFloat = 0, bottom: CGFloat = 0, side: CGFloat = 0,
                       railOnLeading: Bool = false) -> PrompterFrame {
        PrompterFrame.make(
            fullSize: CGSize(width: w, height: h),
            safeArea: EdgeInsets(top: top, leading: side, bottom: bottom, trailing: side),
            railOnLeading: railOnLeading)
    }

    func testTheChipRowClearanceDependsOnTheTimingRow() {
        // Landscape keeps the top row, so the timing row still costs clearance.
        let f = frame(852, 393, bottom: 21, side: 59)
        let without = PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: false)
        let with = PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: true)
        XCTAssertEqual(without, PrompterView.chipClearance)
        XCTAssertEqual(with, PrompterView.chipClearanceWithTiming)
        XCTAssertGreaterThan(with, without, "the timing row makes the chip taller")
        // Portrait with a strip has nothing in the top row any more.
        let portrait = frame(393, 852, top: 59, bottom: 34)
        XCTAssertEqual(PrompterView.pictureReadingLineTopInset(frame: portrait, showsTiming: false), 0)
        XCTAssertEqual(PrompterView.pictureReadingLineTopInset(frame: portrait, showsTiming: true), 0)
    }

    func testPortraitWithAStripDoesNotChargeTheTopSafeArea() {
        // The picture starts below the island and the status chip has moved to
        // the bottom, so the line may start at the picture's top edge: the
        // 59 pt island must not be charged to it a second time.
        let f = frame(393, 852, top: 59, bottom: 34)
        XCTAssertEqual(PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: false), 0)
        XCTAssertEqual(PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: true), 0)
    }

    func testTheFallbackNeverScrollsUnderTheIsland() {
        // Picture == screen: a deep cutout may exceed the chip clearance, and
        // the line must still start below it.
        let f = frame(375, 667, top: 100)
        let top = PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: false)
        XCTAssertGreaterThanOrEqual(top, f.safeOverlap.top)
        XCTAssertGreaterThan(top, PrompterView.chipClearance)
    }

    func testTheBottomInsetClearsTheBottomChipInPortraitAndTheHomeIndicatorInLandscape() {
        // Portrait: the whole bottom row, so the taller chip and its padding.
        XCTAssertEqual(PrompterView.pictureReadingLineBottomInset(
            frame: frame(393, 852, top: 59, bottom: 34), showsTiming: true),
            PrompterView.statusChipHeight(showsTiming: true) + PrompterView.chipBottomPadding,
            accuracy: 1e-9)
        XCTAssertEqual(PrompterView.pictureReadingLineBottomInset(
            frame: frame(393, 852, top: 59, bottom: 34), showsTiming: false),
            PrompterView.statusChipHeight(showsTiming: false) + PrompterView.chipBottomPadding,
            accuracy: 1e-9)
        XCTAssertGreaterThan(PrompterView.statusChipHeight(showsTiming: false),
                             PrompterView.utilityChipHeight,
                             "the status chip is the taller of the two, so it sets the row")
        XCTAssertEqual(PrompterView.pictureReadingLineBottomInset(
            frame: frame(852, 393, bottom: 21, side: 59), showsTiming: true), 21, accuracy: 1e-9)
        // The fallback keeps the chip top-right, so a 16:9 portrait still
        // clears only the home indicator (which it may not even reach).
        XCTAssertEqual(PrompterView.pictureReadingLineBottomInset(
            frame: frame(375, 667, top: 20), showsTiming: true), 0, accuracy: 1e-9)
    }

    func testTheLowestLineStaysInsideThePictureInEveryCase() {
        // The line is drawn `readingLineDrop` under `cueY`. At 100% both it
        // and the row it marks must still be inside the picture, in portrait,
        // landscape, the fallback and at the largest and smallest type.
        let frames = [
            frame(393, 852, top: 59, bottom: 34),
            frame(852, 393, bottom: 21, side: 59),
            frame(375, 667, top: 20),
            frame(667, 375),
        ]
        for f in frames {
            for font: CGFloat in [20, 32, 64] {
                let top = PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: true)
                let bottom = PrompterView.pictureReadingLineBottomInset(frame: f, showsTiming: true)
                let y = PrompterView.cueY(fraction: 1, fullHeight: f.picture.height,
                                          topInset: top, bottomInset: bottom, fontSize: font)
                XCTAssertGreaterThanOrEqual(y, 0, "\(f.picture) font \(font)")
                XCTAssertLessThanOrEqual(
                    y + PrompterView.readingLineDrop(fontSize: font), f.picture.height - bottom,
                    "the drawn line leaves the picture: \(f.picture) font \(font)")
            }
        }
    }

    func testTheHighestLineClearsTheChipRowInPictureSpace() {
        let f = frame(852, 393, bottom: 21, side: 59)
        let top = PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: true)
        let y = PrompterView.cueY(fraction: 0, fullHeight: f.picture.height,
                                  topInset: top, bottomInset: 21, fontSize: fontSize)
        XCTAssertGreaterThan(y - fontSize * 0.6, PrompterView.chipClearanceWithTiming,
                             "the top of the word must clear the chips, not just its centre")
    }

    // MARK: - Script insets in the script space

    // On a phone the script's layout space is the full screen width and the
    // picture's height, so the column may slide toward the camera's black
    // band. `PrompterView.scriptInsets` is the pure function the view uses;
    // these sweep it across real devices, both strip sides, every position
    // and the margins the reader can choose.

    private struct PhoneCase {
        let name: String
        let frame: PrompterFrame
        let safe: EdgeInsets
    }

    private func phoneCases() -> [PhoneCase] {
        var cases: [PhoneCase] = []
        let landscapeScreens: [(name: String, width: CGFloat, height: CGFloat, side: CGFloat, bottom: CGFloat)] = [
            ("17 Pro", 874, 402, 62, 21),
            ("13 mini", 812, 375, 50, 21),
            ("SE", 667, 375, 0, 0)
        ]
        for screen in landscapeScreens {
            for rail in [true, false] {
                let safe = EdgeInsets(top: 0, leading: screen.side, bottom: screen.bottom, trailing: screen.side)
                let f = PrompterFrame.make(
                    fullSize: CGSize(width: screen.width, height: screen.height),
                    safeArea: safe, railOnLeading: rail)
                cases.append(PhoneCase(name: "\(screen.name) stripLeading=\(rail)", frame: f, safe: safe))
            }
        }
        for rail in [true, false] {
            let safe = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
            let f = PrompterFrame.make(
                fullSize: CGSize(width: 402, height: 874), safeArea: safe, railOnLeading: rail)
            cases.append(PhoneCase(name: "portrait stripLeading=\(rail)", frame: f, safe: safe))
        }
        return cases
    }

    /// The minimums the plan gives for the column: the camera side of a
    /// landscape strip phone may reach that side's safe area; the strip side
    /// stays clear of the strip by 8pt; everywhere else only the safe area
    /// (or the 8pt gap) applies.
    private func allowedMinimums(for frame: PrompterFrame, safe: EdgeInsets) -> (leading: CGFloat, trailing: CGFloat) {
        if frame.isLandscape, let strip = frame.strip {
            let stripWidth = strip.width
            let stripMinimum = stripWidth + ScriptMargins.minimumGap
            let cameraMinimum = frame.stripOnLeading
                ? max(safe.trailing, ScriptMargins.minimumGap)
                : max(safe.leading, ScriptMargins.minimumGap)
            return frame.stripOnLeading
                ? (stripMinimum, cameraMinimum)
                : (cameraMinimum, stripMinimum)
        }
        return (max(safe.leading, ScriptMargins.minimumGap),
                max(safe.trailing, ScriptMargins.minimumGap))
    }

    func testScriptInsetsStayInsideTheAllowedBounds() {
        let fontSize: CGFloat = 32
        for c in phoneCases() {
            let mins = allowedMinimums(for: c.frame, safe: c.safe)
            var widths: [CGFloat] = []
            for margin in [0, 8, 64, 80] as [CGFloat] {
                var widthByPosition: [CGFloat] = []
                for position in [-1, 0, 1] as [CGFloat] {
                    let insets = PrompterView.scriptInsets(
                        frame: c.frame, safeArea: c.safe, margin: margin,
                        position: position, fontSize: fontSize,
                        railOnLeading: c.frame.stripOnLeading, usesPictureFrame: true)
                    let what = "\(c.name) margin \(margin) position \(position)"
                    let fullW = c.frame.fullSize.width
                    XCTAssertGreaterThanOrEqual(insets.leading, mins.leading - 1e-6, "leading bound \(what)")
                    XCTAssertGreaterThanOrEqual(insets.trailing, mins.trailing - 1e-6, "trailing bound \(what)")
                    XCTAssertGreaterThanOrEqual(insets.leading, 0, "off the left edge \(what)")
                    XCTAssertGreaterThanOrEqual(insets.trailing, 0, "off the right edge \(what)")
                    let column = fullW - insets.leading - insets.trailing
                    XCTAssertGreaterThan(column, 0, "empty column \(what)")
                    widthByPosition.append(column)
                    // The column never reaches the strip.
                    if c.frame.isLandscape, let strip = c.frame.strip {
                        if c.frame.stripOnLeading {
                            XCTAssertGreaterThanOrEqual(
                                insets.leading, strip.maxX + ScriptMargins.minimumGap - 1e-6,
                                "column reaches the leading strip \(what)")
                        } else {
                            let columnMaxX = fullW - insets.trailing
                            XCTAssertLessThanOrEqual(
                                columnMaxX, strip.minX - ScriptMargins.minimumGap + 1e-6,
                                "column reaches the trailing strip \(what)")
                        }
                    }
                }
                XCTAssertEqual(widthByPosition[0], widthByPosition[1], accuracy: 1e-6,
                               "shifting must keep the width (\(c.name), margin \(margin))")
                XCTAssertEqual(widthByPosition[1], widthByPosition[2], accuracy: 1e-6,
                               "shifting must keep the width (\(c.name), margin \(margin))")
                widths.append(widthByPosition[1])
            }
            for i in 1..<widths.count {
                XCTAssertLessThanOrEqual(widths[i], widths[i - 1] + 1e-6,
                                         "a larger margin must not widen the column (\(c.name))")
            }
        }
    }

    func testScriptInsetsStayInsideTheAllowedBoundsOnIPadAndMac() {
        let fontSize: CGFloat = 32
        let screens: [(name: String, size: CGSize, safe: EdgeInsets)] = [
            ("iPad landscape", CGSize(width: 1024, height: 768),
             EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
            ("iPad portrait", CGSize(width: 768, height: 1024),
             EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
            ("iPad Pro landscape", CGSize(width: 1366, height: 1024),
             EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
            ("Mac landscape", CGSize(width: 1440, height: 900),
             EdgeInsets(top: 24, leading: 0, bottom: 0, trailing: 0)),
            ("Mac portrait", CGSize(width: 900, height: 1440),
             EdgeInsets(top: 24, leading: 0, bottom: 0, trailing: 0))
        ]
        for screen in screens {
            for railOnLeading in [true, false] {
                let f = PrompterFrame.fullScreen(
                    fullSize: screen.size, safeArea: screen.safe, railOnLeading: railOnLeading)
                let railLeading = f.isLandscape && railOnLeading ? PrompterView.railWidth : 0
                let railTrailing = f.isLandscape && !railOnLeading ? PrompterView.railWidth : 0
                let minLeading = max(screen.safe.leading, ScriptMargins.minimumGap) + railLeading
                let minTrailing = max(screen.safe.trailing, ScriptMargins.minimumGap) + railTrailing
                for margin in [0, 8, 64, 80] as [CGFloat] {
                    var widths: [CGFloat] = []
                    for position in [-1, 0, 1] as [CGFloat] {
                        let insets = PrompterView.scriptInsets(
                            frame: f, safeArea: screen.safe, margin: margin,
                            position: position, fontSize: fontSize,
                            railOnLeading: railOnLeading, usesPictureFrame: false)
                        let what = "\(screen.name) railLeading \(railOnLeading) margin \(margin) position \(position)"
                        XCTAssertGreaterThanOrEqual(insets.leading, minLeading - 1e-6, "leading bound \(what)")
                        XCTAssertGreaterThanOrEqual(insets.trailing, minTrailing - 1e-6, "trailing bound \(what)")
                        XCTAssertGreaterThanOrEqual(insets.leading, 0, "off the left edge \(what)")
                        XCTAssertGreaterThanOrEqual(insets.trailing, 0, "off the right edge \(what)")
                        let column = screen.size.width - insets.leading - insets.trailing
                        XCTAssertGreaterThan(column, 0, "empty column \(what)")
                        widths.append(column)
                    }
                    XCTAssertEqual(widths[0], widths[1], accuracy: 1e-6,
                                   "shifting must keep the width (\(screen.name), margin \(margin))")
                    XCTAssertEqual(widths[1], widths[2], accuracy: 1e-6,
                                   "shifting must keep the width (\(screen.name), margin \(margin))")
                }
            }
        }
    }

    func testPhoneLandscapeDefaultColumnAnchorsToTheCameraSideSafeArea() {
        let screens: [(name: String, width: CGFloat, height: CGFloat, side: CGFloat, bottom: CGFloat)] = [
            ("17 Pro", 874, 402, 62, 21),
            ("13 mini", 812, 375, 50, 21)
        ]
        for screen in screens {
            for railOnLeading in [true, false] {
                let safe = EdgeInsets(top: 0, leading: screen.side, bottom: screen.bottom, trailing: screen.side)
                let f = PrompterFrame.make(
                    fullSize: CGSize(width: screen.width, height: screen.height),
                    safeArea: safe, railOnLeading: railOnLeading)
                XCTAssertNotNil(f.strip, "\(screen.name) has a strip")
                // Phone landscape default: margin 64, camera-relative +1.
                let position = LandscapeTextPosition.physical(stored: 1, stripOnLeading: f.stripOnLeading)
                let insets = PrompterView.scriptInsets(
                    frame: f, safeArea: safe, margin: 64, position: position,
                    fontSize: 32, railOnLeading: railOnLeading, usesPictureFrame: true)
                let what = "\(screen.name) stripLeading=\(railOnLeading)"
                if f.stripOnLeading {
                    // Strip leading: camera trailing. The column's far edge is
                    // the camera-side safe area, not the picture's black band
                    // boundary, and its near edge stays clear of the strip.
                    XCTAssertEqual(insets.trailing, max(safe.trailing, ScriptMargins.minimumGap),
                                   accuracy: 1e-9, "camera-side safe area (\(what))")
                    XCTAssertGreaterThanOrEqual(insets.leading, f.picture.minX + ScriptMargins.minimumGap - 1e-6,
                                                 "strip side clear (\(what))")
                } else {
                    XCTAssertEqual(insets.leading, max(safe.leading, ScriptMargins.minimumGap),
                                   accuracy: 1e-9, "camera-side safe area (\(what))")
                    XCTAssertGreaterThanOrEqual(insets.trailing,
                                                 f.fullSize.width - f.picture.maxX + ScriptMargins.minimumGap - 1e-6,
                                                 "strip side clear (\(what))")
                }
            }
        }
    }

    func testScriptInsetsAtPositionZeroMatchTheOldNumbersInPortraitAndOnIPad() {
        let fontSize: CGFloat = 32
        // Portrait phone with a strip: today's picture-width inset, with no
        // rail and the picture spanning the width.
        let portraitSafe = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        let portrait = PrompterFrame.make(
            fullSize: CGSize(width: 402, height: 874), safeArea: portraitSafe, railOnLeading: false)
        for margin in [0, 8, 64, 80] as [CGFloat] {
            let old = ScriptMargins.inset(
                safeArea: 0, margin: margin, rail: 0,
                width: portrait.picture.width, fontSize: fontSize)
            let insets = PrompterView.scriptInsets(
                frame: portrait, safeArea: portraitSafe, margin: margin, position: 0,
                fontSize: fontSize, railOnLeading: false, usesPictureFrame: true)
            XCTAssertEqual(insets.leading, old + portrait.picture.minX, accuracy: 1e-9)
            XCTAssertEqual(insets.trailing,
                           old + (portrait.fullSize.width - portrait.picture.maxX), accuracy: 1e-9)
        }
        // iPad and Mac full screen: today's two insets, rail included in
        // landscape. Position 0 must be the identity.
        let ipadScreens: [(CGSize, EdgeInsets)] = [
            (CGSize(width: 1024, height: 768), EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
            (CGSize(width: 1366, height: 1024), EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0))
        ]
        for (size, safe) in ipadScreens {
            for railOnLeading in [true, false] {
                let f = PrompterFrame.fullScreen(fullSize: size, safeArea: safe, railOnLeading: railOnLeading)
                for margin in [0, 8, 64, 80] as [CGFloat] {
                    let oldLeading = ScriptMargins.inset(
                        safeArea: safe.leading, margin: margin,
                        rail: f.isLandscape && railOnLeading ? PrompterView.railWidth : 0,
                        width: f.picture.width, fontSize: fontSize)
                    let oldTrailing = ScriptMargins.inset(
                        safeArea: safe.trailing, margin: margin,
                        rail: f.isLandscape && !railOnLeading ? PrompterView.railWidth : 0,
                        width: f.picture.width, fontSize: fontSize)
                    let insets = PrompterView.scriptInsets(
                        frame: f, safeArea: safe, margin: margin, position: 0,
                        fontSize: fontSize, railOnLeading: railOnLeading, usesPictureFrame: false)
                    XCTAssertEqual(insets.leading, oldLeading, accuracy: 1e-9)
                    XCTAssertEqual(insets.trailing, oldTrailing, accuracy: 1e-9)
                }
            }
        }
    }

    func testFallbackKeepsTodaysRailWidthBaseAndClearsOnlyTheSafeArea() {
        let safe = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
        for rail in [true, false] {
            let f = PrompterFrame.make(
                fullSize: CGSize(width: 667, height: 375), safeArea: safe, railOnLeading: rail)
            XCTAssertTrue(f.isFallback, "the SE has no room for a strip")
            let insets = PrompterView.scriptInsets(
                frame: f, safeArea: safe, margin: 0, position: 0,
                fontSize: 32, railOnLeading: rail, usesPictureFrame: true)
            let old = ScriptMargins.inset(
                safeArea: max(f.safeOverlap.leading, f.safeOverlap.trailing), margin: 0,
                rail: PrompterView.railWidth, width: f.picture.width, fontSize: 32)
            XCTAssertEqual(insets.leading, old + f.picture.minX, accuracy: 1e-6)
            XCTAssertEqual(insets.trailing,
                           old + (f.fullSize.width - f.picture.maxX), accuracy: 1e-6)
        }
    }

    func testTheScriptColumnAtCentreNoLongerClearsAVerticalChipColumn() {
        // Portrait with a strip is unchanged: symmetric insets, margin base.
        let portraitSafe = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        let portrait = PrompterFrame.make(
            fullSize: CGSize(width: 393, height: 852), safeArea: portraitSafe, railOnLeading: false)
        let pPortrait = PrompterView.scriptInsets(
            frame: portrait, safeArea: portraitSafe, margin: 0, position: 0,
            fontSize: 32, railOnLeading: false, usesPictureFrame: true)
        XCTAssertEqual(pPortrait.leading, pPortrait.trailing, accuracy: 1e-9)
        XCTAssertEqual(pPortrait.leading,
                       ScriptMargins.inset(safeArea: 0, margin: 0, rail: 0,
                                           width: portrait.picture.width, fontSize: 32),
                       accuracy: 1e-9)
        // Landscape with a strip: at position 0 the column is centred on the
        // picture and spans the picture width less the fixed gaps — there is
        // no 60pt vertical chip column to clear any more.
        let landscapeSafe = EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        let landscape = frame(852, 393, bottom: 21, side: 59, railOnLeading: false)
        let pLandscape = PrompterView.scriptInsets(
            frame: landscape, safeArea: landscapeSafe, margin: 0, position: 0,
            fontSize: 32, railOnLeading: false, usesPictureFrame: true)
        XCTAssertEqual(pLandscape.leading, pLandscape.trailing, accuracy: 1e-9)
        XCTAssertEqual(pLandscape.leading, landscape.picture.minX + 8, accuracy: 1e-9,
                       "the fixed gap, not a vertical chip column, is all it clears")
        XCTAssertEqual(852 - pLandscape.leading - pLandscape.trailing,
                       landscape.picture.width - 16, accuracy: 1e-9)
    }

    // MARK: - Utility chip placement (phones)

    func testUtilityChipSitsAtTheBottomTrailingInPortraitWithAStrip() throws {
        for size in [CGSize(width: 393, height: 852), CGSize(width: 430, height: 932)] {
            let f = PrompterFrame.make(
                fullSize: size,
                safeArea: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0),
                railOnLeading: false)
            let chip = try XCTUnwrap(PrompterView.utilityChipRect(frame: f), "\(size)")
            XCTAssertTrue(chip.minX >= 0 && chip.maxX <= f.picture.width, "inside the picture \(size)")
            XCTAssertTrue(chip.minY >= 0 && chip.maxY <= f.picture.height, "inside the picture \(size)")
            XCTAssertEqual(chip.maxX, f.picture.width - PrompterView.chipEdgePadding, accuracy: 1e-9)
            XCTAssertEqual(chip.maxY, f.picture.height - PrompterView.chipBottomPadding, accuracy: 1e-9)
            if let strip = f.strip {
                let chipOnScreen = chip.offsetBy(dx: f.picture.minX, dy: f.picture.minY)
                XCTAssertFalse(chipOnScreen.intersects(strip), "the chip must stay out of the take-button strip")
            }
        }
    }

    func testUtilityChipSitsHorizontallyAtTheTopOnTheStripSide() throws {
        for railOnLeading in [true, false] {
            let f = frame(874, 402, bottom: 21, side: 62, railOnLeading: railOnLeading)
            let chip = try XCTUnwrap(PrompterView.utilityChipRect(frame: f), "railOnLeading \(railOnLeading)")
            XCTAssertEqual(chip.width, PrompterView.utilityChipWidth, accuracy: 1e-9)
            XCTAssertEqual(chip.height, PrompterView.utilityChipHeight, accuracy: 1e-9)
            XCTAssertEqual(chip.minY, PrompterView.chipTopPadding, accuracy: 1e-9)
            XCTAssertTrue(chip.minX >= 0 && chip.maxX <= f.picture.width, "inside the picture")
            XCTAssertTrue(chip.minY >= 0 && chip.maxY <= f.picture.height, "inside the picture")
            XCTAssertLessThan(chip.midY, f.picture.height / 2, "top row")
            if railOnLeading {
                XCTAssertEqual(chip.minX, PrompterView.chipEdgePadding, accuracy: 1e-9,
                               "top-left on a leading strip")
                XCTAssertLessThan(chip.midX, f.picture.width / 2, "strip-side half")
            } else {
                XCTAssertEqual(chip.maxX, f.picture.width - PrompterView.chipEdgePadding, accuracy: 1e-9,
                               "top-right on a trailing strip")
                XCTAssertGreaterThan(chip.midX, f.picture.width / 2, "strip-side half")
            }
            if let strip = f.strip {
                let chipOnScreen = chip.offsetBy(dx: f.picture.minX, dy: f.picture.minY)
                XCTAssertFalse(chipOnScreen.intersects(strip), "the chip must not sit in the black strip")
            }
        }
    }

    func testUtilityChipKeepsTheLegacyTopRightInTheFallback() {
        let f = PrompterFrame.make(
            fullSize: CGSize(width: 375, height: 667),
            safeArea: EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0),
            railOnLeading: false)
        XCTAssertNil(PrompterView.utilityChipRect(frame: f),
                     "the fallback keeps the chip in the top row, so no bottom/side rect is computed")
    }

    // MARK: - Status chip placement (phones)

    // The owner asked for the "timer" to come down when the phone is upright,
    // so in portrait the status chip shares the utility chip's bottom row.
    // These use the real devices' geometry, and pin the pure function the view
    // places the chip with.

    func testStatusChipSharesTheBottomRowInPortraitWithAStrip() throws {
        for size in [CGSize(width: 393, height: 852), CGSize(width: 430, height: 932)] {
            let f = PrompterFrame.make(
                fullSize: size,
                safeArea: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0),
                railOnLeading: false)
            XCTAssertFalse(f.isFallback, "a modern phone has room for the strip: \(size)")
            let utility = try XCTUnwrap(PrompterView.utilityChipRect(frame: f), "\(size)")
            for showsTiming in [false, true] {
                let chip = PrompterView.statusChipRect(frame: f, showsTiming: showsTiming)
                let what = "\(size) showsTiming \(showsTiming)"
                XCTAssertTrue(chip.minX >= 0 && chip.maxX <= f.picture.width, "inside the picture (\(what))")
                XCTAssertTrue(chip.minY >= 0 && chip.maxY <= f.picture.height, "inside the picture (\(what))")
                XCTAssertGreaterThan(chip.midY, f.picture.height / 2, "in the bottom half (\(what))")
                XCTAssertEqual(chip.height, PrompterView.statusChipHeight(showsTiming: showsTiming), accuracy: 1e-9)
                XCTAssertEqual(chip.minX, PrompterView.chipEdgePadding, accuracy: 1e-9,
                               "leading edge (\(what))")
                XCTAssertEqual(chip.maxY, utility.maxY, accuracy: 1e-9,
                               "bottom-aligned with the utility chip (\(what))")
                XCTAssertFalse(chip.intersects(utility), "must not overlap the utility chip (\(what))")
                XCTAssertLessThanOrEqual(chip.maxY, f.picture.height - PrompterView.tickLength,
                                         "the bottom tick must stay visible (\(what))")
                // The old top row's width rule: the cap, or as much room as
                // the utility chip leaves. 205pt on 393, 210 on 430.
                XCTAssertEqual(chip.width,
                               min(PrompterView.statusChipMaxWidth,
                                   f.picture.width - 2 * PrompterView.chipEdgePadding
                                       - PrompterView.utilityChipWidth - 8),
                               accuracy: 1e-9, "width (\(what))")
            }
        }
    }

    func testLandscapeChipsShareTheTopRowOnTheStripSideWithoutOverlappingOrCrossingTheCentre() throws {
        let screens: [(name: String, width: CGFloat, height: CGFloat, side: CGFloat, bottom: CGFloat)] = [
            ("17 Pro", 874, 402, 62, 21),
            ("13 mini", 812, 375, 50, 21),
            ("15 Pro", 852, 393, 59, 21)
        ]
        for screen in screens {
            for railOnLeading in [true, false] {
                let f = frame(screen.width, screen.height, bottom: screen.bottom,
                              side: screen.side, railOnLeading: railOnLeading)
                let utility = try XCTUnwrap(PrompterView.utilityChipRect(frame: f),
                                            "\(screen.name) railLeading \(railOnLeading)")
                for showsTiming in [false, true] {
                    let status = PrompterView.statusChipRect(frame: f, showsTiming: showsTiming)
                    let what = "\(screen.name) railLeading \(railOnLeading) timing \(showsTiming)"
                    let pic = f.picture
                    for (rect, who) in [(utility, "utility"), (status, "status")] {
                        XCTAssertTrue(rect.minX >= -1e-9 && rect.maxX <= pic.width + 1e-9,
                                      "\(who) inside horizontally (\(what))")
                        XCTAssertTrue(rect.minY >= -1e-9 && rect.maxY <= pic.height + 1e-9,
                                      "\(who) inside vertically (\(what))")
                    }
                    XCTAssertEqual(status.minY, utility.minY, accuracy: 1e-9, "same top row (\(what))")
                    XCTAssertEqual(status.minY, PrompterView.chipTopPadding, accuracy: 1e-9, what)
                    XCTAssertEqual(status.height,
                                   PrompterView.statusChipHeight(showsTiming: showsTiming),
                                   accuracy: 1e-9, what)
                    XCTAssertEqual(
                        status.width,
                        min(PrompterView.statusChipMaxWidth,
                            pic.width / 2 - PrompterView.chipEdgePadding
                                - PrompterView.utilityChipWidth - 8),
                        accuracy: 1e-9, "status chip width (\(what))")
                    XCTAssertFalse(status.intersects(utility), "chips must not overlap (\(what))")
                    XCTAssertFalse(status.insetBy(dx: -0.5, dy: -0.5).intersects(utility),
                                   "the chips keep a gap (\(what))")
                    if railOnLeading {
                        XCTAssertEqual(status.minX, utility.maxX + 8, accuracy: 1e-9,
                                       "status beside utility on a leading strip (\(what))")
                        XCTAssertLessThanOrEqual(status.maxX, pic.width / 2 + 1e-9,
                                                 "status must not cross the centre on a leading strip (\(what))")
                        XCTAssertLessThan(status.midX, pic.width / 2, what)
                        XCTAssertLessThanOrEqual(utility.maxX, pic.width / 2 + 1e-9,
                                                 "utility must not cross the centre on a leading strip (\(what))")
                    } else {
                        XCTAssertEqual(status.maxX, utility.minX - 8, accuracy: 1e-9,
                                       "status beside utility on a trailing strip (\(what))")
                        XCTAssertGreaterThanOrEqual(status.minX, pic.width / 2 - 1e-9,
                                                    "status must not cross the centre on a trailing strip (\(what))")
                        XCTAssertGreaterThan(status.midX, pic.width / 2, what)
                        XCTAssertGreaterThanOrEqual(utility.minX, pic.width / 2 - 1e-9,
                                                    "utility must not cross the centre on a trailing strip (\(what))")
                    }
                    XCTAssertLessThanOrEqual(
                        status.maxY,
                        PrompterView.chipRowBottom(frame: f, showsTiming: showsTiming) + 1e-9,
                        "the top row still ends at chipRowBottom (\(what))")
                }
            }
        }
    }

    func testStatusChipKeepsTheTopLeftInTheFallbackAndLeavesTheUtilityChipItsCorner() {
        let f = frame(375, 667, top: 20)
        let chip = PrompterView.statusChipRect(frame: f, showsTiming: true)
        XCTAssertEqual(chip.minX, PrompterView.chipEdgePadding, accuracy: 1e-9)
        XCTAssertEqual(chip.minY, PrompterView.chipTopPadding + f.safeOverlap.top, accuracy: 1e-9,
                       "below the safe-area top, since the picture is the screen")
        XCTAssertLessThan(chip.midY, f.picture.height / 2, "upper part of the picture")
        XCTAssertLessThanOrEqual(
            chip.maxX,
            f.picture.width - PrompterView.chipEdgePadding - PrompterView.utilityChipWidth - 8 + 1e-9,
            "the utility chip keeps the fallback's top-right corner")
    }

    func testTheLowestLineClearsTheBottomChipInPortrait() {
        let f = frame(393, 852, top: 59, bottom: 34)
        let chip = PrompterView.utilityChipRect(frame: f)!
        let bottom = PrompterView.pictureReadingLineBottomInset(frame: f, showsTiming: true)
        let top = PrompterView.pictureReadingLineTopInset(frame: f, showsTiming: true)
        let lowest = PrompterView.readingLineBand(
            fullHeight: f.picture.height, topInset: top, bottomInset: bottom, fontSize: 32).lowest
        XCTAssertLessThanOrEqual(
            lowest + PrompterView.readingLineDrop(fontSize: 32), chip.minY + 0.5,
            "the reading line at 100% must sit above the bottom chip")
        // The status chip is the taller of the two, so it is what the inset
        // is really sized against.
        let statusChip = PrompterView.statusChipRect(frame: f, showsTiming: true)
        XCTAssertLessThanOrEqual(statusChip.minY, chip.minY,
                                 "the status chip is the taller one, so its top reaches higher in the row")
        XCTAssertLessThanOrEqual(
            lowest + PrompterView.readingLineDrop(fontSize: 32), statusChip.minY + 0.5,
            "the reading line at 100% must sit above the taller status chip too")
    }

}
