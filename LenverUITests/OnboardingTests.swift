import XCTest

@MainActor
final class OnboardingTests: XCTestCase {
    private let app = XCUIApplication()

    func testDemoStaysOfflineThroughNavigationCancellationAndRelaunch() {
        launch(offline: true, portuguese: true, reset: true)
        XCTAssertTrue(app.buttons["onboarding.explore"].waitForExistence(timeout: 8))
        capture("01-boas-vindas")
        tap("onboarding.explore")
        assertDemo()
        capture("02-demo-saldo")
        tap("onboarding.all")
        assertDemo()
        capture("03-demo-movimentacoes")
        tap("onboarding.compare")
        assertDemo()
        capture("04-demo-conferencia")
        tap("onboarding.confirm")
        XCTAssertTrue(app.staticTexts["onboarding.receipt"].waitForExistence(timeout: 5))
        capture("05-demo-resultado")
        tap("onboarding.start")
        XCTAssertTrue(app.buttons["authentication.submit"].waitForExistence(timeout: 5))
        capture("06-acesso-contextual")
        tap("onboarding.auth.cancel")
        assertDemo()
        XCTAssertTrue(app.staticTexts["onboarding.receipt"].exists)

        app.terminate()
        launch(offline: true, portuguese: true)
        assertDemo()
        XCTAssertTrue(app.staticTexts["onboarding.balance"].exists)
        tap("onboarding.exit")
        XCTAssertTrue(app.buttons["authentication.submit"].waitForExistence(timeout: 5))
        app.terminate()
        launch(offline: true, portuguese: true)
        XCTAssertTrue(app.buttons["authentication.submit"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["onboarding.explore"].exists)
    }

    func testDirectSignInAndLogout() {
        launch(reset: true)
        tap("onboarding.direct")
        capture("07-acesso-direto")
        signIn()
        assertPersonalHome()
        capture("08-inicio-autenticado")
        tap("User Account")
        tap("Sign Out")
        let confirm = app.sheets.firstMatch.buttons["Sign Out"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["authentication.submit"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["onboarding.explore"].exists)
    }

    func testContextualSignInUsesTheSameAuthenticatedHome() {
        launch(reset: true)
        tap("onboarding.explore")
        tap("onboarding.start")
        signIn()
        assertPersonalHome()
        XCTAssertFalse(app.buttons["onboarding.auth.cancel"].exists)
    }

    func testExistingSessionAndFinancialAccessGuard() {
        launch(offline: true, reset: true)
        tap("onboarding.explore")
        assertDemo()
        app.terminate()
        launch(extra: ["-onboarding-existing-session"])
        assertPersonalHome()
        app.terminate()
        launch(reset: true, extra: ["-onboarding-existing-session", "-onboarding-requires-verification"])
        XCTAssertTrue(app.buttons["Sign Out"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["onboarding.explore"].exists)
        XCTAssertFalse(app.buttons["User Account"].exists)
    }

    func testPreviouslySignedOutInstallationSkipsWelcome() {
        launch(offline: true, reset: true, extra: ["-onboarding-previously-signed-out"])
        XCTAssertTrue(app.buttons["authentication.submit"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["onboarding.explore"].exists)
    }

    func testDemoWithDarkAppearanceAndLargeText() {
        launch(offline: true, reset: true)
        XCTAssertTrue(app.staticTexts["Understand where your money goes."].waitForExistence(timeout: 8))
        capture("09-welcome-dark-large")
        tap("onboarding.explore")
        assertDemo()
        capture("10-demo-dark-large")
        tap("onboarding.check")
        assertDemo()
        capture("11-review-dark-large")
        tap("onboarding.confirm")
        tap("onboarding.start")
        capture("12-auth-dark-large")
        tap("onboarding.auth.cancel")
        assertDemo()
    }

    private func launch(
        offline: Bool = false, portuguese: Bool = false, reset: Bool = false, extra: [String] = []
    ) {
        continueAfterFailure = false
        app.launchArguments = [
            "-ui-testing-authenticated", "-onboarding-ui-test",
            "-AppleLanguages", portuguese ? "(pt-BR)" : "(en-US)",
            "-AppleLocale", portuguese ? "pt_BR" : "en_US"
        ] + extra
        if offline { app.launchArguments.append("-onboarding-expect-offline") }
        if reset { app.launchArguments.append("-onboarding-reset") }
        app.launch()
    }

    private func assertDemo() {
        XCTAssertTrue(app.staticTexts["onboarding.demo"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["User Account"].exists)
    }

    private func assertPersonalHome() {
        XCTAssertTrue(app.buttons["User Account"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["onboarding.demo"].exists)
        XCTAssertFalse(app.buttons["onboarding.explore"].exists)
    }

    private func signIn() {
        let email = app.textFields["Email"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("demo@example.test")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("fixture password")
        tap("authentication.submit")
    }

    private func tap(_ name: String) {
        let button = app.buttons.matching(identifier: name).firstMatch
        for _ in 0..<6 {
            if button.waitForExistence(timeout: 0.7), button.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(button.isHittable, name)
        button.tap()
    }

    private func capture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.5)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
