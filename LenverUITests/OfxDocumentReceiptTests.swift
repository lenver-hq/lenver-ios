import XCTest

final class OfxDocumentReceiptTests: XCTestCase {
    @MainActor
    func testInvalidAndConcurrentReceiptsRemainUnconfirmed() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["LENVER_OFX_TEST_PORT"],
              let email = environment["LENVER_OFX_TEST_EMAIL"] else {
            throw XCTSkip("Requires the disposable OFX backend and synthetic source app.")
        }
        let portuguese = environment["LENVER_OFX_TEST_LANGUAGE"] == "pt-BR"
        func localized(_ english: String, _ brazilianPortuguese: String) -> String {
            portuguese ? brazilianPortuguese : english
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-firstAccessDestination.v1", "authentication", "-local-identity",
            "-AppleLanguages", portuguese ? "(pt-BR)" : "(en)",
            "-AppleLocale", portuguese ? "pt_BR" : "en_US"
        ]
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launch()
        let address = app.textFields[localized("Email", "E-mail")]
        if address.waitForExistence(timeout: 10) {
            address.tap()
            address.typeText(email)
            let password = app.secureTextFields[localized("Password", "Senha")]
            password.tap()
            password.typeText("Synthetic fixture password")
            app.buttons["authentication.submit"].tap()
        }
        XCTAssertTrue(app.buttons[localized("Home", "Início")].waitForExistence(timeout: 20))
        app.buttons[localized("Transactions", "Movimentações")].tap()
        app.buttons["mvp.ofx.import"].tap()
        app.buttons["ofx.selectFile"].tap()
        let cancelPicker = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Cancelar"])).firstMatch
        XCTAssertTrue(cancelPicker.waitForExistence(timeout: 10))
        cancelPicker.tap()
        app.buttons["ofx.close"].tap()

        let runID = UUID().uuidString
        openSyntheticDocument(runID: runID, invalid: true)
        let error = app.alerts[localized("Could not import statement", "Não foi possível importar o extrato")]
        XCTAssertTrue(error.waitForExistence(timeout: 20))
        XCTAssertTrue(error.staticTexts[localized(
            "This OFX format is unsupported. Export an XML OFX statement and try again.",
            "Este formato OFX não é aceito. Exporte um extrato OFX em XML e tente novamente."
        )].exists)
        capture("OFX arquivo inválido")
        error.buttons["OK"].tap()
        app.buttons["ofx.close"].tap()

