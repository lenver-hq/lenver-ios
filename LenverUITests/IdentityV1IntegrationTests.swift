import XCTest

final class IdentityV1IntegrationTests: XCTestCase {
    @MainActor
    func testCoordinatedDeletionAfterReauthenticationAgainstLocalAPI() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["LENVER_IDENTITY_TEST_PORT"],
              let email = environment["LENVER_IDENTITY_TEST_EMAIL"] else {
            throw XCTSkip("Requires a loopback API and a disposable synthetic account.")
        }
        continueAfterFailure = false
        let portuguese = environment["LENVER_IDENTITY_TEST_LANGUAGE"] == "pt-BR"
        func localized(_ english: String, _ brazilianPortuguese: String) -> String {
            portuguese ? brazilianPortuguese : english
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-firstAccessDestination.v1", "authentication", "-local-identity", "-AppleLanguages", portuguese ? "(pt-BR)" : "(en)",
            "-AppleLocale", portuguese ? "pt_BR" : "en_US"
        ]
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launch()

        let submit = app.buttons["authentication.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 12))
        let address = app.textFields[localized("Email", "E-mail")]
        address.tap()
        address.typeText(email)
        let password = app.secureTextFields[localized("Password", "Senha")]
        password.tap()
        password.typeText("disposable interface password")
        submit.tap()

        let account = app.buttons["identity.open"]
        XCTAssertTrue(account.waitForExistence(timeout: 12))
        account.tap()
        XCTAssertTrue(app.navigationBars[localized("User Account", "Conta do usuário")].waitForExistence(timeout: 8))
        app.buttons[localized("Delete account", "Excluir conta")].tap()
        XCTAssertTrue(app.staticTexts[localized("Review deletion", "Revisar exclusão")].waitForExistence(timeout: 8))
        attach(app, "V6-A-01-deletion-review")

        let reauthenticate = app.buttons["deletion.reauthenticate"]
        let currentPassword = app.secureTextFields[localized("Current password", "Senha atual")]
        currentPassword.tap()
        currentPassword.typeText("disposable interface password")
        reauthenticate.tap()
        XCTAssertTrue(app.staticTexts[localized("Confirm deletion", "Confirmar exclusão")].waitForExistence(timeout: 8))
        app.buttons["deletion.cancel"].tap()
        XCTAssertTrue(app.staticTexts[localized("Review deletion", "Revisar exclusão")].waitForExistence(timeout: 5))

        currentPassword.tap()
        currentPassword.typeText("disposable interface password")
        reauthenticate.tap()
        let confirm = app.buttons["deletion.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()
        let submitDeletion = app.buttons.matching(identifier: "deletion.submit").firstMatch
        XCTAssertTrue(submitDeletion.waitForExistence(timeout: 5))
        submitDeletion.tap()

        let statusTitle = localized("Deletion status", "Status da exclusão")
        XCTAssertTrue(app.navigationBars[statusTitle].waitForExistence(timeout: 12))
        let completed = app.staticTexts[localized("Completed", "Concluída")]
        let checkStatus = app.buttons["deletion.checkStatus"]
        let deadline = Date().addingTimeInterval(15)
        while !completed.exists && Date() < deadline {
            if checkStatus.waitForExistence(timeout: 2), checkStatus.isHittable {
                checkStatus.tap()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(completed.waitForExistence(timeout: 2))
        XCTAssertFalse(account.exists)
        attach(app, "V6-A-02-deletion-completed")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars[statusTitle].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts[localized("Completed", "Concluída")].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["identity.open"].exists)
        attach(app, "V6-A-03-status-after-relaunch")
    }

    @MainActor
    func testSwitchingAuthenticationModeClearsPasswordAndKeepsEmail() {
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-local-identity", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = "1"
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launch()

        let email = app.textFields["Email"]
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(email.waitForExistence(timeout: 12))
        XCTAssertTrue(password.exists)
        email.tap()
        email.typeText("switch@example.test")
        password.tap()
        password.typeText("synthetic switch password")

        app.buttons["Register"].tap()
        XCTAssertEqual(email.value as? String, "switch@example.test")
        XCTAssertEqual(password.value as? String, "Password")

        password.tap()
        password.typeText("synthetic registration password")
        app.buttons["Sign In"].tap()
        XCTAssertEqual(email.value as? String, "switch@example.test")
        XCTAssertEqual(password.value as? String, "Password")
        app.terminate()
    }

    @MainActor
    func testVerificationAccountAndSignOutAgainstLocalAPI() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["LENVER_IDENTITY_TEST_PORT"],
              let email = environment["LENVER_IDENTITY_TEST_EMAIL"],
              let code = environment["LENVER_IDENTITY_TEST_CODE"] else {
            throw XCTSkip("Requires the loopback V1 API and a pre-issued synthetic email proof.")
        }
        continueAfterFailure = false
        let portuguese = environment["LENVER_IDENTITY_TEST_LANGUAGE"] == "pt-BR"
        let stabilization = environment["LENVER_STABILIZATION_FIXTURE"] == "1"
        let app = XCUIApplication()
        app.launchArguments = [
            "-firstAccessDestination.v1", "authentication", "-local-identity", "-AppleLanguages", portuguese ? "(pt-BR)" : "(en)",
            "-AppleLocale", portuguese ? "pt_BR" : "en_US"
        ]
        func localized(_ english: String, _ brazilianPortuguese: String) -> String {
            portuguese ? brazilianPortuguese : english
        }
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launchEnvironment["LENVER_IDENTITY_TEST_EMAIL"] = email
        app.launchEnvironment["LENVER_IDENTITY_TEST_PASSWORD"] = "disposable interface password"
        app.launchEnvironment["LENVER_IDENTITY_TEST_CODE"] = code
        if stabilization { app.launchEnvironment["LENVER_IDENTITY_TEST_MODE"] = "register" }
        if environment["LENVER_IDENTITY_USE_REAL_KEYCHAIN"] == "1" {
            app.launchEnvironment["LENVER_IDENTITY_USE_REAL_KEYCHAIN"] = "1"
        }
        let submit = app.buttons["authentication.submit"]
        launchSignedOut(app, submit: submit, signOutLabel: localized("Sign Out", "Sair"))
        let address = app.textFields[localized("Email", "E-mail")]
        let password = app.secureTextFields[localized("Password", "Senha")]
        XCTAssertEqual(address.value as? String, email)
        if stabilization { XCTAssertEqual(submit.label, localized("Register", "Cadastrar")) }
        XCTAssertTrue(password.exists)
        submit.tap()

        let verification = app.navigationBars[localized("Verify your email", "Verifique seu e-mail")]
        XCTAssertTrue(verification.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["identity.open"].exists)
        attach(app, "V1-01-verification")
        let field = app.textFields["identity.code"]
        XCTAssertEqual(field.value as? String, code)
        app.buttons[localized("Confirm code", "Confirmar código")].tap()

        let account = app.buttons["identity.open"]
        XCTAssertTrue(account.waitForExistence(timeout: 12))
        if stabilization {
            app.terminate()
            let start = Date()
            app.launch()
            XCTAssertTrue(app.buttons["identity.open"].waitForExistence(timeout: 12))
            XCTAssertFalse(submit.exists, "The confirmed session should survive relaunch.")
            XCTAssertTrue(app.staticTexts[localized("You do not have an active personal account yet.", "Você ainda não tem uma conta pessoal ativa.")].waitForExistence(timeout: 12))
            let timing = XCTAttachment(string: "Relaunch to authenticated Home: \(Date().timeIntervalSince(start)) s")
            timing.name = "Relaunch to authenticated Home"
            timing.lifetime = .keepAlways
            add(timing)
        }
        app.launchEnvironment.removeValue(forKey: "LENVER_IDENTITY_TEST_MODE")
        if environment["LENVER_STABILIZATION_KEEP_SESSION"] == "1" {
            app.terminate()
            return
        }
        account.tap()
        XCTAssertTrue(app.navigationBars[localized("User Account", "Conta do usuário")].waitForExistence(timeout: 12))
        attach(app, "V1-02-account")

        if !portuguese, environment["LENVER_IDENTITY_TEST_CHANGE_PASSWORD"] == "1" {
            app.buttons["Change password"].tap()
            XCTAssertTrue(app.navigationBars["Change password"].waitForExistence(timeout: 5))
            attach(app, "V1-04-password-change")
            for (label, value) in [
                ("Current password", "disposable interface password"),
                ("New password", "disposable changed interface password"),
                ("Confirm new password", "disposable changed interface password")
            ] {
                let field = app.secureTextFields[label]
                field.tap()
                field.typeText(value)
            }
            app.buttons["Save password"].tap()
            XCTAssertTrue(app.staticTexts["Password updated."].waitForExistence(timeout: 10))
            app.navigationBars["Change password"].buttons.firstMatch.tap()
        }

        tapSignOut(app, label: localized("Sign Out", "Sair"))
        let confirm = app.sheets.buttons[localized("Sign Out", "Sair")].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        XCTAssertFalse(account.exists)
        XCTAssertEqual(address.value as? String, localized("Email", "E-mail"))
        XCTAssertEqual(password.value as? String, localized("Password", "Senha"))
        app.terminate()
        app.launch()
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        XCTAssertFalse(account.exists)
        if environment["LENVER_STABILIZATION_SEED_REINSTALL"] == "1" {
            submit.tap()
            XCTAssertTrue(app.staticTexts["mvp.account.balance"].waitForExistence(timeout: 12))
        }
    }

    @MainActor
    func testReinstalledAppRequiresSignInWhenOldKeychainSessionRemains() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-local-identity", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        guard let port = ProcessInfo.processInfo.environment["LENVER_IDENTITY_TEST_PORT"] else {
            throw XCTSkip("Requires the loopback API used to seed the installed session.")
        }
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launchEnvironment["LENVER_IDENTITY_USE_REAL_KEYCHAIN"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["authentication.submit"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["identity.open"].exists)
        app.terminate()
    }

