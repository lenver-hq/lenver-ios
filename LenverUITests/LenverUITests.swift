//
//  LenverUITests.swift
//  LenverUITests
//
//  Created by Gabriel Ferrari on 31/07/26.
//

import XCTest
import UIKit

final class LenverUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testRecoverPasswordFollowsThePasswordField() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-firstAccessDestination.v1", "authentication", "-staging", "-identity-v1", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://password-recovery-\(UUID()).example.invalid"
        app.launch()

        let password = app.secureTextFields["Password"]
        let recovery = app.buttons["Recover password"]
        let submit = app.buttons["authentication.submit"]
        XCTAssertTrue(password.waitForExistence(timeout: 8))
        XCTAssertTrue(recovery.waitForExistence(timeout: 8))
        XCTAssertTrue(submit.exists)
        XCTAssertGreaterThan(recovery.frame.minY, password.frame.maxY)
        XCTAssertLessThanOrEqual(recovery.frame.maxY, submit.frame.minY)
    }

    @MainActor
    func testOccurrenceDatePickerFitsAtAccessibilityXXXL() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-authenticated", "-ui-testing-occurrence-date",
            "-AppleLanguages", "(pt-BR)", "-AppleLocale", "pt_BR",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()

        XCTAssertTrue(
            app.navigationBars["Registrar lançamento"].waitForExistence(timeout: 8)
        )

        let amountField = app.textFields["createTransaction.amount"]
        XCTAssertTrue(amountField.exists)
        XCTAssertEqual(amountField.label, "Valor em reais")
        XCTAssertEqual(amountField.value as? String, "-R$ 0,00")

        let datePicker = app.descendants(matching: .any)
            .matching(identifier: "createTransaction.occurrence").firstMatch
        for _ in 0..<4 where !datePicker.exists { app.swipeUp() }
        XCTAssertTrue(datePicker.waitForExistence(timeout: 8))
        for _ in 0..<4 where !datePicker.isHittable { app.swipeUp() }
        XCTAssertTrue(datePicker.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Occurrence date picker at XXXL"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(app.staticTexts["createTransaction.occurrence.title"].exists)
        XCTAssertGreaterThanOrEqual(datePicker.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(datePicker.frame.maxX, app.frame.maxX)
    }

    @MainActor
    func testAuthenticatedContentSurvivesMomentaryBackgroundInterruption() throws {
        let app = makeAuthenticatedApp()
        app.launch()

        let navigationBar = app.navigationBars["Create Transaction"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 8))
        XCUIDevice.shared.press(.home)
        app.activate()

        XCTAssertTrue(navigationBar.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["createTransaction.submit"].exists)
    }

    @MainActor
    func testCreateTransactionFormAndKeyboardDismissal() throws {
        let app = makeAuthenticatedApp()
        app.launch()
        let navigationBar = app.navigationBars["Create Transaction"]

        XCTAssertTrue(
            navigationBar.waitForExistence(timeout: 2)
        )

        let signOutButton = app.buttons["Sign Out"]
        XCTAssertTrue(signOutButton.waitForExistence(timeout: 2))
        XCTAssertTrue(signOutButton.isHittable)

        let amountField = app.textFields["createTransaction.amount"]
        let typePicker = app.segmentedControls["createTransaction.type"]
        let incomeSegment = typePicker.buttons["Income"]
        let descriptionField = app.textViews[
            "createTransaction.description"
        ]
        let submitButton = app.buttons["createTransaction.submit"]

        XCTAssertTrue(amountField.exists)
        XCTAssertEqual(amountField.label, "Amount in BRL")
        XCTAssertEqual(amountField.value as? String, "-R$0.00")
        XCTAssertTrue(typePicker.exists)
        XCTAssertTrue(incomeSegment.exists)
        XCTAssertTrue(descriptionField.exists)
        XCTAssertTrue(submitButton.exists)
        XCTAssertTrue(submitButton.isHittable)

        amountField.tap()

        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 2))
        XCTAssertTrue(keyboard.keys["1"].exists)
        XCTAssertFalse(keyboard.keys["A"].exists)
        XCTAssertTrue(submitButton.exists)
        XCTAssertTrue(submitButton.isHittable)
        XCTAssertFalse(app.toolbars.buttons["Done"].exists)

        amountField.typeText("abc150,25xyz")
        XCTAssertEqual(
            amountField.value as? String,
            "-R$150.25"
        )

        amountField.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(
            amountField.value as? String,
            "-R$15.02"
        )

        incomeSegment.tap()

        let updatedAmountField = app.textFields["createTransaction.amount"]
        let amountUpdated = expectation(
            for: NSPredicate(format: "value == %@", "+R$15.02"),
            evaluatedWith: updatedAmountField
        )
        wait(for: [amountUpdated], timeout: 10)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 2))
        XCTAssertTrue(submitButton.exists)
        XCTAssertTrue(submitButton.isHittable)
        XCTAssertEqual(
            updatedAmountField.value as? String,
            "+R$15.02"
        )

        descriptionField.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 2))
        XCTAssertTrue(submitButton.exists)
        XCTAssertTrue(submitButton.isHittable)
        descriptionField.typeText(String(repeating: "a", count: 255))

        let limitedDescription = try XCTUnwrap(
            descriptionField.value as? String
        )
        XCTAssertEqual(limitedDescription.count, 255)

        let heightAtLimit = descriptionField.frame.height
        descriptionField.typeText("b")

        let descriptionAfterExcessInput = try XCTUnwrap(
            descriptionField.value as? String
        )
        XCTAssertEqual(descriptionAfterExcessInput.count, 255)
        XCTAssertEqual(descriptionField.frame.height, heightAtLimit)

        let descriptionCount = app.staticTexts[
            "createTransaction.descriptionCount"
        ]
        XCTAssertEqual(descriptionCount.label, "255 of 255 characters")

        typePicker.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 2))
        XCTAssertTrue(submitButton.exists)
        XCTAssertTrue(submitButton.isHittable)
    }

    @MainActor
    func testUnsupportedFrenchLanguageFallsBackToEnglishWithBRL() {
        let app = makeAuthenticatedApp()
        app.launchArguments = [
            "-ui-testing-authenticated", "-AppleLanguages", "(fr-FR)",
            "-AppleLocale", "fr_FR"
        ]
        app.launch()

        XCTAssertTrue(app.navigationBars["Create Transaction"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls["createTransaction.type"].buttons["Income"].exists)
        let amount = app.textFields["createTransaction.amount"]
        amount.tap()
        amount.typeText("123")
        XCTAssertEqual(amount.value as? String, "-R$1.23")
    }

    @MainActor
    func testDescriptionHeightStaysBoundedForRepeatedNewlines() throws {
        let app = makeAuthenticatedApp()
        app.launch()

        let descriptionField = app.textViews[
            "createTransaction.description"
        ]
        let descriptionSurface = app.descendants(matching: .any)[
            "createTransaction.descriptionSurface"
        ]
        let descriptionCount = app.staticTexts[
            "createTransaction.descriptionCount"
        ]
        XCTAssertTrue(descriptionField.waitForExistence(timeout: 2))
        XCTAssertTrue(descriptionSurface.exists)
        XCTAssertTrue(descriptionCount.exists)

        let initialFieldHeight = descriptionField.frame.height
        let initialSurfaceHeight = descriptionSurface.frame.height
        let initialSectionSpan = descriptionCount.frame.maxY
            - descriptionSurface.frame.minY
        descriptionField.tap()
        descriptionField.typeText(
            String(
                repeating: XCUIKeyboardKey.return.rawValue,
                count: 40
            )
        )

        let enteredDescription = try XCTUnwrap(
            descriptionField.value as? String
        )
        XCTAssertEqual(enteredDescription.count, 40)
        XCTAssertEqual(descriptionField.frame.height, initialFieldHeight)
        XCTAssertEqual(descriptionSurface.frame.height, initialSurfaceHeight)
        XCTAssertEqual(
            descriptionCount.frame.maxY - descriptionSurface.frame.minY,
            initialSectionSpan
        )
    }

    @MainActor
    func testInvalidAmountShowsExistingValidationStatus() throws {
        let app = makeAuthenticatedApp()
        app.launch()

        let submitButton = app.buttons["createTransaction.submit"]
        XCTAssertTrue(submitButton.waitForExistence(timeout: 2))

        submitButton.tap()

        let status = app.staticTexts["createTransaction.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 2))
        XCTAssertEqual(status.label, "Enter an amount.")
    }

    @MainActor
    func testPrimaryActionUsesReadableWidthOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("This layout assertion requires an iPad destination.")
        }

        let app = makeAuthenticatedApp()
        app.launch()

        let submitButton = app.buttons["createTransaction.submit"]
        XCTAssertTrue(submitButton.waitForExistence(timeout: 2))
        XCTAssertLessThanOrEqual(submitButton.frame.width, 640)
    }

    @MainActor
    func testLaunchPerformance() throws {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            makeAuthenticatedApp().launch()
        }
    }

    private func makeAuthenticatedApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing-authenticated", "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        return app
    }
}
