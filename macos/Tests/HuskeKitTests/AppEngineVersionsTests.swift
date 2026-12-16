// The app and the engine it drives update separately. The sidebar used to
// show only the engine's number, so app 0.13.0 over engine 0.18.0 read as
// "v0.18.0" and the app looked current. These pin the comparison and the
// words every screen uses to tell the two apart.

import XCTest

@testable import HuskeKit

final class AppEngineVersionsTests: XCTestCase {
    func testSameReleaseHasNoSkew() {
        let versions = AppEngineVersions(app: "0.18.0", engine: "0.18.0")
        XCTAssertEqual(versions.skew, .none)
        XCTAssertNil(versions.explanation())
        XCTAssertNil(versions.behindNote)
    }

    func testOlderAppOverNewerEngine() {
        // The reported case.
        let versions = AppEngineVersions(app: "0.13.0", engine: "0.18.0")
        XCTAssertEqual(versions.skew, .appOlder)
        XCTAssertEqual(versions.behindNote, "Older than the engine")
        let text = versions.explanation(engineUpgrade: "brew upgrade huske")
        XCTAssertNotNil(text)
        XCTAssertTrue(text!.contains("This app (0.13.0)"))
        XCTAssertTrue(text!.contains("engine it drives (0.18.0)"))
        // Updating the engine is not the fix here.
        XCTAssertFalse(text!.contains("brew upgrade huske"))
    }

    func testOlderEngineUnderNewerApp() {
        let versions = AppEngineVersions(app: "0.18.0", engine: "0.13.0")
        XCTAssertEqual(versions.skew, .engineOlder)
        XCTAssertEqual(versions.behindNote, "Older than the app")
        let text = versions.explanation(engineUpgrade: "uv tool upgrade huske")!
        XCTAssertTrue(text.contains("The engine (0.13.0)"))
        XCTAssertTrue(text.contains("this app (0.18.0)"))
        XCTAssertTrue(text.contains("uv tool upgrade huske"))
    }

    func testEngineAdviceStaysGenericWithoutAKnownManager() {
        // A source checkout or an unknown install: naming a command would
        // upgrade some other engine.
        let text = AppEngineVersions(app: "0.18.0", engine: "0.13.0").explanation()!
        XCTAssertTrue(text.contains("Upgrade the engine"))
        XCTAssertFalse(text.contains("brew"))
        XCTAssertFalse(text.contains("uv "))
    }

    func testComparesNumericallyNotLexically() {
        // "0.9.0" > "0.11.0" as strings.
        XCTAssertEqual(AppEngineVersions(app: "0.9.0", engine: "0.11.0").skew, .appOlder)
        XCTAssertEqual(AppEngineVersions(app: "0.11.0", engine: "0.9.0").skew, .engineOlder)
    }

    func testPatchDifferenceCounts() {
        XCTAssertEqual(AppEngineVersions(app: "0.18.0", engine: "0.18.1").skew, .appOlder)
    }

    func testSameNumbersSpelledDifferentlyMatch() {
        XCTAssertEqual(AppEngineVersions(app: "0.18", engine: "0.18.0").skew, .none)
    }

    func testPrereleaseEngineIsOlderThanItsRelease() {
        XCTAssertEqual(AppEngineVersions(app: "0.19.0", engine: "0.19.0.dev2").skew, .engineOlder)
    }

    func testUnknownSidesNeverClaimASkew() {
        // A development build, an engine still probing, an engine that
        // printed something odd: nothing to compare, so nothing to flag.
        for versions in [
            AppEngineVersions(app: nil, engine: "0.18.0"),
            AppEngineVersions(app: "0.18.0", engine: nil),
            AppEngineVersions(app: "", engine: "  "),
            AppEngineVersions(app: "0.18.0", engine: "unknown"),
        ] {
            XCTAssertEqual(versions.skew, .none, "\(versions)")
            XCTAssertNil(versions.explanation(), "\(versions)")
            XCTAssertNil(versions.behindNote, "\(versions)")
        }
    }

    func testDevelopmentBuildIsLabelledAsSuch() {
        XCTAssertEqual(AppEngineVersions(app: nil, engine: "0.18.0").appLabel, "dev build")
        XCTAssertEqual(AppEngineVersions(app: " 0.18.0\n", engine: nil).appLabel, "0.18.0")
    }
}
