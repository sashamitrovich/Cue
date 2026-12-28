import XCTest

/// Smoke tests that drive the real UI in the simulator — these exist to
/// catch layout regressions (like controls being pushed off-screen) that
/// unit tests can't see.
final class PrompterSmokeTests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    func testPrompterControlsAreOnScreen() throws {
        let app = XCUIApplication()
        // The simulator has no camera; without this the capture-permission
        // prompt would block the run.
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()

        let startButton = app.buttons["startPrompting"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5), "Setup screen should show the start button")
        // It must be reachable without scrolling — the script editor is sized
        // to leave room for it rather than pushing it below the fold.
        XCTAssertTrue(startButton.isHittable, "Start button must be on screen without scrolling")
        XCTAssertTrue(
            app.windows.firstMatch.frame.contains(startButton.frame),
            "Start button frame must be inside the window without scrolling"
        )
        startButton.tap()

        let listen = app.buttons["listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5), "Prompter should show the Listen button")
        XCTAssertTrue(listen.isHittable, "Listen button must be tappable (on-screen, not clipped or covered)")

        let restart = app.buttons["restart"]
        XCTAssertTrue(restart.exists && restart.isHittable, "Restart button must be visible and tappable")

        let exit = app.buttons["exit"]
        XCTAssertTrue(exit.exists, "Exit control must be visible")

        // All bottom controls must sit within the visible window bounds.
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(listen.frame), "Listen button frame must be inside the window")
        XCTAssertTrue(window.contains(restart.frame), "Restart button frame must be inside the window")
    }

    func testExitReturnsToSetup() throws {
        let app = XCUIApplication()
        // The simulator has no camera; without this the capture-permission
        // prompt would block the run.
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()

        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        app.buttons["exit"].tap()
        XCTAssertTrue(app.buttons["startPrompting"].waitForExistence(timeout: 5), "Exit should return to the setup screen")
    }

    /// With the camera on the right the take buttons sit left of the safe
    /// area, and they were drawn there but took no taps. `isHittable` stayed
    /// true throughout, so this presses Restart and checks it restarted. It
    /// presses Restart rather than Listen so no speech engine or permission
    /// alert is involved.
    func testTakeButtonsRespondOnBothSidesInLandscape() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,
                          "the take buttons sit in a side strip on iPhone only")
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["startPrompting"].tap()
        let restart = app.buttons["restart"]
        XCTAssertTrue(restart.waitForExistence(timeout: 5))
        let word = app.staticTexts["Being"]
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch

        func wait(_ what: String, _ condition: @escaping () -> Bool) {
            let met = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in condition() }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: 5), .completed, what)
        }

        for (orientation, onLeft) in [(UIDeviceOrientation.landscapeLeft, false), (.landscapeRight, true)] {
            XCUIDevice.shared.orientation = orientation
            let side = onLeft ? "left" : "right"
            wait("the buttons should move to the \(side)") {
                window.frame.width > window.frame.height
                    && (restart.frame.midX < window.frame.midX) == onLeft
            }
            sleep(1)  // the rotation animation
            let top = word.frame.midY

            for dx in [0.15, 0.85] {
                // Empty picture space drags the script, which also gives
                // Restart something to undo.
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
                    .press(forDuration: 0.1,
                           thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35)))
                wait("dragging empty space did not scroll (buttons \(side))") {
                    word.frame.midY < top - 30
                }
                restart.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
                wait("Restart on the \(side), tapped at \(dx) of its width, did nothing") {
                    abs(word.frame.midY - top) < 5
                }
            }
        }
    }

    /// The reading line's handle reaches a little past the text column, into
    /// the take buttons' strip, so a finger beside a button dragged the line. With the widest column, centred, a drag in the strip
    /// just beside a button must leave the line alone, and one on the handle
    /// must still move it.
    func testReadingLineDoesNotTakeTouchesBesideTheButtons() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,
                          "the take buttons sit in a side strip on iPhone only")
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera", "-uiTestingSideMargin", "0",
                               "-uiTestingTextPosition", "0"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["startPrompting"].tap()
        let listen = app.buttons["listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5))

        // Buttons on the left is the side the handle sits on.
        XCUIDevice.shared.orientation = .landscapeRight
        let window = app.windows.firstMatch
        let turned = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                window.frame.width > window.frame.height && listen.frame.midX < window.frame.midX
            }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [turned], timeout: 5), .completed)
        sleep(1)

        let line = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Reading line position")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        func drag(x: CGFloat) {
            let from = window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: line.frame.midY))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 40)))
            sleep(1)  // the value lags the finger; read too soon, a move is missed
        }
        // The handle is a 26 pt capsule 8 pt inside the picture at margin 0.
        let handleX = app.otherElements["pictureFrame"].frame.minX + 8 + 13
        let before = line.value as? String
        // Just inside the strip's edge, whatever the screen's width: the
        // handle takes this one unless the strip is covered (touches land a
        // little outside a shape).
        let insideStrip = app.otherElements["pictureFrame"].frame.minX - 1
        XCTAssertGreaterThan(insideStrip, listen.frame.maxX, "the point must be beside the button, not on it")
        drag(x: insideStrip)
        XCTAssertEqual(line.value as? String, before,
                       "A drag beside a button, inside the strip, moved the reading line")
        drag(x: handleX)
        XCTAssertNotEqual(line.value as? String, before, "The handle itself must still drag the line")
    }

    /// Landscape moves the take controls from a bottom bar to the black strip
    /// beside the picture. The failure this guards against is a bar that keeps
    /// eating the little vertical space landscape has, or controls landing
    /// off-screen entirely.
    func testControlsStayOnScreenInLandscape() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }

        let listen = app.buttons["listen"]
        let restart = app.buttons["restart"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5), "Listen must survive rotation")
        let window = app.windows.firstMatch.frame
        for control in [listen, restart] {
            XCTAssertTrue(control.isHittable, "\(control.label) must be tappable in landscape")
            XCTAssertTrue(window.contains(control.frame), "\(control.label) must be inside the window in landscape")
        }

        // The strip is a column: the controls share a horizontal band and are
        // stacked vertically, rather than spread across the bottom.
        XCTAssertLessThan(
            abs(listen.frame.midX - restart.frame.midX), 12,
            "controls should be stacked in a side strip, not spread along the bottom"
        )
        XCTAssertGreaterThan(
            abs(listen.frame.midY - restart.frame.midY), 20,
            "controls should be separated vertically in the strip"
        )
        // And the strip must not be eating the middle of the screen.
        XCTAssertTrue(
            listen.frame.midX < window.width * 0.25 || listen.frame.midX > window.width * 0.75,
            "the strip belongs against a side edge"
        )
    }

    /// The reading line has to sit ON the word being read, not above or below
    /// it. This is the defect that eyeballing screenshots kept missing: the
    /// script rendered fine, it was just a line out of register.
    func testReadingLineSitsOnTheWordBeingRead() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

            let line = app.otherElements["readingLine"]
            XCTAssertTrue(line.waitForExistence(timeout: 5), "reading line must exist in \(orientation.rawValue)")
            let firstWord = app.staticTexts["Being"]
            XCTAssertTrue(firstWord.waitForExistence(timeout: 5), "first word must be on screen in \(orientation.rawValue)")

            // The line sits in the gap just under the row being read, not
            // through it: below the word's middle, no further than a few
            // points past its bottom edge.
            let below = line.frame.midY - firstWord.frame.maxY
            XCTAssertGreaterThan(line.frame.midY, firstWord.frame.midY,
                "reading line \(line.frame) must be under word \(firstWord.frame), not through it "
                + "(orientation \(orientation.rawValue))")
            XCTAssertLessThan(abs(below), 12,
                "reading line \(line.frame) vs word \(firstWord.frame) — \(Int(below))pt from its bottom edge "
                + "in window \(app.windows.firstMatch.frame) (orientation \(orientation.rawValue))")
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// Every take control must be fully on screen in landscape — the strip
    /// was once taller than the screen, so the last button was clipped off
    /// the bottom.
    func testAllControlsFitInTheLandscapeRail() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        let window = app.windows.firstMatch.frame
        for name in ["Restart", "Listen"] {
            let control = app.buttons[name]
            XCTAssertTrue(control.exists, "\(name) must exist in landscape")
            XCTAssertTrue(
                window.contains(control.frame),
                "\(name) is clipped: frame \(control.frame) is not inside window \(window)"
            )
            XCTAssertTrue(control.isHittable, "\(name) must be tappable in landscape")
        }
    }

    /// With the camera on, the screen shows exactly the recorded frame,
    /// centred, so the speaker can tell whether they are in the middle. The
    /// camera is off here (the simulator has none) and the frame must be the
    /// same, so nothing jumps when it is toggled mid-take.
    ///
    /// One scenario, in every orientation: the picture is 9:16 or 16:9 and
    /// centred; the script starts a symmetric inset in from its left edge
    /// (the margin is set to its minimum, so the inset is the fixed 8 pt gap
    /// and not a ragged column's centre); the take buttons are tappable, on
    /// screen and in the black, never over the picture; and the reading-line
    /// handle ends up under the finger when dragged, with the mirror off and
    /// on. The drag is where a wrong coordinate space shows: in portrait the
    /// picture is 59 pt down the screen, and mirrored, the line is drawn
    /// upside down.
    func testPictureIsTheRecordedFrameInEveryOrientation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,
                          "the picture frame is for iPhone; iPad and Mac keep the full-screen layout")

        func launch(mirror: Bool) -> XCUIApplication {
            let app = XCUIApplication()
            // Margin 0 makes the script's inset the fixed gap, 8 pt, in any
            // picture width. Text position 0 keeps the column centred on the
            // script space (which spans the picture), so the first word
            // starts 8 pt inside the picture in every orientation.
            app.launchArguments = ["-uiTestingNoCamera", "-uiTestingSideMargin", "0",
                                   "-uiTestingTextPosition", "0"]
                + (mirror ? ["-uiTestingMirrorOn"] : [])
            XCUIDevice.shared.orientation = .portrait
            app.launch()
            app.buttons["startPrompting"].tap()
            XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))
            return app
        }

        /// Rotates and waits until the picture has the new orientation's
        /// shape, so nothing is measured mid-rotation.
        func rotate(_ app: XCUIApplication, to orientation: UIDeviceOrientation) -> CGRect {
            XCUIDevice.shared.orientation = orientation
            let landscape = orientation.isLandscape
            let picture = app.otherElements["pictureFrame"]
            XCTAssertTrue(picture.waitForExistence(timeout: 5), "the recorded frame must exist")
            let deadline = Date().addingTimeInterval(6)
            while (picture.frame.width > picture.frame.height) != landscape, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.2)
            }
            Thread.sleep(forTimeInterval: 0.5)  // the rotation animation
            return picture.frame
        }

        /// Drags the handle to a point in the picture and checks the line
        /// is there, within 2 pt.
        func dragLine(_ app: XCUIApplication, picture: CGRect, _ what: String) {
            let handle = app.otherElements["readingLine"]
            XCTAssertTrue(handle.waitForExistence(timeout: 5), "reading line handle \(what)")
            // Aim for the half of the picture the line is not in, so the
            // drag has to move it.
            let fraction: CGFloat = handle.frame.midY < picture.midY ? 0.65 : 0.35
            let target = picture.minY + picture.height * fraction
            XCTAssertGreaterThan(abs(handle.frame.midY - target), 20,
                                 "the line starts at \(handle.frame.midY), too near \(target) to prove a drag (\(what))")
            // The element's frame is the whole line, centred on it; the grab
            // handle is the 26 pt capsule at its leading end, inside the
            // script's leading inset — the fixed 8pt gap in both orientations
            // now (the margin is 0 and the text position 0 here; there is no
            // vertical chip column to clear any more).
            let leadingInset: CGFloat = 8
            let x = picture.minX + leadingInset + 13
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: x, dy: handle.frame.midY))
            let to = origin.withOffset(CGVector(dx: x, dy: target))
            from.press(forDuration: 0.1, thenDragTo: to)
            // The handle settles (it shrinks back when the finger lifts).
            let deadline = Date().addingTimeInterval(3)
            while abs(handle.frame.midY - target) > 2, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.2)
            }
            XCTAssertEqual(handle.frame.midY, target, accuracy: 2,
                           "the line must land under the finger (\(what)): handle \(handle.frame), finger at y \(target)")
        }

        // Mirror off: the whole scenario.
        var app = launch(mirror: false)
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight, .portrait] {
            let what = "mirror off, orientation \(orientation.rawValue)"
            let picture = rotate(app, to: orientation)
            let window = app.windows.firstMatch.frame
            try XCTSkipIf(picture.width >= window.width - 1 && picture.height >= window.height - 1,
                          "no room for a strip on this phone: the buttons float over the picture")

            XCTAssertEqual(picture.width / picture.height, orientation.isLandscape ? 16.0 / 9 : 9.0 / 16,
                           accuracy: 0.01, "the picture is the recorded frame's shape (\(what)): \(picture)")
            XCTAssertEqual(picture.midX, window.midX, accuracy: 1,
                           "the picture must be centred horizontally (\(what)): \(picture) in \(window)")

            let word = app.staticTexts.matching(identifier: "Being").firstMatch
            XCTAssertTrue(word.waitForExistence(timeout: 5), "first word (\(what))")
            // The script starts at the fixed 8pt gap in both orientations:
            // text position 0 centres the column on the script space, whose
            // edges are the picture's, and there is no vertical chip column
            // to clear in landscape any more.
            let scriptInset: CGFloat = 8
            XCTAssertEqual(word.frame.minX - picture.minX, scriptInset, accuracy: 1.5,
                           "the script starts the same inset from the picture's left edge (\(what)): "
                           + "word \(word.frame), picture \(picture)")

            for id in ["restart", "listen"] {
                let button = app.buttons[id]
                XCTAssertTrue(button.isHittable, "\(id) must be tappable (\(what))")
                XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(button.frame),
                              "\(id) at \(button.frame) must be on screen \(window) (\(what))")
                XCTAssertFalse(button.frame.intersects(picture),
                               "\(id) at \(button.frame) must be in the black, not over the picture \(picture) (\(what))")
            }

            // The utility chip: camera / settings / exit. Hittable, inside the
            // picture, and horizontal in every orientation — bottom-trailing
            // above the strip in portrait; at the picture's top corner on the
            // strip side in landscape.
            let utility = ["camera", "prompterSettings", "exit"].map { app.buttons[$0] }
            for button in utility {
                XCTAssertTrue(button.isHittable, "\(button.identifier) must be tappable (\(what))")
                XCTAssertTrue(picture.insetBy(dx: -1, dy: -1).contains(button.frame),
                              "\(button.identifier) at \(button.frame) must be inside the picture \(picture) (\(what))")
                XCTAssertFalse(word.frame.intersects(button.frame),
                               "the script must stay clear of \(button.identifier) (\(what))")
            }
            for pair in [(utility[0], utility[1]), (utility[1], utility[2])] {
                XCTAssertEqual(pair.0.frame.midY, pair.1.frame.midY, accuracy: 8,
                               "utility buttons must share a row (\(what))")
                XCTAssertGreaterThan(abs(pair.0.frame.midX - pair.1.frame.midX), 30,
                                     "utility buttons must be separated horizontally (\(what))")
            }

            let takeOnLeading = app.buttons["listen"].frame.midX < picture.midX
            let chipOnLeading = utility[0].frame.midX < picture.midX
            if orientation.isLandscape {
                // Both chips moved to the picture's top row on the side away
                // from the camera — the take-button strip's side.
                XCTAssertEqual(takeOnLeading, chipOnLeading,
                               "the utility chip must sit on the strip side (\(what))")
                for button in utility {
                    XCTAssertLessThan(button.frame.midY, picture.midY,
                                      "utility chip must be in the top row (\(what))")
                }
                if chipOnLeading {
                    XCTAssertLessThan(utility[2].frame.maxX, picture.midX,
                                      "utility chip must stay on the leading half (\(what))")
                } else {
                    XCTAssertGreaterThan(utility[0].frame.minX, picture.midX,
                                         "utility chip must stay on the trailing half (\(what))")
                }
            } else {
                XCTAssertGreaterThan(utility[0].frame.midY, picture.midY,
                                     "the utility chip must sit in the bottom half (\(what))")
                XCTAssertGreaterThan(utility[2].frame.maxX, picture.maxX - 24,
                                     "the utility chip must hug the trailing edge (\(what))")
            }

            // The status chip carries the timer, and the owner asked for it to
            // come down when the phone is upright: portrait puts it in the
            // bottom row beside the utility chip; landscape shares the top row
            // with the utility chip on the strip side, never crossing centre.
            let statusLine = app.staticTexts["statusLine"]
            XCTAssertTrue(statusLine.waitForExistence(timeout: 5),
                          "the status line must be on screen (\(what))")
            XCTAssertTrue(picture.insetBy(dx: -1, dy: -1).contains(statusLine.frame),
                          "the status line at \(statusLine.frame) must be inside the picture \(picture) (\(what))")
            if orientation.isLandscape {
                XCTAssertLessThan(statusLine.frame.midY, picture.midY,
                                  "the status chip must stay in the upper part of the picture in landscape (\(what)): "
                                  + "line \(statusLine.frame), picture \(picture)")
                XCTAssertEqual(statusLine.frame.midX < picture.midX, chipOnLeading,
                               "the status chip must share the strip side (\(what))")
                if chipOnLeading {
                    XCTAssertLessThan(statusLine.frame.maxX, picture.midX + 1,
                                      "the status chip must not cross the centre tick (\(what))")
                    XCTAssertGreaterThan(statusLine.frame.minX, utility[2].frame.maxX - 1,
                                         "the status line must sit beside the utility chip (\(what))")
                } else {
                    XCTAssertGreaterThan(statusLine.frame.minX, picture.midX - 1,
                                         "the status chip must not cross the centre tick (\(what))")
                    XCTAssertLessThan(statusLine.frame.maxX, utility[0].frame.minX + 1,
                                      "the status line must sit beside the utility chip (\(what))")
                }
            } else {
                XCTAssertGreaterThan(statusLine.frame.midY, picture.midY,
                                     "the status chip must sit in the lower half of the picture in portrait (\(what)): "
                                     + "line \(statusLine.frame), picture \(picture)")
            }
            for button in utility {
                XCTAssertFalse(statusLine.frame.intersects(button.frame),
                               "the status line at \(statusLine.frame) must not overlap "
                               + "\(button.identifier) at \(button.frame) (\(what))")
            }

            dragLine(app, picture: picture, what)
        }

        // Mirror on: the line is drawn upside down, and the finger must
        // still be where it lands.
        app.terminate()
        app = launch(mirror: true)
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            let picture = rotate(app, to: orientation)
            dragLine(app, picture: picture, "mirror on, orientation \(orientation.rawValue)")
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// The script must not run underneath the take buttons in the landscape
    /// strip, and must not be sliced off by the notch inset on the opposite
    /// side. Both happened once the prompter went full-bleed and the script
    /// stopped padding for the safe area itself.
    func testScriptClearsTheRailAndTheSafeAreaInLandscape() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        let takeButton = app.buttons["listen"].frame
        let window = app.windows.firstMatch.frame

        // Words from the script's opening sentence, each appearing exactly
        // once — a repeated word makes the query ambiguous rather than the
        // layout wrong.
        //
        // Being near the top matters as much as being unique. `ScrollFlow`
        // renders *every* word in the script rather than only the visible
        // ones, so `exists` is true for words far below the fold, and
        // XCUITest surfaces those inconsistently — which made this test pass
        // or fail on timing alone. Asserting that an off-screen word sits
        // inside the window is meaningless, so only what is actually on
        // screen is checked, and the count guards against the test quietly
        // asserting nothing at all.
        var checked = 0
        for label in ["expected", "inquired", "sort"] {
            let word = app.staticTexts.matching(identifier: label).firstMatch
            guard word.exists, word.frame.intersects(window) else { continue }
            checked += 1
            XCTAssertFalse(
                word.frame.intersects(takeButton),
                "\(label) at \(word.frame) overlaps the take button at \(takeButton)"
            )
            XCTAssertTrue(
                window.insetBy(dx: -1, dy: -1).contains(word.frame),
                "\(label) at \(word.frame) runs outside the window \(window)"
            )
        }
        XCTAssertGreaterThan(checked, 0, "no opening word was on screen — this test asserted nothing")
    }

    /// Rotating back and forth must not leave the script out of register.
    /// Rotation produces transient layouts, and a stale measurement taken
    /// during one of them used to leave the script floating with the opening
    /// line scrolled off the top.
    func testAlignmentSurvivesRepeatedRotation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        let sequence: [UIDeviceOrientation] = [.landscapeLeft, .portrait, .landscapeRight, .portrait]
        for orientation in sequence {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))
        }
        defer { XCUIDevice.shared.orientation = .portrait }

        let line = app.otherElements["readingLine"]
        let firstWord = app.staticTexts.matching(identifier: "Being").firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertTrue(
            firstWord.waitForExistence(timeout: 5),
            "the opening line must still be on screen after rotating back and forth"
        )

        let window = app.windows.firstMatch.frame
        XCTAssertTrue(
            window.contains(firstWord.frame),
            "opening line at \(firstWord.frame) drifted outside the window \(window)"
        )
        let below = line.frame.midY - firstWord.frame.maxY
        XCTAssertLessThan(abs(below), 12, "after rotating back and forth the line is \(Int(below))pt off the word's bottom edge")
    }

    /// Finds a settings slider, scrolling the sheet if the section it lives in
    /// has been pushed below the fold. Asserting on a fixed position breaks
    /// every time a setting is added above it — which is exactly what adding
    /// the "Read text" slider did.
    ///
    /// `requiringHittable` is false for a slider that is expected to be
    /// disabled (Text position at Side margins 0): a disabled control may not
    /// report itself hittable even when it is on screen, so the visibility
    /// check falls back to intersection with the scrolling Form.
    @discardableResult
    private func revealSlider(named name: String, in app: XCUIApplication,
                              scroller: XCUIElement? = nil,
                              requiringHittable: Bool = true) -> XCUIElement {
        let slider = app.sliders[name]
        // The settings sheet is a SwiftUI Form, which is lazy: a row below the
        // fold is not merely off-screen, it does not exist in the tree yet.
        // Swiping the app itself doesn't scroll it — the scrollable element
        // has to be the one that gets the gesture.
        let scrollable = scroller
            ?? [app.collectionViews.firstMatch, app.tables.firstMatch, app.scrollViews.firstMatch]
                .first { $0.exists } ?? app
        // Generous, because how many drags this needs depends on how many rows
        // the sheet shows at once — and Prompter settings is now a partial
        // sheet (a single ~45% detent, so the script stays visible while you
        // adjust it), which is about half of what it used to be. At 10 this
        // helper passed three full runs in four and failed the fourth.
        // 24 was sized for the portrait sheet. Landscape now shows the same
        // Form in a panel down one side, where the rows wrap taller and there
        // are more of them to pass — reaching a row near the bottom takes
        // roughly twice as many drags. The budget is only how long the test
        // is willing to look; the property being asserted is that the row is
        // reachable at all.
        for _ in 0..<48 {
            let visible = slider.exists && !slider.frame.isEmpty
                && (requiringHittable
                    ? slider.isHittable
                    : scrollable.frame.insetBy(dx: -1, dy: -1).intersects(slider.frame))
            if visible { return slider }
            // Short drags, not swipes: a full swipe scrolls straight past the
            // row. Held near the left edge so the gesture can never land on a
            // slider thumb and change a value on the way past.
            let from = scrollable.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.72))
            let to = scrollable.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.52))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        return slider
    }

    /// Changing the side margin must visibly move the script — in BOTH
    /// orientations. This is the assertion that was missing: the side-margin
    /// setting was implemented as a floor over the safe-area inset, so in
    /// landscape, where that inset is ~47pt a side, most of the slider's
    /// range did nothing at all. Unit tests passed the whole time, because
    /// they asserted the rule I intended rather than the effect you see.
    ///
    /// Changing the side margin must visibly change the script column — in
    /// BOTH orientations — and the Text position slider must move that column
    /// from one side to the other without changing its width.
    ///
    /// Portrait and landscape no longer share a margin (or a position), so
    /// setting the slider in portrait cannot move the landscape script: the
    /// values are set by launch argument instead (`-uiTestingSideMargin` and
    /// `-uiTestingTextPosition`, honoured under `-uiTestingNoCamera`), which
    /// drives both orientations at once and avoids scrolling a Form to reach
    /// a slider — unreliable in the simulated side panel. The effect is
    /// measured on the reading line's accessibility frame, which spans
    /// exactly the script column (its leading and trailing insets).
    func testSideMarginMovesTheScriptInBothOrientations() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,
                          "the picture frame is for iPhone; iPad and Mac keep the full-screen layout")

        func launch(sideMargin: Int, textPosition: Int) -> XCUIApplication {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestingNoCamera",
                                   "-uiTestingSideMargin", "\(sideMargin)",
                                   "-uiTestingTextPosition", "\(textPosition)"]
            XCUIDevice.shared.orientation = .portrait
            app.launch()
            app.buttons["startPrompting"].tap()
            XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))
            return app
        }

        /// The column's frame in the given orientation. The reading line is
        /// padded by the same leading/trailing insets as the script and spans
        /// the space between them, so its frame is the column.
        func column(of app: XCUIApplication, in orientation: UIDeviceOrientation, _ what: String) -> CGRect {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5), "listen (\(what))")
            let picture = app.otherElements["pictureFrame"]
            XCTAssertTrue(picture.waitForExistence(timeout: 5), "picture (\(what))")
            let deadline = Date().addingTimeInterval(6)
            while (picture.frame.width > picture.frame.height) != orientation.isLandscape, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.2)
            }
            Thread.sleep(forTimeInterval: 0.5)  // the rotation animation
            let line = app.otherElements["readingLine"]
            XCTAssertTrue(line.waitForExistence(timeout: 5), "reading line (\(what))")
            XCTAssertGreaterThan(line.frame.width, 0, "column width (\(what))")
            return line.frame
        }

        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        // Margin: position 0 keeps the column centred on the picture, so both
        // its edges come in as the margin grows.
        let narrow = launch(sideMargin: 0, textPosition: 0)
        // At Side margins 0 the column is already at its minimum insets, so
        // Text position has nowhere to move it and the control is disabled.
        narrow.buttons["prompterSettings"].tap()
        let form = narrow.descendants(matching: .any)
            .matching(identifier: "prompterSettingsForm").firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5), "the settings Form must appear")
        let textPosition = revealSlider(named: "Text position", in: narrow,
                                        scroller: form, requiringHittable: false)
        XCTAssertTrue(textPosition.exists, "the Text position slider must exist in the settings Form")
        XCTAssertFalse(textPosition.isEnabled,
                       "Text position must be disabled while Side margins are 0")
        narrow.buttons["done"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 5), "the settings Form must close")

        let narrowPortrait = column(of: narrow, in: .portrait, "margin 0 portrait")
        let narrowLandscape = column(of: narrow, in: .landscapeLeft, "margin 0 landscape")
        narrow.terminate()

        let wide = launch(sideMargin: 64, textPosition: 0)
        let widePortrait = column(of: wide, in: .portrait, "margin 64 portrait")
        let wideLandscape = column(of: wide, in: .landscapeLeft, "margin 64 landscape")
        // The take-button strip is on whichever edge `listen` sits on in
        // landscape. It does not depend on the text position, and the stored
        // landscape text position is camera-relative on a phone (+1 = toward
        // the camera, opposite the strip), so this decides which stored end is
        // physically the right end of the Text position slider.
        let stripOnLeading = wide.buttons["listen"].frame.midX < wide.windows.firstMatch.frame.midX
        wide.terminate()

        XCTAssertLessThan(
            widePortrait.width, narrowPortrait.width - 4,
            "portrait: a larger margin must narrow the column (margin 0: \(narrowPortrait.width), margin 64: \(widePortrait.width))"
        )
        XCTAssertLessThan(
            wideLandscape.width, narrowLandscape.width - 4,
            "landscape: a larger margin must narrow the column too (margin 0: \(narrowLandscape.width), margin 64: \(wideLandscape.width))"
        )
        XCTAssertGreaterThan(
            widePortrait.minX, narrowPortrait.minX + 4,
            "portrait: the centred column's leading edge moves in"
        )
        XCTAssertLessThan(
            widePortrait.maxX, narrowPortrait.maxX - 4,
            "portrait: the centred column's far edge moves in"
        )

        // Text position: margin 64 leaves spare room to move into. Position
        // -1 and +1 put the column at opposite ends, with its width unchanged.
        // In portrait the stored position is physical (-1 left, +1 right). In
        // phone landscape it is camera-relative, and the Text position slider
        // shows/sets the physical side; the launches below still pass the
        // stored ends. Assert each physical end against the centred column, not
        // just that the two differ, so movement the wrong way cannot pass.
        let left = launch(sideMargin: 64, textPosition: -1)
        let leftPortrait = column(of: left, in: .portrait, "position -1 portrait")
        let leftLandscape = column(of: left, in: .landscapeLeft, "position -1 landscape")
        left.terminate()

        let right = launch(sideMargin: 64, textPosition: 1)
        let rightPortrait = column(of: right, in: .portrait, "position 1 portrait")
        let rightLandscape = column(of: right, in: .landscapeLeft, "position 1 landscape")
        right.terminate()

        XCTAssertEqual(
            rightPortrait.width, leftPortrait.width, accuracy: 3,
            "moving the text must not resize the column (portrait)"
        )
        XCTAssertEqual(
            rightLandscape.width, leftLandscape.width, accuracy: 3,
            "moving the text must not resize the column (landscape)"
        )
        XCTAssertGreaterThan(
            rightPortrait.midX, leftPortrait.midX + 4,
            "portrait: text position must move the column (left \(leftPortrait.midX), right \(rightPortrait.midX))"
        )
        // Stored +1 is toward the camera, which is opposite the strip: on a
        // phone in landscape that is physical right when the strip is leading
        // and physical left when it is trailing. These are the stored values
        // the slider's far-right and far-left ends write.
        let farRightLandscape = stripOnLeading ? rightLandscape : leftLandscape
        let farLeftLandscape = stripOnLeading ? leftLandscape : rightLandscape
        XCTAssertGreaterThan(
            farRightLandscape.midX, wideLandscape.midX + 4,
            "landscape: the Text position slider at its far right must move the column right "
            + "(strip \(stripOnLeading ? "leading" : "trailing"), centred \(wideLandscape.midX), "
            + "far right \(farRightLandscape.midX))"
        )
        XCTAssertLessThan(
            farLeftLandscape.midX, wideLandscape.midX - 4,
            "landscape: the Text position slider at its far left must move the column left "
            + "(strip \(stripOnLeading ? "leading" : "trailing"), centred \(wideLandscape.midX), "
            + "far left \(farLeftLandscape.midX))"
        )
    }

    /// The phone landscape settings panel is a see-through overlay on the
    /// strip side. Opening it must leave the take button in the strip clear
    /// and usable, hide the chips on that side, and scroll only its own Form
    /// when dragged — the script behind must stay still. Closing it brings
    /// the settings and exit chips back. Both landscape orientations, because
    /// the panel and strip swap sides with the thumb edge.
    func testLandscapeSettingsPanelKeepsTakeButtonClearAndScriptStill() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,
                          "the phone landscape settings panel hides the chips and sits beside the strip")

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait }

        app.buttons["startPrompting"].tap()
        let listen = app.buttons["listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5), "prompter should show the Listen button")

        /// Waits until the rotation has finished: the first landscape changes
        /// the window's shape, while switching between the two landscapes
        /// shares a shape, so wait for the strip's listen button to swap
        /// sides, then let the rotation animation settle.
        func rotate(to orientation: UIDeviceOrientation, from previous: UIDeviceOrientation) {
            let wasOnLeadingHalf = listen.frame.midX < app.windows.firstMatch.frame.midX
            XCUIDevice.shared.orientation = orientation
            let deadline = Date().addingTimeInterval(6)
            if previous.isLandscape {
                while (listen.frame.midX < app.windows.firstMatch.frame.midX) == wasOnLeadingHalf,
                      Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.1)
                }
            } else {
                while app.windows.firstMatch.frame.width <= app.windows.firstMatch.frame.height,
                      Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
            Thread.sleep(forTimeInterval: 0.5)  // the rotation animation
            let what = "orientation \(orientation.rawValue)"
            XCTAssertTrue(listen.waitForExistence(timeout: 5), "listen (\(what))")
            XCTAssertTrue(listen.isHittable, "listen must be tappable (\(what))")
            let settingsChip = app.buttons["prompterSettings"]
            XCTAssertTrue(settingsChip.waitForExistence(timeout: 5),
                          "settings chip must be visible (\(what))")
            XCTAssertTrue(settingsChip.isHittable, "settings chip must be tappable (\(what))")
        }

        /// Waits until an element exists and is tappable — a chip can be back
        /// in the tree while the panel is still sliding past it on the way off.
        func waitUntilHittable(_ element: XCUIElement, _ what: String,
                               timeout: TimeInterval = 5) {
            let deadline = Date().addingTimeInterval(timeout)
            while !(element.exists && element.isHittable), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            XCTAssertTrue(element.exists && element.isHittable,
                          "\(what) must be tappable")
        }

        /// Polls until an element's frame stops changing, so geometry is
        /// measured after the panel's slide-in animation rather than during
        /// it (which would transiently sweep the panel over the strip).
        func settledFrame(of element: XCUIElement, timeout: TimeInterval = 3) -> CGRect {
            var last: CGRect?
            var stable = 0
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                let frame = element.frame
                if let last,
                   abs(frame.midX - last.midX) <= 0.5,
                   abs(frame.midY - last.midY) <= 0.5,
                   abs(frame.width - last.width) <= 0.5,
                   abs(frame.height - last.height) <= 0.5 {
                    stable += 1
                    if stable >= 2 { return frame }
                } else {
                    last = frame
                    stable = 0
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
            return element.frame
        }

        var previous = UIDeviceOrientation.portrait
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            let what = "orientation \(orientation.rawValue)"
            rotate(to: orientation, from: previous)
            previous = orientation

            app.buttons["prompterSettings"].tap()
            let form = app.descendants(matching: .any)
                .matching(identifier: "prompterSettingsForm").firstMatch
            XCTAssertTrue(form.waitForExistence(timeout: 5),
                          "the settings Form must appear (\(what))")
            let formFrame = settledFrame(of: form)
            XCTAssertGreaterThan(formFrame.width, 0, "the settings Form has a frame (\(what))")

            let listenFrame = listen.frame
            XCTAssertTrue(listen.isHittable,
                          "the play/listen button must stay tappable beside the panel (\(what))")
            XCTAssertFalse(listenFrame.intersects(formFrame),
                           "the play/listen button at \(listenFrame) must not intersect the "
                           + "settings Form at \(formFrame) (\(what))")

            // The utility chip shares the strip side with the panel, so it
            // gets out of the way while the panel is open.
            XCTAssertTrue(app.buttons["prompterSettings"].waitForNonExistence(timeout: 5),
                          "settings chip must hide while the panel is open (\(what))")
            XCTAssertTrue(app.buttons["exit"].waitForNonExistence(timeout: 5),
                          "exit chip must hide while the panel is open (\(what))")

            let word = app.staticTexts.matching(identifier: "Being").firstMatch
            XCTAssertTrue(word.waitForExistence(timeout: 5), "opening word must exist (\(what))")
            let before = settledFrame(of: word)
            XCTAssertTrue(app.windows.firstMatch.frame.intersects(before),
                          "opening word must be on screen before the drag (\(what)): \(before)")

            // Drag up inside the Form: it scrolls the Form, never the script
            // behind the see-through panel. Held near the left edge so the
            // gesture cannot land on a slider thumb and change a value.
            let from = form.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.72))
            let to = form.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.52))
            from.press(forDuration: 0.05, thenDragTo: to)

            let after = settledFrame(of: word)
            XCTAssertEqual(after.midX, before.midX, accuracy: 1,
                           "dragging inside the Form must not move the script sideways (\(what)): "
                           + "\(before) -> \(after)")
            XCTAssertEqual(after.midY, before.midY, accuracy: 1,
                           "dragging inside the Form must not move the script vertically (\(what)): "
                           + "\(before) -> \(after)")

            let done = app.buttons["done"]
            XCTAssertTrue(done.waitForExistence(timeout: 5), "Done button must exist (\(what))")
            XCTAssertTrue(done.isHittable, "Done button must be tappable (\(what))")
            done.tap()
            XCTAssertTrue(form.waitForNonExistence(timeout: 5),
                          "the settings Form must close (\(what))")

            let settingsBack = app.buttons["prompterSettings"]
            let exitBack = app.buttons["exit"]
            XCTAssertTrue(settingsBack.waitForExistence(timeout: 5),
                          "settings chip must be back after Done (\(what))")
            XCTAssertTrue(exitBack.waitForExistence(timeout: 5),
                          "exit chip must be back after Done (\(what))")
            waitUntilHittable(settingsBack, "settings chip after Done (\(what))")
            waitUntilHittable(exitBack, "exit chip after Done (\(what))")
        }
    }

    /// #17: a Portuguese script shows Portuguese on the setup screen before
    /// Start is ever tapped. It used to show the device default — English
    /// (United Arab Emirates) on this simulator — until the prompter opened.
    func testEditorShowsTheScriptsLanguageBeforeStart() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launchEnvironment["UITEST_SCRIPT"] = "Oi, pessoal! Hoje eu trouxe três dicas simples para quem tem medo de falar em público. A primeira é respirar antes de começar."
        app.launch()
        let language = app.buttons["languagePicker"]
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        let portuguese = NSPredicate(format: "label CONTAINS 'Portuguese'")
        expectation(for: portuguese, evaluatedWith: language)
        waitForExpectations(timeout: 3)
    }

    /// #20: words of a right-to-left script must run right to left, starting
    /// at the right edge. They used to be laid out left to right, which
    /// reversed every Arabic line. Words are unique so each query is exact.
    func testRightToLeftScriptReadsRightToLeft() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launchEnvironment["UITEST_SCRIPT"] = "مرحباً بالجميع اليوم أقدّم لكم ثلاث نصائح بسيطة"
        app.launch()
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        let first = app.staticTexts["مرحباً"], second = app.staticTexts["بالجميع"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.exists)
        let width = app.windows.firstMatch.frame.width
        XCTAssertLessThan(abs(first.frame.midY - second.frame.midY), 4, "first two words should share a row")
        XCTAssertGreaterThan(first.frame.minX, second.frame.maxX,
                             "first word \(first.frame) must sit right of the second \(second.frame)")
        XCTAssertGreaterThan(first.frame.maxX, width * 0.75,
                             "a right-to-left line starts at the right edge; first word at \(first.frame) in width \(width)")
    }

    /// The other half of #20: the fix must not turn ordinary scripts around.
    func testLeftToRightScriptStillReadsLeftToRight() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera"]
        app.launch()
        app.buttons["startPrompting"].tap()
        XCTAssertTrue(app.buttons["listen"].waitForExistence(timeout: 5))

        let first = app.staticTexts["Being"], second = app.staticTexts["told"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertLessThan(first.frame.maxX, second.frame.minX)
        XCTAssertLessThan(first.frame.minX, app.windows.firstMatch.frame.width * 0.25)
    }

    /// #21: with the phone in Portuguese the interface is Portuguese, not just
    /// the listening language. Fails if the string catalog isn't in the bundle
    /// or a control still shows its English label. Controls are found by their
    /// identifiers, so this asserts the visible labels themselves.
    func testInterfaceFollowsThePhoneLanguage() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera", "-AppleLanguages", "(pt-BR)", "-AppleLocale", "pt_BR"]
        app.launch()

        let start = app.buttons["startPrompting"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "Iniciar prompter →")

        app.buttons["help"].tap()
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5), "help sheet Done button")
        XCTAssertFalse(app.staticTexts["How On Cue works"].exists, "help sheet title is still English")
        app.buttons["done"].tap()

        start.tap()
        let listen = app.buttons["listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5))
        XCTAssertEqual(listen.label, "Ouvir")
        XCTAssertTrue(app.staticTexts["Toque em play para começar"].exists, "prompter status line is not Portuguese")
    }

    /// #23: the same check in German, the longest of the interface languages,
    /// so a missing `de` catalog entry or an English fallback fails here.
    func testInterfaceInGerman() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()

        let start = app.buttons["startPrompting"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "Prompter starten →")

        start.tap()
        let listen = app.buttons["listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5))
        XCTAssertEqual(listen.label, "Zuhören")
        XCTAssertTrue(app.staticTexts["Tippe auf Play, um zu beginnen"].exists, "prompter status line is not German")
    }

    /// Spot check of three labels in French.
    func testInterfaceInFrench() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingNoCamera", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
        app.launch()

        let start = app.buttons["startPrompting"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "Lancer le prompteur →")

        start.tap()
        let listen = app.buttons["listen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 5))
        XCTAssertEqual(listen.label, "Écouter")
        XCTAssertTrue(app.staticTexts["Touchez lecture pour commencer"].exists, "prompter status line is not French")
    }
}
