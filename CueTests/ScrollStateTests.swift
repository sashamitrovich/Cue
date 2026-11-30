import XCTest
@testable import Cue

/// The word-space smoothing that drives the prompter's highlight and scroll.
/// `ScrollState.advance` glides the displayed position toward the raw
/// recognition cursor, so a burst of recognised words reads as continuous
/// motion rather than a jump.
final class ScrollStateTests: XCTestCase {

    private func advance(
        _ position: Double, toward cursor: Double,
        dt: Double = 1.0 / 60, tau: Double = 0.25,
        jumped: Bool = false, snapDistance: Double = 16
    ) -> Double {
        ScrollState.advance(
            position: position, toward: cursor, dt: dt, tau: tau,
            jumped: jumped, snapDistance: snapDistance
        )
    }

    func testGlidesTowardTheCursor() {
        // A gap is closed fractionally over time, not all at once.
        let next = advance(0, toward: 4)
        XCTAssertGreaterThan(next, 0)
        XCTAssertLessThan(next, 4)
    }

    func testNeverOvershoots() {
        // A huge frame must not carry the position past the cursor.
        XCTAssertEqual(advance(0, toward: 0.4, dt: 10), 0.4, accuracy: 0.0001)
    }

    func testSilenceIsStillness() {
        // On the cursor already, nothing moves, however long the frame.
        XCTAssertEqual(advance(5, toward: 5, dt: 10), 5)
    }

    func testADeliberateMoveSnaps() {
        XCTAssertEqual(advance(5, toward: 3, jumped: true), 3)
        XCTAssertEqual(advance(5, toward: 30, jumped: true), 30)
    }

    func testAFarReAnchorSnaps() {
        // A re-anchor past the snap distance goes straight there rather than
        // gliding word by word.
        XCTAssertEqual(advance(5, toward: 40, snapDistance: 16), 40)
    }

    func testABackwardCursorSnaps() {
        // A backward cursor is a deliberate move (voice command, restart) and
        // the display follows at once rather than gliding back.
        XCTAssertEqual(advance(10, toward: 4), 4)
    }

    func testConvergesMonotonicallyTowardTheCursor() {
        var p = 0.0
        for _ in 0..<600 {
            let next = advance(p, toward: 8)
            XCTAssertGreaterThanOrEqual(next, p)
            XCTAssertLessThanOrEqual(next, 8)
            p = next
        }
        XCTAssertEqual(p, 8, accuracy: 0.01)
    }

    func testLargerTauIsSlower() {
        // A longer time constant moves less in one frame.
        let fast = advance(0, toward: 8, tau: 0.1)
        let slow = advance(0, toward: 8, tau: 1.0)
        XCTAssertGreaterThan(fast, slow)
    }

    // MARK: - Which word is lit (#35)

    private let dt = 1.0 / 120
    private let tau = 0.25

    private func lit(_ position: Double, _ cursor: Int, count: Int = 40) -> Int {
        ScrollState.displayIndex(position: position, cursor: cursor, count: count)
    }

    /// Runs the real glide for `frames` frames at 120 Hz toward `cursor`.
    private func glide(_ position: Double, toward cursor: Int, frames: Int) -> Double {
        var p = position
        for _ in 0..<frames {
            p = ScrollState.advance(
                position: p, toward: Double(cursor), dt: dt, tau: tau,
                jumped: false, snapDistance: 16
            )
        }
        return p
    }

    /// One recognised word every 0.4 s (48 frames), 20 words. Returns
    /// (cursor, lit word) per frame.
    private func staircase() -> [(cursor: Int, lit: Int)] {
        var position = 0.0
        var frames: [(cursor: Int, lit: Int)] = []
        for cursor in 1...20 {
            for _ in 0..<48 {
                position = ScrollState.advance(
                    position: position, toward: Double(cursor), dt: dt, tau: tau,
                    jumped: false, snapDistance: 16
                )
                frames.append((cursor, lit(position, cursor)))
            }
        }
        return frames
    }

    func testLitWordNeverPassesTheCursorAndStaysWithinOneBehind() {
        // After the first word has landed, the lit word is the cursor or the
        // word just before it, never ahead of the matcher's own claim.
        for (i, f) in staircase().enumerated() {
            XCTAssertLessThanOrEqual(f.lit, f.cursor, "frame \(i) lit ahead of the cursor")
            if i >= 48 {
                XCTAssertGreaterThanOrEqual(f.lit, f.cursor - 1, "frame \(i) lit more than one word behind")
            }
        }
    }

    func testLitWordIsTheCursorOnMostFramesOfASteadyRead() {
        let frames = Array(staircase().dropFirst(48))
        let on = frames.filter { $0.lit == $0.cursor }.count
        let share = Double(on) / Double(frames.count)
        XCTAssertGreaterThanOrEqual(share, 0.85, "lit word equals the cursor on \(Int(share * 100))% of frames")
    }

    func testLitWordIsTheCursorAfterTwoSecondsOfSilence() {
        var p = glide(0, toward: 7, frames: 600)
        p = glide(p, toward: 8, frames: 240)
        XCTAssertEqual(lit(p, 8), 8)
    }

    func testAThreeWordJumpLightsEveryWordInBetweenInOrder() {
        var p = glide(0, toward: 5, frames: 360)
        var seen = [lit(p, 5)]
        for _ in 0..<240 {
            p = glide(p, toward: 8, frames: 1)
            let l = lit(p, 8)
            if l != seen.last { seen.append(l) }
        }
        XCTAssertEqual(seen, [5, 6, 7, 8])
    }

    func testTheLastWordOfTheScriptBecomesTheLitWord() {
        let count = 12
        let p = glide(0, toward: count - 1, frames: 600)
        XCTAssertEqual(lit(p, count - 1, count: count), count - 1)
    }

    func testTheCapStopsTheLitWordPassingTheCursor() {
        // `advance` keeps the position at or below the cursor, so the cap only
        // acts on a position above it; the function must still hold that line.
        XCTAssertEqual(lit(8.4, 8), 8)
        XCTAssertEqual(lit(10, 4), 4)
    }

    func testLitWordIsAlwaysInsideTheScript() {
        for count in [1, 2, 5] {
            for cursor in 0...(count + 2) {
                for position in stride(from: 0.0, through: Double(count + 2), by: 0.37) {
                    let l = lit(position, cursor, count: count)
                    XCTAssertTrue((0...(count - 1)).contains(l), "count \(count) cursor \(cursor) position \(position) lit \(l)")
                }
            }
        }
    }

    func testAnEmptyScriptDoesNotCrash() {
        XCTAssertEqual(lit(0, 0, count: 0), 0)
        XCTAssertEqual(lit(3.2, 3, count: 0), 0)
        XCTAssertEqual(lit(0, 0, count: 1), 0)
    }
}
