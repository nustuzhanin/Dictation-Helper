//
//  OnboardingSmokeTests.swift
//  dictation helperUITests
//
//  Risk map R7: the first-run walkthrough moves through the right steps and
//  closes. Runs against the real app with the demo launch flag so it does not
//  depend on the machine's onboarding state or a downloaded MLX model.
//

import XCTest

final class OnboardingSmokeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testDemoWalkthroughStepsAndCloses() {
        let app = XCUIApplication()
        app.launchArguments += ["--onboarding-demo"]
        app.launch()

        let primary = app.buttons["onboarding.primaryButton"]
        XCTAssertTrue(
            primary.waitForExistence(timeout: 15),
            "Onboarding did not present. The demo flag is DEBUG-only."
        )

        // Step 1: shortcut setup.
        XCTAssertTrue(app.buttons["onboarding.changeHotkeyButton"].exists)

        primary.click()

        // Step 2: recognition engine choice.
        XCTAssertTrue(
            app.buttons["onboarding.engine.apple"].waitForExistence(timeout: 5),
            "Second step should offer the recognition engines."
        )

        primary.click()

        // Step 3: history preview.
        let historyPreview = app.descendants(matching: .any)["onboarding.historyPreview"]
        XCTAssertTrue(
            historyPreview.waitForExistence(timeout: 5),
            "Third step should show the history preview."
        )

        primary.click()

        // Demo mode ends on a summary with a Close button.
        let close = app.buttons["onboarding.closeButton"]
        XCTAssertTrue(
            close.waitForExistence(timeout: 5),
            "Finishing the demo should reveal the close button."
        )
        close.click()

        XCTAssertFalse(
            primary.waitForExistence(timeout: 3),
            "The walkthrough should close after finishing."
        )
    }
}