    @MainActor
    func testRecoveryShowsRetryAfterAndThenConfirmsPassword() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["LENVER_STABILIZATION_FIXTURE"] == "1",
              let port = environment["LENVER_IDENTITY_TEST_PORT"],
              let emailValue = environment["LENVER_IDENTITY_TEST_EMAIL"],
              let codeValue = environment["LENVER_IDENTITY_TEST_CODE"],
              let passwordValue = environment["LENVER_IDENTITY_TEST_PASSWORD"] else {
            throw XCTSkip("Requires the synthetic loopback stabilization fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-local-identity", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launchEnvironment["LENVER_IDENTITY_TEST_EMAIL"] = emailValue
        app.launchEnvironment["LENVER_IDENTITY_TEST_CODE"] = codeValue
        app.launchEnvironment["LENVER_IDENTITY_TEST_PASSWORD"] = passwordValue
        let submit = app.buttons["authentication.submit"]
        launchSignedOut(app, submit: submit)
        let recovery = app.buttons["Recover password"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 12))
        recovery.tap()
        let email = app.textFields["Email"]
        XCTAssertEqual(email.value as? String, emailValue)
        let sendCode = app.buttons["Send recovery code"]
        XCTAssertTrue(sendCode.isHittable)
        sendCode.tap()
        let rateLimit = app.staticTexts["If your account is eligible, wait 2 seconds before requesting another recovery code."]
        XCTAssertTrue(rateLimit.waitForExistence(timeout: 8))
        attach(app, "Recovery rate limit")
        Thread.sleep(forTimeInterval: 2.1)
        let retry = app.buttons["Send recovery code"]
        XCTAssertTrue(retry.isHittable, "Retry the existing action after Retry-After expires.")
        retry.tap()
        XCTAssertTrue(app.buttons["Send another code"].waitForExistence(timeout: 8))
        let code = app.textFields["identity.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 8))
        XCTAssertEqual(code.value as? String, codeValue)
        XCTAssertTrue(app.buttons["Save password"].isHittable)
        app.buttons["Save password"].tap()
        XCTAssertTrue(app.staticTexts["Your password was updated. Sign in with your new password."].waitForExistence(timeout: 8))
        attach(app, "Recovery confirmed")
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launchSignedOut(_ app: XCUIApplication, submit: XCUIElement, signOutLabel: String = "Sign Out") {
        app.launch()
        guard !submit.waitForExistence(timeout: 8) else {
            XCTAssertFalse(app.buttons["identity.open"].exists)
            return
        }

        let account = app.buttons["identity.open"]
        if account.waitForExistence(timeout: 3) { account.tap() }
        tapSignOut(app, label: signOutLabel)
        let confirmation = app.sheets.buttons[signOutLabel].firstMatch
        if confirmation.waitForExistence(timeout: 2) { confirmation.tap() }
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["identity.open"].exists)
    }

    @MainActor
    private func tapSignOut(_ app: XCUIApplication, label: String) {
        let signOut = app.buttons[label]
        for _ in 0..<6 {
            if signOut.waitForExistence(timeout: 1), signOut.isHittable {
                signOut.tap()
                return
            }
            app.swipeUp()
        }
        XCTAssertTrue(signOut.exists && signOut.isHittable, "The sign-out action must be reachable.")
        signOut.tap()
    }
}
