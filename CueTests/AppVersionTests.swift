import XCTest
@testable import Cue

final class AppVersionTests: XCTestCase {

    func testVersionAndBuildAreShownTogether() {
        let info: [String: Any] = ["CFBundleShortVersionString": "1.8.1", "CFBundleVersion": "5"]
        XCTAssertEqual(AppVersion.text(info: info), "On Cue 1.8.1 (5)")
    }

    func testMissingBuildShowsTheVersionAlone() {
        XCTAssertEqual(AppVersion.text(info: ["CFBundleShortVersionString": "1.8.1"]), "On Cue 1.8.1")
    }

    func testMissingVersionShowsJustTheName() {
        XCTAssertEqual(AppVersion.text(info: ["CFBundleVersion": "5"]), "On Cue")
        XCTAssertEqual(AppVersion.text(info: nil), "On Cue")
    }

    func testEmptyStringsCountAsMissing() {
        let info: [String: Any] = ["CFBundleShortVersionString": "", "CFBundleVersion": ""]
        XCTAssertEqual(AppVersion.text(info: info), "On Cue")
        XCTAssertEqual(AppVersion.text(info: ["CFBundleShortVersionString": "1.8.1", "CFBundleVersion": ""]), "On Cue 1.8.1")
    }

    /// The running app's own bundle really does carry a version, so the line
    /// the help sheet shows is never just the name on a shipped build.
    func testTheRunningAppHasAVersion() {
        XCTAssertNotEqual(AppVersion.text(), "On Cue")
        XCTAssertFalse(AppVersion.text().contains("$("), "an unexpanded build setting would show up as $(MARKETING_VERSION)")
    }
}