        openSyntheticDocument(runID: runID)
        let preview = app.navigationBars[localized("Preview", "Prévia")]
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        openSyntheticDocument(runID: UUID().uuidString, share: true)
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        app.buttons[localized("Cancel", "Cancelar")].tap()
        app.buttons[localized("Discard preview", "Descartar prévia")].tap()
        let pending = app.buttons[localized("Review received statement", "Revisar extrato recebido")]
        if pending.waitForExistence(timeout: 5) {
            capture("OFX recebimento pendente")
            pending.tap()
        }
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        app.buttons[localized("Cancel", "Cancelar")].tap()
        app.buttons[localized("Discard preview", "Descartar prévia")].tap()
        XCTAssertTrue(app.buttons[localized("Home", "Início")].waitForExistence(timeout: 15))
    }

    @MainActor
    func testNativeReceiptReviewAndReimportAgainstLocalBackend() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["LENVER_OFX_TEST_PORT"],
              let email = environment["LENVER_OFX_TEST_EMAIL"] else {
            throw XCTSkip("Requires the disposable OFX backend and the synthetic source app.")
        }
        let portuguese = environment["LENVER_OFX_TEST_LANGUAGE"] == "pt-BR"
        func localized(_ english: String, _ brazilianPortuguese: String) -> String {
            portuguese ? brazilianPortuguese : english
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-firstAccessDestination.v1", "authentication", "-local-identity",
            "-AppleLanguages", portuguese ? "(pt-BR)" : "(en)",
            "-AppleLocale", portuguese ? "pt_BR" : "en_US"
        ]
        if environment["LENVER_OFX_TEST_ACCESSIBILITY"] == "1" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launch()
        let address = app.textFields[localized("Email", "E-mail")]
        if address.waitForExistence(timeout: 10) {
            address.tap()
            address.typeText(email)
            let password = app.secureTextFields[localized("Password", "Senha")]
            password.tap()
            password.typeText("Synthetic fixture password")
            app.buttons["authentication.submit"].tap()
        }
        let home = app.buttons[localized("Home", "Início")]
        XCTAssertTrue(home.waitForExistence(timeout: 20))
        // A previous interrupted test may have left a receipt awaiting acknowledgement.
        let previousResult = app.navigationBars[localized("Import result", "Resultado da importação")]
        if previousResult.waitForExistence(timeout: 5) {
            let finish = app.buttons["ofx.primary"]
            reveal(finish, in: app)
            finish.tap()
            XCTAssertTrue(home.waitForExistence(timeout: 15))
        }

        let runID = UUID().uuidString
        // Cold launch is covered in English. Keep the test language overrides for the Portuguese run.
        if !portuguese { app.terminate() }
        openSyntheticDocument(runID: runID)
        let preview = app.navigationBars[localized("Preview", "Prévia")]
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        capture("OFX prévia recebida")
        app.buttons[localized("Cancel", "Cancelar")].tap()
        app.buttons[localized("Discard preview", "Descartar prévia")].tap()
        XCTAssertTrue(home.waitForExistence(timeout: 15))

        openSyntheticDocument(runID: runID)
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        let primary = app.buttons["ofx.primary"]
        reveal(primary, in: app)
        primary.tap()
        XCTAssertTrue(app.navigationBars[localized("Review import", "Revisar importação")].waitForExistence(timeout: 10))
        capture("OFX revisão")
        for _ in 0..<8 {
            let duplicate = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ofx.reviewDuplicate.")).firstMatch
            if !duplicate.exists { break }
            reveal(duplicate, in: app)
            duplicate.tap()
            let distinct = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ofx.importDistinct.")).firstMatch
            reveal(distinct, in: app)
            distinct.tap()
        }
        reveal(primary, in: app)
        primary.tap()
        XCTAssertTrue(app.navigationBars[localized("Confirm import", "Confirmar importação")].waitForExistence(timeout: 15))
        capture("OFX confirmação explícita")
        if environment["LENVER_OFX_TEST_ACCESSIBILITY"] == "1" {
            let cancelReservation = app.buttons["ofx.cancelReservation"]
            reveal(cancelReservation, in: app)
            XCTAssertTrue(cancelReservation.isHittable)
        }
        reveal(primary, in: app)
        primary.tap()
        XCTAssertTrue(app.navigationBars[localized("Import result", "Resultado da importação")].waitForExistence(timeout: 20))
        capture("OFX resultado")
        reveal(primary, in: app)
        primary.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 20))

        openSyntheticDocument(runID: runID)
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        let alreadyImported = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", localized("Already imported", "Já importada"))
        ).firstMatch
        for _ in 0..<10 where !alreadyImported.exists { app.swipeUp() }
        XCTAssertTrue(alreadyImported.waitForExistence(timeout: 10))
        capture("OFX reimportação sem duplicar")
    }

    @MainActor
    private func openSyntheticDocument(runID: String, invalid: Bool = false, share: Bool = false) {
        let source = XCUIApplication(bundleIdentifier: "org.lenver.sharelab.source")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        source.launchArguments = ["--run-id=\(runID)"]
        source.launch()
        source.buttons[share ? "share.valid" : invalid ? "open.invalid" : "open.valid"].tap()
        capture(share ? "OFX compartilhar" : "OFX abrir em")
        let predicate = NSPredicate(format: "label IN %@", ["Lenver", "Copy to Lenver", "Open in Lenver"])
        let offered = source.descendants(matching: .any).matching(predicate).firstMatch
        _ = offered.waitForExistence(timeout: 8)
        let target = [source, springboard].compactMap { surface -> XCUIElement? in
            let match = surface.descendants(matching: .any).matching(predicate).firstMatch
            return match.exists && match.isHittable ? match : nil
        }.first
        XCTAssertNotNil(target, "The system must offer the registered document handler.")
        target?.tap()
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
