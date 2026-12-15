import XCTest

@testable import HuskeCallNames

final class ResponsibleAppTests: XCTestCase {
    func testAppBundleIsTheInnermostApp() {
        XCTAssertEqual(
            ResponsibleApp.appBundle(containing: "/Applications/Huske.app/Contents/MacOS/Huske"),
            "/Applications/Huske.app")
        XCTAssertEqual(
            ResponsibleApp.appBundle(containing: "/Users/someone/code/huske/macos/dist/Huske.app/Contents/MacOS/Huske"),
            "/Users/someone/code/huske/macos/dist/Huske.app")
        XCTAssertEqual(
            ResponsibleApp.appBundle(
                containing: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"),
            "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")
    }

    func testNoAppBundleForABareExecutable() {
        XCTAssertNil(ResponsibleApp.appBundle(containing: "/opt/homebrew/bin/huske"))
        XCTAssertNil(ResponsibleApp.appBundle(containing: "huske"))
    }

    func testJSONLeavesOutAMissingBundleID() {
        let bare = ResponsibleApp(name: "launchd-job", path: "/usr/local/bin/launchd-job", bundleID: nil)
        XCTAssertNil(bare.json["bundleID"])
        let app = ResponsibleApp(name: "Huske", path: "/Applications/Huske.app", bundleID: "cloud.tiagomoraes.huske")
        XCTAssertEqual(app.json["bundleID"] as? String, "cloud.tiagomoraes.huske")
        XCTAssertEqual(app.json["path"] as? String, "/Applications/Huske.app")
    }

    func testThisProcessHasAResponsibleApp() throws {
        // Whatever started the test run (Terminal, Xcode, a CI runner) is
        // responsible for it; macOS answers with a path either way.
        let current = try XCTUnwrap(ResponsibleApp.current())
        XCTAssertFalse(current.path.isEmpty)
        XCTAssertFalse(current.name.isEmpty)
    }
}
