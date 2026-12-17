//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import XCTest

/// Low bandwidth mode, driven by real touches (spec 055).
///
/// What the mode does to the call is `LowBandwidthModeTests`, in process. What is here is what only
/// a touch can answer: the More sheet's switch takes its tap, a camera button that looks
/// unavailable still takes its own and explains rather than acting (C8), and the banner's Cancel
/// turns the mode off.
final class LowBandwidthModeUITests: XCTestCase {
    private var app: XCUIApplication!
    
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-fixture", "group"]
        app.launch()
        XCTAssertTrue(app.otherElements["elementCall.tile.@alice:example.com:DEVICE"].waitForExistence(timeout: 10))
    }
    
    private var camera: XCUIElement {
        app.buttons["elementCall.camera"]
    }
    
    private var bannerCancel: XCUIElement {
        app.buttons["elementCall.turnOffLowBandwidthMode"]
    }
    
    private var explanation: XCUIElement {
        app.staticTexts["elementCall.lowBandwidthExplanation"]
    }
    
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let hittable = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }
    
    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }
    
    private func turnOn() {
        let more = app.buttons["elementCall.controlsMore"]
        XCTAssertTrue(waitUntilHittable(more))
        more.tap()
        let toggle = app.switches["elementCall.lowBandwidthMode"]
        XCTAssertTrue(waitUntilHittable(toggle), "the switch is in the More sheet of a group call (R19)")
        // On the switch at the trailing end: a SwiftUI toggle's label does not take the tap.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(waitUntilGone(toggle), "the switch closes the sheet")
        XCTAssertTrue(waitUntilHittable(bannerCancel), "and the banner says the mode is on (R20)")
    }
    
    func testTheCameraExplainsInsteadOfTurningOn() {
        turnOn()
        XCTAssertEqual(camera.value as? String, "Unavailable during Low bandwidth mode")
        XCTAssertTrue(camera.isEnabled, "enabled, so a tap reaches it (C8)")
        
        camera.tap()
        XCTAssertTrue(explanation.waitForExistence(timeout: 2), "the tap explains (R6)")
        XCTAssertEqual(camera.label, "Turn the camera on", "and turns nothing on")
        
        camera.tap()
        XCTAssertTrue(waitUntilGone(explanation), "a second tap puts it away")
    }
    
    func testCancelTurnsTheModeOff() {
        turnOn()
        camera.tap()
        XCTAssertTrue(explanation.waitForExistence(timeout: 2))
        
        bannerCancel.tap()
        XCTAssertTrue(waitUntilGone(bannerCancel), "Cancel turns the mode off")
        XCTAssertFalse(explanation.exists, "and takes the explanation with it")
        XCTAssertEqual(camera.value as? String, "")
    }
}
