import Foundation
import UIKit
import XCTest

final class MvpAccountIntegrationTests: XCTestCase {
    func testS06HTTPSURLSessionPreflightAuthenticatesSyntheticOwner() async throws {
        guard ProcessInfo.processInfo.environment["LENVER_S06_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable S06 HTTPS fixture.")
        }
        let baseURL = try XCTUnwrap(URL(string: "https://localhost:55469"))
        let (readinessBody, readinessResponse) = try await URLSession.shared.data(
            from: baseURL.appending(path: "/__s06/ready")
        )
        XCTAssertEqual((readinessResponse as? HTTPURLResponse)?.statusCode, 204)
        XCTAssertTrue(readinessBody.isEmpty)

        var request = URLRequest(url: baseURL.appending(path: "/auth/login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": "s06@example.test",
            "password": "fictional s06 password",
        ])

        // Staging uses URLSession.shared; keep the trust path identical to the app.
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let tokens = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertFalse(try XCTUnwrap(tokens["accessToken"] as? String).isEmpty)
        XCTAssertFalse(try XCTUnwrap(tokens["refreshToken"] as? String).isEmpty)
    }

    @MainActor
    func testV42AClassifiesPartialCoincidentAndInvertedCuts() throws {
        let app = try launchV234Fixture(standardTextSize: true)
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$\u{00A0}820,00")
        openChecks(app)
        show(app, app.staticTexts["Divergência parcialmente explicada"].firstMatch)
        show(app, app.staticTexts["Valores coincidentes no corte"].firstMatch)
        let inverted = app.staticTexts["mvp.check.inverted"].firstMatch
        show(app, inverted)
        XCTAssertTrue(app.staticTexts.matching(identifier: "mvp.check.remainingDifference")
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "10,00", "10,00"))
            .firstMatch.exists)
        attachScreen(app, named: "S04 · inversão no corte")
    }

    @MainActor
    func testV42AReopensTheAttributedEpisodeAndOffersInvestigation() throws {
        let app = try launchV234Fixture(standardTextSize: true)
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$\u{00A0}801,00")
        openChecks(app)
        let reopened = app.staticTexts["Divergência reaberta"].firstMatch
        show(app, reopened)
        let remaining = app.staticTexts.matching(identifier: "mvp.check.remainingDifference").firstMatch
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("+R$\u{00A0}1,00"))
        attachScreen(app, named: "S03 · reabertura atribuída e resíduo recalculado")
        openRecovery(app)
        XCTAssertTrue(app.navigationBars["Investigar divergência"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["mvp.recovery.amount"].exists)
    }

    @MainActor
    func testV42AWithdrawsAndRestoresTheSameAttributionFromItsTrail() throws {
        let app = try launchV234Fixture(standardTextSize: true)
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$\u{00A0}800,00")
        openChecks(app)
        show(app, app.staticTexts["Resolvida por lançamentos identificados"].firstMatch)
        let trail = app.buttons["Trilha de atribuições"].firstMatch
        show(app, trail)
        tap(trail)
        let action = app.buttons.matching(identifier: "mvp.attribution.audit").firstMatch
        show(app, action)
        XCTAssertEqual(action.label, "Retirar atribuição")
        tap(action)

        let preview = app.buttons["mvp.audit.preview"]
        let confirm = app.buttons["mvp.audit.confirm"]
        let error = app.staticTexts["mvp.audit.error"]
        show(app, preview)
        tap(preview)
        show(app, error)
        XCTAssertFalse(confirm.exists)
        typeAudit(app, amount: nil, reason: "Comprovante precisa de nova revisao")
        completeAttributionAudit(app, action: "Retirar atribuição")
        show(app, app.staticTexts["Atribuição retirada"].firstMatch)
        show(app, action)
        waitForLabel(action, "Restaurar atribuição")
        tap(action)

        typeAudit(app, amount: nil, reason: "Comprovante revalidado")
        show(app, error)
        XCTAssertFalse(confirm.exists)
        let evidence = app.descendants(matching: .any).matching(identifier: "mvp.audit.evidence").firstMatch
        show(app, evidence)
        tap(evidence)
        evidence.typeText("Documento independente 9042")
        show(app, preview)
        tap(preview)
        completeAttributionAudit(app, action: "Restaurar atribuição")
        show(app, app.staticTexts["Atribuição restaurada"].firstMatch)
        show(app, app.staticTexts["Documento independente 9042"].firstMatch)
        XCTAssertTrue(app.staticTexts["Atribuição retirada"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Comprovante original 5821"].firstMatch.exists)
        attachScreen(app, named: "Trilha · vínculo original, retirada e restauração")
    }

    @MainActor
    private func completeAttributionAudit(_ app: XCUIApplication, action: String) {
        let balance = app.descendants(matching: .any).matching(identifier: "mvp.audit.projectedBalance").firstMatch
        show(app, balance)
        XCTAssertTrue(accessibleText(balance).contains("R$\u{00A0}800,00"))
        let difference = app.descendants(matching: .any).matching(identifier: "mvp.audit.projectedDifference").firstMatch
        show(app, difference)
        XCTAssertTrue(accessibleText(difference).contains("R$\u{00A0}0,00"))
        let confirm = app.buttons["mvp.audit.confirm"]
        show(app, confirm)
        XCTAssertEqual(confirm.label, action)
        attachScreen(app, named: "Revisão · \(action)")
        tap(confirm)
        let done = app.buttons["mvp.audit.done"]
        show(app, done)
        XCTAssertTrue(app.staticTexts["Identificador do recibo"].firstMatch.exists)
        attachScreen(app, named: "Recibo · \(action)")
        tap(done)
    }

    @MainActor
    func testV41ReviewsDefersLinksAndRecordsDistinctExpenseAgainstLoopbackAPI() throws {
        let app = try launchV234Fixture(standardTextSize: true)
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$\u{00A0}845,00")
        openChecks(app)
        let candidates = app.buttons.matching(identifier: "mvp.recovery.candidate")
        let confirm = app.buttons["mvp.recovery.confirm"]
        let link = app.buttons["mvp.recovery.reviewLink"]
        let current = app.descendants(matching: .any).matching(identifier: "mvp.check.currentBalance").firstMatch
        let remaining = app.staticTexts.matching(identifier: "mvp.check.remainingDifference").firstMatch
        let deferAction = app.buttons["mvp.recovery.defer"]

        openRecovery(app)
        enterRecovery(app, amount: "10,00", time: "09:00:00")
        show(app, app.buttons["mvp.recovery.history"])
        XCTAssertEqual(candidates.count, 0)
        XCTAssertFalse(link.exists)
        show(app, deferAction)
        tap(deferAction)
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("+R$\u{00A0}45,00"))
        XCTAssertFalse(app.buttons["Trilha de atribuições"].exists)

        for (amount, count) in [("5,00", 1), ("25,00", 2)] {
            openRecovery(app)
            enterRecovery(app, amount: amount, time: "")
            show(app, candidates.firstMatch)
            XCTAssertEqual(candidates.count, count)
            XCTAssertFalse(link.exists)
            XCTAssertFalse(confirm.exists)
            if count == 1 {
                show(app, deferAction)
                tap(deferAction)
            }
        }

        let selected = candidates.matching(NSPredicate(format: "label CONTAINS %@", "Comprovante 5821")).firstMatch
        show(app, selected)
        tap(selected)
        typeRecoveryEvidence(app, "Comprovante sintético 5821")
        show(app, link)
        tap(link)
        show(app, confirm)
        XCTAssertEqual(confirm.label, "Confirmar vínculo")
        attachScreen(app, named: "Revisão contextual do vínculo 5821")
        tap(confirm)
        finishV41Recovery(app)
        show(app, current)
        XCTAssertTrue(accessibleText(current).contains("R$\u{00A0}845,00"))
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("+R$\u{00A0}45,00"))

        openRecovery(app)
        enterRecovery(app, amount: "10,00", time: "09:00:00")
        typeRecoveryEvidence(app, "Comprovante sintético 7744")
        confirmDistinctRecovery(app)
        finishV41Recovery(app)
        show(app, current)
        XCTAssertTrue(accessibleText(current).contains("R$\u{00A0}835,00"))
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("+R$\u{00A0}35,00"))
    }

    @MainActor
    private func finishV41Recovery(_ app: XCUIApplication) {
        let receipt = app.descendants(matching: .any).matching(identifier: "mvp.recovery.receipt").firstMatch
        show(app, receipt)
        XCTAssertNotNil(accessibleText(receipt).range(of: #"[0-9A-F]{8}-[0-9A-F]{4}-"#, options: .regularExpression))
        attachScreen(app, named: "Recibo confirmado pelo servidor")
        let done = app.buttons["mvp.recovery.done"]
        show(app, done)
        tap(done)
        XCTAssertTrue(app.navigationBars["Conferências de saldo"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testV2HomeAccessibilityAgainstLoopbackAPI() throws {
        let app = try launchV234Fixture()
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$\u{00A0}845,00")
        XCTAssertTrue(app.navigationBars["Início"].exists)
        let history = app.buttons["mvp.history.open"]
        show(app, history)
        XCTAssertTrue(history.isHittable)
        app.swipeDown()
        attachScreen(app, named: "Home antes da auditoria")
        try auditV23Accessibility(app)
    }

    @MainActor
    func testOFXImportStartsFromMovementsAndUsesTheNativeFilePicker() throws {
        let app = try launchV234Fixture(standardTextSize: true)
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$\u{00A0}845,00")
        let movementsTab = app.buttons.matching(identifier: "mvp.tab.movements").firstMatch
        tap(movementsTab)
        XCTAssertTrue(app.navigationBars["Movimentações"].waitForExistence(timeout: 10))

        let importButton = app.buttons["mvp.ofx.import"]
        show(app, importButton)
        XCTAssertTrue(importButton.isHittable)
        attachScreen(app, named: "Movimentações · importar extrato OFX")
        tap(importButton)

        let selectFile = app.buttons["ofx.selectFile"]
        show(app, selectFile)
        XCTAssertTrue(selectFile.exists)
        attachScreen(app, named: "Importar extrato · seleção OFX nativa")
        tap(selectFile)

        let cancelEnglish = app.buttons["Cancel"]
        let cancelPortuguese = app.buttons["Cancelar"]
        XCTAssertTrue(
            cancelEnglish.waitForExistence(timeout: 10) || cancelPortuguese.waitForExistence(timeout: 2),
            "The system document picker should open with its native cancel action."
        )
        attachScreen(app, named: "Seletor nativo de arquivos OFX")
        if cancelEnglish.exists { tap(cancelEnglish) } else { tap(cancelPortuguese) }
        show(app, selectFile)
    }

    @MainActor
    func testOFXNativeImportRecoveryAndReimportAgainstLocalBackend() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["LENVER_OFX_TEST_PORT"],
              let email = environment["LENVER_OFX_TEST_EMAIL"] else {
            throw XCTSkip("Requires the disposable OFX backend and a synthetic file in Files.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-local-identity"]
        configureAppLocale(app, language: "en", region: "en_US")
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launch()
        let emailField = app.textFields["Email"]
        if emailField.waitForExistence(timeout: 8) {
            focusV234TextField(emailField, in: app)
            emailField.typeText(email)
            let passwordField = app.secureTextFields["Password"]
            focusV234TextField(passwordField, in: app)
            passwordField.typeText("Synthetic fixture password")
            tap(app.buttons["authentication.submit"])
        }
        let home = app.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 20))
        if environment["LENVER_OFX_TEST_ACCESSIBILITY"] == "1" {
            app.terminate()
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            app.launch()
        }
        let movements = app.buttons["Transactions"]
        XCTAssertTrue(movements.waitForExistence(timeout: 20))
        tap(movements)
        tap(app.buttons["mvp.ofx.import"])
        try selectSyntheticOFX(in: app)
        let primary = app.buttons["ofx.primary"]
        XCTAssertTrue(app.navigationBars["Preview"].waitForExistence(timeout: 15))
        revealOFX(app.descendants(matching: .any).matching(identifier: "ofx.assessment.1").firstMatch, in: app)
        attachScreen(app, named: "OFX preview")
        tapOFX(primary, in: app)
        let duplicate = app.buttons["ofx.reviewDuplicate.1"]
        revealOFX(duplicate, in: app)
        attachScreen(app, named: "OFX review")
        tap(duplicate)
        let candidates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ofx.link.1."))
        tapOFX(candidates.firstMatch, in: app)
        tapOFX(primary, in: app)
        let confirm = app.buttons["ofx.primary"]
        XCTAssertTrue(app.navigationBars["Confirm import"].waitForExistence(timeout: 15))
        tapOFX(confirm, in: app)
        let recovery = app.navigationBars["Check pending import"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 20))
        attachScreen(app, named: "OFX response lost")
        app.terminate()
        app.launch()
        let result = app.navigationBars["Import result"]
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        attachScreen(app, named: "OFX recovered result")
        tapOFX(app.buttons["ofx.primary"], in: app)
        tap(home)
        let balance = app.staticTexts["mvp.account.balance"]
        XCTAssertTrue(balance.waitForExistence(timeout: 15))
        XCTAssertTrue(balance.label.contains("131.50"), balance.label)
        attachScreen(app, named: "OFX updated balance")
        tap(movements)
        let refund = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "mvp.history.entry", "Synthetic refund")
        ).firstMatch
        revealOFX(refund, in: app)
        XCTAssertTrue(refund.isHittable, app.debugDescription)
        attachScreen(app, named: "OFX updated history")
        tap(app.buttons["mvp.ofx.import"])
        try selectSyntheticOFX(in: app)
        XCTAssertTrue(app.navigationBars["Preview"].waitForExistence(timeout: 15))
        tapOFX(primary, in: app)
        tapOFX(primary, in: app)
        XCTAssertTrue(app.navigationBars["Confirm import"].waitForExistence(timeout: 15))
        tapOFX(primary, in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        attachScreen(app, named: "OFX reimport result")
        tapOFX(primary, in: app)
        tap(home)
        XCTAssertTrue(balance.waitForExistence(timeout: 15))
        XCTAssertTrue(balance.label.contains("131.50"), balance.label)
    }

    @MainActor
    private func revealOFX(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
    }

    @MainActor
    private func tapOFX(_ element: XCUIElement, in app: XCUIApplication) {
        revealOFX(element, in: app)
        tap(element)
    }

    @MainActor
    private func selectSyntheticOFX(in app: XCUIApplication) throws {
        tapOFX(app.buttons["ofx.selectFile"], in: app)
        let file = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "synthetic-import")).firstMatch
        if !file.waitForExistence(timeout: 3) {
            let folder = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "Lenver OFX Test")).firstMatch
            if !folder.exists {
                tap(app.tabBars.buttons["Browse"].firstMatch)
                let local = app.staticTexts["On My iPhone"].firstMatch
                XCTAssertTrue(local.waitForExistence(timeout: 10))
                tap(local)
            }
            XCTAssertTrue(folder.waitForExistence(timeout: 10))
            tap(folder)
        }
        XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription)
        attachHierarchy(app, named: "OFX file picker hierarchy")
        let button = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "synthetic-import")).firstMatch
        let cell = app.cells.matching(NSPredicate(format: "label CONTAINS[c] %@", "synthetic-import")).firstMatch
        if button.exists { tap(button) }
        else if cell.exists { tap(cell) }
        else { file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -60)).tap() }
    }

    @MainActor
    func testV3HistoryDatePickersFitAtXXXLAgainstLoopbackAPI() throws {
        let app = try launchV234Fixture()
        openV234History(app)
        for (action, title, identifier, removal) in [
            ("Filtrar a partir de", "Data inicial", "mvp.history.startDate", "Remover data inicial"),
            ("Filtrar até", "Data final", "mvp.history.endDate", "Remover data final")
        ] {
            let activate = app.buttons[action]
            show(app, activate)
            tap(activate)
            let label = app.staticTexts[title].firstMatch
            let value = app.staticTexts["\(identifier).value"].firstMatch
            show(app, value)
            attachV234State(app, named: "\(title) em XXXL")
            XCTAssertTrue(label.exists)
            XCTAssertTrue(value.isHittable)
            XCTAssertNotNil(value.label.range(of: #"^\s*\d{1,2}/\d{1,2}/\d{4}\s*$"#, options: .regularExpression))
            for element in [label, value] {
                XCTAssertGreaterThanOrEqual(element.frame.minX, app.frame.minX)
                XCTAssertLessThanOrEqual(element.frame.maxX, app.frame.maxX)
            }
            let selectedDate = value.label
            tap(label)
            let picker = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 10))
            show(app, picker)
            attachV234State(app, named: "Calendário de \(title) em XXXL")
            XCTAssertTrue(picker.isHittable)
            let displayedDate = selectedDate.split(separator: "/")
            let newDay = displayedDate.first.flatMap { Int($0) } == 1 ? 2 : 1
            let day = picker.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", ", \(newDay) de ")
            ).firstMatch
            show(app, day)
            tap(day)
            show(app, label)
            tap(label)
            let updatedDate = value.label.split(separator: "/")
            XCTAssertEqual(updatedDate.first.flatMap { Int($0) }, newDay)
            XCTAssertEqual(updatedDate.dropFirst(), displayedDate.dropFirst())
            let remove = app.buttons[removal]
            show(app, remove)
            tap(remove)
            XCTAssertTrue(activate.exists)
        }
    }

    @MainActor
    func testV3MovementDetailAndAccessibilityAgainstLoopbackAPI() throws {
        let standardApp = try launchV234Fixture(standardTextSize: true)
        let standardTitle = openV234MovementDetail(standardApp)
        XCTAssertEqual(standardTitle.label, "Registro original")
        let standardTitleHeight = standardTitle.frame.height
        XCTAssertTrue(isV234ElementFullyVisible(standardTitle, in: standardApp))
        attachV234State(standardApp, named: "Cabeçalho em tamanho padrão")

        let standardTimestamp = v234RecordedAt(standardApp)
        show(standardApp, standardTimestamp, swipeLimit: 8)
        XCTAssertEqual(normalizedLabel(standardTimestamp.label), "Registrado em 22 de nov. de 2026, 9:30:00")
        let standardTimestampHeight = standardTimestamp.frame.height
        XCTAssertTrue(isV234ElementFullyVisible(standardTimestamp, in: standardApp))
        attachV234State(standardApp, named: "Data de registro em tamanho padrão")
        standardApp.terminate()

        let app = try launchV234Fixture()
        let originalVersion = openV234MovementDetail(app)
        XCTAssertEqual(originalVersion.label, "Registro original")
        XCTAssertGreaterThan(originalVersion.frame.height, standardTitleHeight)
        XCTAssertTrue(isV234ElementFullyVisible(originalVersion, in: app), "Registro original precisa estar inteiro na área visível")
        attachV234State(app, named: "Cabeçalho em Dynamic Type XXXL")
        XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this SwiftUI.AccessibilityNode"
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this SwiftUI.AccessibilityNode",
            occurrenceIndex: 1
        ), "A second issue with the same signature must remain a failure")
        XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this element"
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: false,
            isPad: false,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this SwiftUI.AccessibilityNode"
        ))
        XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: true,
            identifier: "mvp.movementAudit.versionTitle",
            label: "Registro original",
            detail: "User will not be able to change the font size of this SwiftUI.AccessibilityNode"
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: true,
            identifier: "mvp.movementAudit.versionTitle",
            label: "Registro original",
            detail: "User will not be able to change the font size of this SwiftUI.AccessibilityNode",
            occurrenceIndex: 1
        ), "A second issue on the same element must remain a failure")
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: true,
            identifier: "mvp.movementAudit.versionTitle",
            label: "Registro original",
            detail: "A different Dynamic Type issue"
        ), "The element identity alone must not suppress a different issue")
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: true,
            identifier: "another.element",
            label: "Registro original",
            detail: "User will not be able to change the font size of this SwiftUI.AccessibilityNode"
        ), "A matching signature on another element must remain a failure")
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "A different Dynamic Type issue"
        ))
        XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: true,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this UILabel"
        ))
        XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: true,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this UILabel",
            occurrenceIndex: 1
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: false,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this UILabel"
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: true,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this SwiftUI.AccessibilityNode"
        ))
        XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: true,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this UILabel",
            occurrenceIndex: 2
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true,
            isPad: true,
            hasElement: false,
            identifier: nil,
            label: nil,
            detail: "User will not be able to change the font size of this UILabel",
            occurrenceIndex: 3
        ), "A fourth iPad issue with the same signature must remain a failure")
        let expectedV3DynamicTypeIssueCount = UIDevice.current.userInterfaceIdiom == .pad ? 3 : 1
        // The iPad keeps all three native TabView labels in this detail screen; isolation mapped one UILabel warning to each label.
        try auditV23Accessibility(app, expectingKnownDynamicTypeIssueCount: expectedV3DynamicTypeIssueCount)

        let timestamp = v234RecordedAt(app)
        XCTAssertTrue(timestamp.waitForExistence(timeout: 10))
        for _ in 0..<8 where !isV234ElementFullyVisible(timestamp, in: app) {
            let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.39))
            if timestamp.frame.minY < app.navigationBars["Lançamento"].frame.maxY {
                upper.press(forDuration: 0.1, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0)
            } else {
                lower.press(forDuration: 0.1, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
            }
        }
        attachV234State(app, named: "Data completa em Dynamic Type XXXL")
        XCTAssertEqual(normalizedLabel(timestamp.label), "Registrado em 22 de nov. de 2026, 9:30:00")
        XCTAssertGreaterThan(timestamp.frame.height, standardTimestampHeight)
        XCTAssertTrue(isV234ElementFullyVisible(timestamp, in: app), "Data completa precisa estar inteira na área visível")
        XCTAssertFalse(timestamp.label.contains("…"))
    }

    @MainActor
    func testMovementDetailSurvivesTabSwitchAndBackground() throws {
        let app = try launchV234Fixture(standardTextSize: true)
        let balance = app.staticTexts["mvp.account.balance"]
        XCTAssertTrue(balance.waitForExistence(timeout: 10))
        attachScreen(app, named: "Home · standard text size")
        let recentMovement = app.buttons.matching(identifier: "mvp.home.recentMovement").firstMatch
        show(app, recentMovement, swipeLimit: 8)
        XCTAssertTrue(recentMovement.isHittable)
        attachScreen(app, named: "Recent movements on Home")
        let homeTab = app.buttons.matching(identifier: "mvp.tab.home").firstMatch
        let movementsTab = app.buttons.matching(identifier: "mvp.tab.movements").firstMatch
        tap(movementsTab)
        XCTAssertTrue(app.navigationBars["Movimentações"].waitForExistence(timeout: 8))
        attachScreen(app, named: "Movement history · standard text size")
        let expense = v234Expense(app)
        show(app, expense)
        tap(expense)
        let detail = app.staticTexts["mvp.history.canonicalID"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        tap(homeTab)
        tap(movementsTab)
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        attachScreen(app, named: "Movement detail after returning to the app")

        tap(homeTab)
        let allMovements = app.buttons["mvp.history.open"]
        show(app, allMovements)
        tap(allMovements)
        XCTAssertTrue(app.navigationBars["Movimentações"].waitForExistence(timeout: 8))
        XCTAssertFalse(detail.exists)
        app.swipeDown()
        XCTAssertTrue(app.searchFields["Buscar por descrição"].waitForExistence(timeout: 8))
    }

#if compiler(>=6.4)
    @MainActor
    func testVoiceOverReadsMovementDescriptionAndAmount() throws {
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("VoiceOver automation requires iOS 27.")
        }
        let app = try launchV234Fixture(standardTextSize: true)
        openV234History(app)
        let expense = v234Expense(app)
        show(app, expense)
        tap(expense)
        XCTAssertTrue(app.staticTexts["mvp.history.canonicalID"].waitForExistence(timeout: 10))

        let service = XCUIDevice.shared.voiceOverService
        try service.enable()
        defer { try? service.disable() }
        var descriptions: [String] = []
        for _ in 0..<24 {
            descriptions.append(try service.moveForward().utterance)
            if descriptions.contains(where: { $0.localizedCaseInsensitiveContains("Padaria V234") }),
               descriptions.contains(where: { $0.localizedCaseInsensitiveContains("despesa") && $0.contains("55") }) {
                break
            }
        }
        let evidence = XCTAttachment(string: descriptions.joined(separator: "\n"))
        evidence.name = "VoiceOver no detalhe da movimentação"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertTrue(descriptions.contains { $0.localizedCaseInsensitiveContains("Padaria V234") })
        XCTAssertTrue(descriptions.contains { $0.localizedCaseInsensitiveContains("despesa") && $0.contains("55") })
    }

    @MainActor
    func testVoiceOverReadsHomeBalanceAndHistoryRow() throws {
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("VoiceOver automation requires iOS 27.")
        }
        let app = try launchV234Fixture(standardTextSize: true, englishUnitedStates: true)
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$845.00")
        let service = XCUIDevice.shared.voiceOverService

        func readUntil(_ phrase: String, named name: String) throws -> String {
            try service.enable()
            defer { try? service.disable() }
            var current = try service.currentSpeech().utterance
            var speech = [current]
            for _ in 0..<25 {
                if current.localizedCaseInsensitiveContains(phrase) { break }
                current = try service.moveForward().utterance
                speech.append(current)
            }
            let attachment = XCTAttachment(string: speech.joined(separator: "\n"))
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            return speech.joined(separator: "\n")
        }

        let home = try readUntil("845", named: "VoiceOver — Home en-US")
        let balanceHeading = try XCTUnwrap(home.range(of: "Current balance", options: .caseInsensitive))
        let balance = try XCTUnwrap(home.range(of: "845"))
        XCTAssertLessThan(balanceHeading.lowerBound, balance.lowerBound)

        tap(app.buttons.matching(identifier: "mvp.tab.movements").firstMatch)
        let search = app.searchFields["Search by description"]
        tap(search)
        search.typeText("V234\n")
        let row = v234Expense(app)
        show(app, row)
        let history = try readUntil("Padaria V234", named: "VoiceOver — Histórico en-US")
        let movement = try XCTUnwrap(history.split(separator: "\n").first {
            $0.localizedCaseInsensitiveContains("Padaria V234")
        })
        let description = try XCTUnwrap(movement.range(of: "Padaria V234", options: .caseInsensitive))
        let money = String(movement[description.upperBound...]).lowercased()
        XCTAssertNotNil(money.range(of: #"\b55(?:[.,]00)?\b"#, options: .regularExpression))
        XCTAssertNotNil(money.range(
            of: #"r\$|\bbrl\b|\breais?\b|\bbrazilian real(s)?\b"#, options: .regularExpression
        ), "VoiceOver must identify the currency as BRL.")
        XCTAssertNotNil(money.range(
            of: #"[-−]\s*(?:r\$\s*)?55\b|\b(?:minus|negative|expense|debit)\b"#, options: .regularExpression
        ), "VoiceOver must identify the movement as an expense.")
    }

    @MainActor
    func testVoiceOverReadsSearchBeforeMovementAtXXXLAgainstLoopbackAPI() throws {
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("VoiceOver automation requires iOS 27.")
        }
        let app = try launchV234Fixture(englishUnitedStates: true)
        let movementsTab = app.buttons.matching(identifier: "mvp.tab.movements").firstMatch
        tap(movementsTab)

        let search = revealHistorySearchField(app, label: "Search by description")
        tap(search)
        search.typeText("V234\n")
        XCTAssertTrue(v234Expense(app).waitForExistence(timeout: 10))

        let service = XCUIDevice.shared.voiceOverService
        try service.enable()
        defer { try? service.disable() }
        var current = try service.currentSpeech().utterance
        var speech = [current]
        for _ in 0..<80 {
            if current.localizedCaseInsensitiveContains("Padaria V234") { break }
            current = try service.moveForward().utterance
            speech.append(current)
        }

        let spokenSequence = speech.joined(separator: "\n")
        let attachment = XCTAttachment(string: spokenSequence)
        attachment.name = "VoiceOver — busca antes da movimentação, XXXL en-US"
        attachment.lifetime = .keepAlways
        add(attachment)

        let searchPosition = try XCTUnwrap(spokenSequence.range(
            of: "Search field", options: .caseInsensitive
        ))
        let movementPosition = try XCTUnwrap(spokenSequence.range(
            of: "Padaria V234", options: .caseInsensitive
        ))
        XCTAssertLessThan(searchPosition.lowerBound, movementPosition.lowerBound)
    }
#endif

    @MainActor
    func testV3SemanticNavigationPreservesFiltersAgainstLoopbackAPI() throws {
        _ = try exerciseV3SemanticNavigation()
    }

    @MainActor
    func testV3HomeAccessibilityAfterHistoryNavigationAgainstLoopbackAPI() throws {
        let app = try exerciseV3SemanticNavigation()
        tap(app.buttons.matching(identifier: "mvp.tab.home").firstMatch)
        app.swipeDown()
        try auditV23Accessibility(app)
    }

    @MainActor
    func testHomeAndHistoryEnglishUnitedStatesAgainstLoopbackAPI() throws {
        let app = try launchV234Fixture(standardTextSize: true, englishUnitedStates: true)
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$845.00")
        XCTAssertTrue(app.navigationBars["Home"].exists)
        XCTAssertTrue(app.staticTexts["Current balance"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Checked at ")).firstMatch.exists)
        attachScreen(app, named: "Home en-US with BRL balance")

        let openHistory = app.buttons["mvp.history.open"]
        show(app, openHistory)
        XCTAssertEqual(openHistory.label, "See all transactions")
        tap(openHistory)
        XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Date range"].exists)

        let search = app.searchFields["Search by description"]
        tap(search)
        search.typeText("V234\n")
        let expense = v234Expense(app)
        show(app, expense)
        XCTAssertTrue(normalizedLabel(expense.label).contains("−R$55.00"))
        XCTAssertTrue(normalizedLabel(expense.label).contains("9:30 AM"))
        XCTAssertTrue(app.staticTexts["Nov 22, 2026"].exists)
        attachScreen(app, named: "Transactions en-US with a matching expense")

        let type = app.segmentedControls["mvp.history.type"]
        for _ in 0..<3 where !type.isHittable { app.swipeDown() }
        XCTAssertTrue(type.isHittable)
        tap(type.buttons["Income"])
        let noResults = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "no results")).firstMatch
        XCTAssertTrue(noResults.waitForExistence(timeout: 10))
        XCTAssertFalse(expense.exists)
        show(app, type)
        tap(type.buttons["Expenses"])
        let end = app.buttons["Filter through"]
        show(app, end)
        tap(end)
        let removeEndDate = app.buttons["Remove end date"]
        XCTAssertTrue(removeEndDate.waitForExistence(timeout: 10))
        let clear = app.buttons["Clear filters"]
        show(app, clear)
        attachScreen(app, named: "Transactions en-US with date and type filters")
        tap(clear)
        XCTAssertTrue(type.buttons["All"].isSelected)
        XCTAssertTrue(removeEndDate.waitForNonExistence(timeout: 8))
        XCTAssertEqual(search.value as? String, "V234")
        show(app, expense)
        XCTAssertTrue(expense.isHittable)
    }

    @MainActor
    func testHistorySearchAndDescriptionRemainSeparateAtXXXL_ptBRAgainstLoopbackAPI() throws {
        try verifyHistorySearchAndDescriptionAtXXXL(englishUnitedStates: false)
    }

    @MainActor
    func testHistorySearchAndDescriptionRemainSeparateAtXXXL_enUSAgainstLoopbackAPI() throws {
        try verifyHistorySearchAndDescriptionAtXXXL(englishUnitedStates: true)
    }

    @MainActor
    private func verifyHistorySearchAndDescriptionAtXXXL(englishUnitedStates: Bool) throws {
        let app = try launchV234Fixture(englishUnitedStates: englishUnitedStates)
        let movementsTab = app.tabBars.buttons.containing(.image, identifier: "list.bullet").firstMatch
        tap(movementsTab)
        XCTAssertTrue(movementsTab.isSelected)

        let searchLabel = englishUnitedStates ? "Search by description" : "Buscar por descrição"
        let search = revealHistorySearchField(app, label: searchLabel)
        let entry = app.descendants(matching: .any).matching(identifier: "mvp.history.entry")
            .matching(NSPredicate(format: "label CONTAINS %@", "Padaria V234")).firstMatch
        let movementEntries = app.descendants(matching: .any).matching(identifier: "mvp.history.entry")
        XCTAssertEqual(search.label, searchLabel)
        let localeName = englishUnitedStates ? "en-US" : "pt-BR"
        attachScreen(app, named: "Histórico XXXL \(localeName) — busca nativa")
        attachHierarchy(app, named: "Histórico XXXL \(localeName) — busca nativa")

        var searchOverlapsMovement = false
        for _ in 0..<8 {
            if search.isHittable {
                let searchFrame = search.frame
                for movement in movementEntries.allElementsBoundByIndex where movement.exists {
                    let movementFrame = movement.frame
                    guard movementFrame.width > 0, movementFrame.height > 0 else { continue }
                    if searchFrame.intersects(movementFrame) {
                        searchOverlapsMovement = true
                        attachScreen(app, named: "Busca XXXL intersecta movimentação \(localeName)")
                        attachHierarchy(app, named: "Busca XXXL intersecta movimentação \(localeName)")
                        break
                    }
                }
            }
            if entry.exists && entry.isHittable && app.frame.contains(entry.frame) { break }
            app.swipeUp()
        }
        XCTAssertFalse(
            searchOverlapsMovement,
            "The visible native search field must not overlap any movement description at XXXL."
        )
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertTrue(entry.isHittable, "The complete movement description must remain visible at XXXL.")
        XCTAssertTrue(app.frame.contains(entry.frame), "The movement description must be fully on screen at XXXL.")
        attachScreen(app, named: "Histórico XXXL \(localeName) — descrição visível sem sobreposição")
        attachHierarchy(app, named: "Histórico XXXL \(localeName) — descrição visível sem sobreposição")

        XCTAssertTrue(normalizedAccessibleText(entry).contains("Padaria V234"))

        for _ in 0..<8 where !search.isHittable { app.swipeDown() }
        XCTAssertTrue(search.isHittable, "The native search field must remain reachable after scrolling.")
        tap(search)
        search.typeText("Padaria\n")
        XCTAssertTrue(
            scrollHistoryEntryFullyIntoView(app, entry),
            "The filtered movement description must be fully visible after scrolling."
        )
        XCTAssertTrue(normalizedAccessibleText(entry).contains(englishUnitedStates ? "55.00" : "55,00"))
        XCTAssertTrue(entry.isHittable)
        XCTAssertTrue(app.frame.contains(entry.frame), "The filtered movement description must remain fully visible at XXXL.")
        tap(entry)
        XCTAssertTrue(app.staticTexts["mvp.history.canonicalID"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func revealHistorySearchField(_ app: XCUIApplication, label: String) -> XCUIElement {
        let search = app.searchFields[label]
        for _ in 0..<8 where !search.isHittable { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 10), "The native search field must be reachable after scrolling.")
        XCTAssertTrue(search.isHittable, "The native search field must be hittable after scrolling.")
        return search
    }

    @MainActor
    private func scrollHistoryEntryFullyIntoView(
        _ app: XCUIApplication,
        _ entry: XCUIElement,
        maxSwipes: Int = 8
    ) -> Bool {
        for _ in 0..<maxSwipes {
            if entry.exists && entry.isHittable && app.frame.contains(entry.frame) { return true }
            app.swipeUp()
        }
        return entry.exists && entry.isHittable && app.frame.contains(entry.frame)
    }

    @MainActor
    func testHistoryFiltersChangeResultsAgainstLoopbackAPI() throws {
        let app = try launchV234Fixture(standardTextSize: true)
        openV234History(app)
        let search = app.searchFields["Buscar por descrição"]
        let entries = app.descendants(matching: .any).matching(identifier: "mvp.history.entry")
        let original = "Padaria V234"
        let lastSecond = "Pádaria Limite"
        let nextDay = "Padaria Amanhã"
        let income = "Padaria Estorno"
        let unrelated = "Farmácia Hoje"
        let descriptions = [original, lastSecond, nextDay, income, unrelated]
        let fixtureDay = try XCTUnwrap(ProcessInfo.processInfo.environment["LENVER_HISTORY_FIXTURE_DAY"])
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        dateFormatter.dateFormat = "yyyy-MM-dd"

        func assertFixtureDay() {
            XCTAssertEqual(dateFormatter.string(from: Date()), fixtureDay,
                           "The history fixture and simulator must use the same São Paulo civil day. Start a fresh fixture.")
        }

        func revealControl(_ control: XCUIElement) {
            for _ in 0..<3 where !control.isHittable { app.swipeDown() }
            XCTAssertTrue(control.isHittable)
        }

        func assertResults(_ expected: Set<String>, after operation: String,
                           file: StaticString = #filePath, line: UInt = #line) {
            // Form materializes rows lazily. Reach the end of this small fixture before querying it.
            if !expected.isEmpty { app.swipeUp() }
            func visibleDescriptions() -> [String] {
                entries.allElementsBoundByIndex.map { element in
                    let label = element.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    return descriptions.first { label.contains($0) } ?? label
                }
            }
            let result = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let observed = visibleDescriptions()
                return observed.count == expected.count && Set(observed) == expected
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [result], timeout: 10), .completed,
                           "\(operation): esperado \(expected.sorted()), exibido \(visibleDescriptions())",
                           file: file, line: line)
        }

        func submitSearch(_ text: String, replacing previous: String = "") {
            revealControl(search)
            tap(search)
            let clearText = search.buttons.firstMatch
            if !previous.isEmpty && clearText.exists {
                tap(clearText)
            } else if !previous.isEmpty {
                search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
            }
            search.typeText(text + "\n")
        }

        assertFixtureDay()
        assertResults(Set(descriptions), after: "Histórico inicial")
        attachScreen(app, named: "Histórico sem filtros para medição de contraste")
        let unmatched = "SemPar000"
        submitSearch(unmatched)
        let emptyState = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", unmatched)).firstMatch
        XCTAssertTrue(emptyState.waitForExistence(timeout: 10))
        assertResults([], after: "Busca sem correspondência")
        let normalizedQuery = "PADARIA LIMITE"
        submitSearch(normalizedQuery, replacing: unmatched)
        assertResults([lastSecond], after: "Busca literal com caixa, acento e espaços diferentes")
        submitSearch("padaria", replacing: normalizedQuery)
        assertResults([original, lastSecond, nextDay, income], after: "Busca por substring")

        let type = app.segmentedControls["mvp.history.type"]
        revealControl(type)
        tap(type.buttons["Receitas"])
        assertResults([income], after: "Receitas com a consulta ativa")
        revealControl(type)
        tap(type.buttons["Despesas"])
        assertResults([original, lastSecond, nextDay], after: "Despesas com a consulta ativa")
        revealControl(type)
        tap(type.buttons["Todas"])
        assertResults([original, lastSecond, nextDay, income], after: "Todas com a consulta ativa")

        let start = app.buttons["Filtrar a partir de"]
        revealControl(start)
        assertFixtureDay()
        tap(start)
        assertFixtureDay()
        assertResults([lastSecond, nextDay, income], after: "Data inicial inclusiva")
        let end = app.buttons["Filtrar até"]
        revealControl(end)
        assertFixtureDay()
        tap(end)
        assertFixtureDay()
        assertResults([lastSecond, income], after: "Dia civil inclusivo nos dois limites")
        revealControl(type)
        tap(type.buttons["Despesas"])
        assertResults([lastSecond], after: "Busca, tipo e período em conjunto")
        attachScreen(app, named: "Histórico com busca, despesa e dia civil")

        let clear = app.buttons["Limpar filtros"]
        revealControl(clear)
        tap(clear)
        assertResults([original, lastSecond, nextDay, income], after: "Filtros limpos com a consulta preservada")
        revealControl(search)
        XCTAssertEqual(search.value as? String, "padaria")
    }

    @MainActor
    private func exerciseV3SemanticNavigation() throws -> XCUIApplication {
        let app = try launchV234Fixture()
        openV234History(app, swipeLimit: 8)
        let type = app.segmentedControls["mvp.history.type"].buttons["Despesas"]
        tap(type)
        tap(app.buttons["Filtrar até"])
        let removeEndDate = app.buttons["Remover data final"]
        XCTAssertTrue(removeEndDate.waitForExistence(timeout: 10))
        let endDate = app.datePickers["mvp.history.endDate"]
        let compactEndDate = app.staticTexts["mvp.history.endDate.value"].firstMatch
        func selectedEndDate() -> String? {
            compactEndDate.exists ? compactEndDate.label : endDate.value as? String
        }
        let initialDate = try XCTUnwrap(selectedEndDate())
        let search = app.searchFields["Buscar por descrição"]
        tap(search)
        search.typeText("Padaria\n")
        let expense = v234Expense(app)
        show(app, expense, swipeLimit: 8)
        tap(expense)
        XCTAssertTrue(app.staticTexts["mvp.history.canonicalID"].waitForExistence(timeout: 10))
        tap(app.navigationBars["Lançamento"].buttons.firstMatch)

        func assertFilters() {
            XCTAssertTrue(type.isSelected)
            XCTAssertTrue(removeEndDate.exists)
            XCTAssertEqual(selectedEndDate(), initialDate)
            XCTAssertEqual(search.value as? String, "Padaria")
        }
        app.swipeDown()
        attachV234State(app, named: "Filtros ao voltar do detalhe")
        assertFilters()

        let homeTab = app.buttons.matching(identifier: "mvp.tab.home").firstMatch
        let movementsTab = app.buttons.matching(identifier: "mvp.tab.movements").firstMatch
        tap(homeTab)
        XCTAssertTrue(homeTab.isSelected)
        XCTAssertTrue(app.navigationBars["Início"].exists)
        let homeHistory = app.buttons["mvp.history.open"]
        show(app, homeHistory, swipeLimit: 8)
        XCTAssertTrue(homeHistory.isHittable)
        attachScreen(app, named: "Home XXXL: ação inferior alcançável")
        tap(movementsTab)
        XCTAssertTrue(movementsTab.isSelected)
        XCTAssertTrue(app.navigationBars["Movimentações"].waitForExistence(timeout: 10))
        app.swipeDown()
        attachV234State(app, named: "Filtros após alternar abas")
        assertFilters()
        show(app, expense, swipeLimit: 8)
        XCTAssertTrue(expense.isHittable)
        let viewportBottom = app.tabBars.firstMatch.frame.minY
        let swipeStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
        let swipeEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.46))
        for _ in 0..<3 where expense.frame.maxY > viewportBottom {
            swipeStart.press(forDuration: 0.1, thenDragTo: swipeEnd, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertTrue(expense.isHittable)
        XCTAssertLessThanOrEqual(expense.frame.maxY, viewportBottom)
        XCTAssertGreaterThanOrEqual(expense.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(expense.frame.maxX, app.frame.maxX)
        XCTAssertTrue(normalizedLabel(expense.label).contains("Padaria V234, −R$ 55,00, 9:30"))
        attachV234State(app, named: "Linha do Histórico em XXXL")

        let clearFilters = app.buttons["Limpar filtros"]
        // Filters precede the results. A lazy Form may omit this button until we scroll back.
        for _ in 0..<8 {
            if clearFilters.isHittable && clearFilters.frame.minY >= app.navigationBars.firstMatch.frame.maxY
                && clearFilters.frame.maxY <= viewportBottom {
                break
            }
            swipeEnd.press(forDuration: 0.1, thenDragTo: swipeStart, withVelocity: .slow, thenHoldForDuration: 0)
        }
        attachV234State(app, named: "Limpar filtros alcançável em XXXL")
        XCTAssertTrue(clearFilters.isHittable)
        XCTAssertGreaterThanOrEqual(clearFilters.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertLessThanOrEqual(clearFilters.frame.maxY, viewportBottom)
        tap(clearFilters)
        XCTAssertTrue(app.segmentedControls["mvp.history.type"].buttons["Todas"].isSelected)
        XCTAssertTrue(removeEndDate.waitForNonExistence(timeout: 8))
        XCTAssertEqual(search.value as? String, "Padaria")
        attachScreen(app, named: "Filtros limpos com a busca preservada em XXXL")
        return app
    }

    @MainActor
    func testV3S02PreservesBalanceAgainstLoopbackAPI() throws {
        let app = try launchV234Fixture()
        let balance = app.staticTexts["mvp.account.balance"]
        show(app, balance, swipeLimit: 8)
        waitForLabel(balance, "R$\u{00A0}845,00")
        let checkBalance = app.buttons["Conferir saldo"].firstMatch
        show(app, checkBalance)
        tap(checkBalance)
        let observed = app.textFields["mvp.check.amount"]
        tap(observed)
        observed.typeText("800,00")
        let reviewCheck = app.buttons["Revisar conferência"]
        show(app, reviewCheck)
        tap(reviewCheck)

        assertV234S02Values(app, named: "Prévia da conferência S02")
        let confirmCheck = app.buttons["Confirmar conferência"]
        show(app, confirmCheck)
        tap(confirmCheck)
        let done = app.buttons["mvp.check.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        assertV234S02Values(app, named: "Recibo da conferência S02")
        show(app, done)
        tap(done)
        waitForLabel(balance, "R$\u{00A0}845,00")
        attachScreen(app, named: "Saldo preservado após S02")
    }

    @MainActor
    private func openV234History(_ app: XCUIApplication, swipeLimit: Int = 4) {
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$\u{00A0}845,00")
        let openHistory = app.buttons["mvp.history.open"]
        show(app, openHistory, swipeLimit: swipeLimit)
        XCTAssertTrue(openHistory.isHittable)
        tap(openHistory)
    }

    @MainActor
    private func openV234MovementDetail(_ app: XCUIApplication) -> XCUIElement {
        openV234History(app)
        let expense = v234Expense(app)
        show(app, expense)
        tap(expense)
        XCTAssertTrue(app.staticTexts["mvp.history.canonicalID"].waitForExistence(timeout: 10))

        let title = app.descendants(matching: .any).matching(identifier: "mvp.movementAudit.versionTitle").firstMatch
        func titleIsVisible() -> Bool {
            guard title.exists else { return false }
            let frame = title.frame
            let tabBar = app.tabBars.firstMatch
            let bottom = tabBar.exists ? tabBar.frame.minY : app.frame.maxY
            return frame.minY >= app.navigationBars["Lançamento"].frame.maxY && frame.maxY <= bottom
        }

        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.39))
        for _ in 0..<8 where !titleIsVisible() {
            lower.press(forDuration: 0.1, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTAssertTrue(titleIsVisible(), "Registro original precisa estar inteiro na área visível")
        return title
    }

    @MainActor
    private func v234RecordedAt(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["mvp.movementAudit.recordedAt"]
    }

    @MainActor
    private func isV234ElementFullyVisible(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        let tabBar = app.tabBars.firstMatch
        let bottom = tabBar.exists ? tabBar.frame.minY : app.frame.maxY
        return frame.minX >= app.frame.minX && frame.maxX <= app.frame.maxX &&
            frame.minY >= app.navigationBars["Lançamento"].frame.maxY && frame.maxY <= bottom
    }

    @MainActor
    private func v234Expense(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mvp.history.entry")
            .containing(NSPredicate(format: "label CONTAINS %@", "Padaria V234")).firstMatch
    }

    @MainActor
    private func assertV234S02Values(_ app: XCUIApplication, named name: String) {
        let difference = app.staticTexts.matching(identifier: "mvp.check.originalDifference").firstMatch
        let visible = difference.waitForExistence(timeout: 10)
        attachV234State(app, named: name)
        XCTAssertTrue(visible)
        XCTAssertTrue(accessibleText(difference).contains("+R$\u{00A0}45,00"))
        for (label, amount) in [("Valor informado", "800,00"), ("Saldo calculado na conferência", "845,00")] {
            let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            XCTAssertTrue(accessibleText(row).contains("R$\u{00A0}" + amount))
        }
    }

    @MainActor
    private func attachV234State(_ app: XCUIApplication, named name: String) {
        attachScreen(app, named: name)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "\(name) — hierarquia"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }

    // XCTest omits the element identity for these known Dynamic Type issue signatures.
    private func matchesKnownDynamicTypeIssueSignature(
        isDynamicType: Bool,
        isPad: Bool,
        hasElement: Bool,
        identifier: String?,
        label: String?,
        detail: String,
        occurrenceIndex: Int = 0
    ) -> Bool {
        guard isDynamicType else { return false }
        // This screen emits three identical iPad UILabel issues; XCTest omits their target identities.
        if isPad {
            return !hasElement && occurrenceIndex < maximumRecognizedDynamicTypeIssueCount(isPad: true) &&
                detail == "User will not be able to change the font size of this UILabel"
        }

        let isKnownPhoneDetail =
            detail == "User will not be able to change the font size of this SwiftUI.AccessibilityNode" ||
            detail == "User will not be able to change the font size of this element"
        guard isKnownPhoneDetail,
              occurrenceIndex < maximumRecognizedDynamicTypeIssueCount(isPad: false) else { return false }
        guard hasElement else { return true }
        return identifier == "mvp.movementAudit.versionTitle" && label == "Registro original"
    }

    private func maximumRecognizedDynamicTypeIssueCount(isPad: Bool) -> Int {
        isPad ? 3 : 1
    }

    private func hasExpectedKnownDynamicTypeIssueCount(_ count: Int, expectedCount: Int) -> Bool {
        count == expectedCount
    }

    private func shouldIgnoreKnownDynamicTypeIssue(
        matchesKnownSignature: Bool,
        occurrenceIndex: Int,
        expectedCount: Int
    ) -> Bool {
        matchesKnownSignature && occurrenceIndex < expectedCount
    }

    @MainActor
    private func auditV23Accessibility(
        _ app: XCUIApplication,
        expectingKnownDynamicTypeIssueCount expectedCount: Int? = nil
    ) throws {
        var matchedKnownIssueCount = 0
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let expectedIssueCount = expectedCount ?? 0
        try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription]) { issue in
            let issueElement = issue.element
            let element = issueElement?.debugDescription ?? "Elemento não identificado"
            let attachment = XCTAttachment(string: "\(issue.detailedDescription)\n\(element)")
            attachment.name = "Elemento apontado pela auditoria"
            attachment.lifetime = .keepAlways
            self.add(attachment)

            let matchesKnownIssue = self.matchesKnownDynamicTypeIssueSignature(
                isDynamicType: issue.auditType == .dynamicType,
                isPad: isPad,
                hasElement: issueElement != nil,
                identifier: issueElement?.identifier,
                label: issueElement?.label,
                detail: issue.detailedDescription,
                occurrenceIndex: matchedKnownIssueCount
            )
            guard self.shouldIgnoreKnownDynamicTypeIssue(
                matchesKnownSignature: matchesKnownIssue,
                occurrenceIndex: matchedKnownIssueCount,
                expectedCount: expectedIssueCount
            ) else { return false }

            matchedKnownIssueCount += 1
            return true
        }
        if let expectedCount {
            XCTAssertTrue(
                hasExpectedKnownDynamicTypeIssueCount(matchedKnownIssueCount, expectedCount: expectedCount),
                "Expected exactly \(expectedIssueCount) known Dynamic Type issues on \(isPad ? "iPad" : "iPhone"); observed \(matchedKnownIssueCount)."
            )
        }
    }

    @MainActor
    func testTransactionReceiptAgainstLoopbackAPI() throws {
        let app = try launchV234Fixture()
        let balance = app.staticTexts["mvp.account.balance"]
        openV234Account(app)
        register(app, amountDigits: "5500", description: "Padaria V234", verifyV234Receipt: true)
        show(app, balance, swipeLimit: 8)
        waitForLabel(balance, "R$\u{00A0}845,00")
        attachScreen(app, named: "Saldo após Concluir")
    }

    @MainActor
    private func launchV234Fixture(
        standardTextSize: Bool = false,
        englishUnitedStates: Bool = false
    ) throws -> XCUIApplication {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["LENVER_V234_TEST_PORT"],
              let email = environment["LENVER_V234_TEST_EMAIL"] else {
            throw XCTSkip("Requires a fresh synthetic holder on a disposable loopback API.")
        }
        continueAfterFailure = false
#if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            try? XCUIDevice.shared.voiceOverService.disable()
        }
#endif
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-local-identity"]
        configureAppLocale(app, language: englishUnitedStates ? "en" : "pt-BR",
                           region: englishUnitedStates ? "en_US" : "pt_BR")
        if environment["LENVER_V234_USE_SYSTEM_TEXT_SIZE"] != "1" {
            let category = standardTextSize ? "UICTContentSizeCategoryL" : "UICTContentSizeCategoryAccessibilityXXXL"
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
        }
        app.launchEnvironment["LENVER_LOCAL_IDENTITY_PORT"] = port
        app.launchEnvironment["LENVER_IDENTITY_UI_TEST_CREDENTIALS"] = "1"
        app.launch()
        signOutOfExistingIdentitySession(app, label: englishUnitedStates ? "Sign Out" : "Sair")
        let submit = app.buttons["authentication.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 15), "The financial fixture must start signed out.")
        XCTAssertFalse(app.buttons["identity.open"].exists)
        XCTAssertFalse(app.staticTexts["mvp.account.balance"].exists)
        let emailField = app.textFields[englishUnitedStates ? "Email" : "E-mail"]
        focusV234TextField(emailField, in: app)
        emailField.typeText(email)
        let passwordField = app.secureTextFields[englishUnitedStates ? "Password" : "Senha"]
        focusV234TextField(passwordField, in: app)
        passwordField.typeText("disposable interface password")
        tap(submit)
        return app
    }

    @MainActor
    private func focusV234TextField(_ field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertTrue(field.isHittable)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "The text field must receive keyboard focus.")
    }

    @MainActor
    private func openV234Account(_ app: XCUIApplication) {
        let openAccount = app.buttons["Abrir conta pessoal em reais"]
        let balance = app.staticTexts["mvp.account.balance"]
        tap(openAccount)
        let openingAmount = app.textFields["mvp.account.openingAmount"]
        tap(openingAmount)
        openingAmount.typeText("900,00")
        let reviewOpening = app.buttons["Revisar abertura"]
        show(app, reviewOpening)
        tap(reviewOpening)
        let confirmOpening = app.buttons["Confirmar abertura"]
        show(app, confirmOpening)
        tap(confirmOpening)
        let receipt = app.buttons["mvp.intent.acknowledge"]
        show(app, receipt, swipeLimit: 8)
        tap(receipt)
        XCTAssertTrue(receipt.waitForNonExistence(timeout: 10))
        for _ in 0..<8 where !balance.exists { app.swipeDown() }
        show(app, balance, swipeLimit: 8)
        waitForLabel(balance, "R$\u{00A0}900,00")
    }

    @MainActor
    func testI1BRegistersAndRecoversCommittedSendAcrossRelaunchOverHTTPS() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I1B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I1-B HTTPS API and response-loss fixture.")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let baseURL = "https://localhost:55443"
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account"]
        configureAppLocale(app, language: "pt-BR", region: "pt_BR")
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = baseURL
        app.launch()
        if app.buttons["Sair"].waitForExistence(timeout: 2) { tap(app.buttons["Sair"]) }
        signIn(app, email: "i1b-a@example.test", password: "i1b disposable password")
        tap(app.buttons["Abrir conta pessoal em reais"])
        let base = app.textFields["mvp.account.openingAmount"]
        tap(base)
        base.typeText("900,00")
        tap(app.buttons["Revisar abertura"])
        tap(app.buttons["Confirmar abertura"])

        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 900,00")
        let standardBalanceHeight = balance.frame.height
        register(app, amountDigits: "5500", description: "FICTITIOUS-I1B-EXPENSE")
        waitForLabel(balance, "R$ 845,00")
        let confirmed = app.staticTexts["mvp.transaction.confirmedID"]
        show(app, confirmed)
        let expenseID = try XCTUnwrap(UUID(uuidString: confirmed.label))
        attachScreen(app, named: "Despesa confirmada")

        let registerMovement = app.buttons["Registrar movimentação"]
        for _ in 0..<4 where !registerMovement.isHittable {
            app.swipeDown()
        }
        XCTAssertTrue(registerMovement.isHittable, "Could not return to Home actions after the first transaction")
        register(app, amountDigits: "1000", description: "FICTITIOUS-I1B-RECOVERY", income: true, expectsReceipt: false)
        let pending = app.staticTexts["mvp.intent.pending"]
        show(app, pending)
        XCTAssertTrue(app.buttons["mvp.intent.retry"].exists)
        XCTAssertFalse(confirmed.exists)
        attachScreen(app, named: "Confirmação pendente")

        app.terminate()
        app.launch()
        show(app, pending)
        XCTAssertTrue(app.buttons["mvp.intent.retry"].exists)
        XCTAssertFalse(confirmed.exists)
        tap(app.buttons["Sair"])
        XCTAssertTrue(pending.waitForNonExistence(timeout: 10))
        XCTAssertFalse(balance.exists)
        signIn(app, email: "i1b-b@example.test", password: "i1b disposable password")
        tap(app.buttons["Conta antiga fictícia"])
        let noBase = app.staticTexts["Saldo indisponível. Esta conta ainda não tem uma base confirmada."]
        XCTAssertTrue(noBase.waitForExistence(timeout: 10))
        XCTAssertFalse(pending.exists)
        XCTAssertFalse(balance.exists)
        XCTAssertFalse(confirmed.exists)
        tap(app.buttons["Sair"])

        var request = URLRequest(url: try XCTUnwrap(URL(string: baseURL + "/__i1b/resume")))
        request.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)

        signIn(app, email: "i1b-a@example.test", password: "i1b disposable password")
        waitForLabel(balance, "R$ 855,00")
        show(app, confirmed)
        let recoveredID = try XCTUnwrap(UUID(uuidString: confirmed.label))
        XCTAssertNotEqual(expenseID, recoveredID)
        XCTAssertFalse(pending.exists)
        attachScreen(app, named: "Recuperação confirmada após novo login")

        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        waitForLabel(balance, "R$ 855,00")
        XCTAssertGreaterThan(balance.frame.height, standardBalanceHeight)
        let movementsTab = app.tabBars.buttons
            .containing(.image, identifier: "list.bullet").firstMatch
        tap(movementsTab)
        XCTAssertTrue(movementsTab.isSelected)
        let entries = app.descendants(matching: .any).matching(identifier: "mvp.history.entry")
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(entries.count, 2)
        let observedRows = entries.allElementsBoundByIndex.map {
            Set(normalizedLabel($0.label).components(separatedBy: ", "))
        }
        for (description, signedAmount) in [
            ("FICTITIOUS-I1B-RECOVERY", "+R$ 10,00"),
            ("FICTITIOUS-I1B-EXPENSE", "−R$ 55,00"),
        ] {
            XCTAssertEqual(observedRows.filter {
                $0.contains(description) && $0.contains(signedAmount)
            }.count, 1, "Expected one movement for \(description) with \(signedAmount).")
        }
        try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription])
        attachScreen(app, named: "Histórico em Dynamic Type máximo")
        attachHierarchy(app, named: "Hierarquia do histórico em Dynamic Type máximo")
        let homeTab = app.tabBars.buttons.containing(.image, identifier: "house.fill").firstMatch
        tap(homeTab)
        XCTAssertTrue(homeTab.isSelected)
        tap(app.buttons["Sair"])
    }

    @MainActor
    func testI2ChecksAndContinuesAfterInterruptedSendsOverHTTPS() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I2_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I2 HTTPS fixture.")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let baseURL = "https://localhost:55445"
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account"]
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = baseURL

        func fixture(_ action: String) async throws {
            var request = URLRequest(url: try XCTUnwrap(URL(string: baseURL + "/__i2/" + action)))
            request.httpMethod = "POST"
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        }

        app.launch()
        if app.buttons["Sair"].waitForExistence(timeout: 2) { tap(app.buttons["Sair"]) }
        signIn(app, email: "i2-a@example.test", password: "fictional i2 password")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 845,00")
        let standardBalanceHeight = balance.frame.height
        let startCheck = app.buttons["Conferir saldo"]
        show(app, startCheck)
        tap(startCheck)
        let observed = app.textFields["mvp.check.amount"]
        tap(observed)
        observed.typeText("800,00")
        let preview = app.buttons["Revisar conferência"]
        tap(preview)
        let previewError = app.staticTexts["mvp.check.message"]
        XCTAssertTrue(previewError.waitForExistence(timeout: 10))
        XCTAssertTrue(previewError.label.contains("Tente novamente"))
        XCTAssertEqual(observed.value as? String, "800,00")
        tap(preview)
        let confirm = app.buttons["Confirmar conferência"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        let original = app.descendants(matching: .any)["mvp.check.originalDifference"]
        XCTAssertTrue(original.label.contains("Divergência original"))
        XCTAssertTrue(accessibleText(original).contains("+R$ 45,00"))
        XCTAssertTrue(app.staticTexts["mvp.check.reference"].exists)
        attachScreen(app, named: "Prévia do saldo observado e da diferença assinada")
        tap(confirm)
        let pending = app.staticTexts["mvp.intent.pending"]
        show(app, pending)
        XCTAssertTrue(app.buttons["mvp.intent.retry"].exists)
        attachScreen(app, named: "Resultado da conferência incerto após interrupção HTTPS")

        try await fixture("expire")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.textFields["Email"].waitForExistence(timeout: 20))
        XCTAssertFalse(pending.exists)
        XCTAssertFalse(balance.exists)
        signIn(app, email: "i2-b@example.test", password: "fictional i2 password")
        XCTAssertTrue(app.buttons["Abrir conta pessoal em reais"].waitForExistence(timeout: 10))
        XCTAssertFalse(pending.exists)
        XCTAssertFalse(balance.exists)
        XCTAssertFalse(original.exists)
        tap(app.buttons["Sair"])

        try await fixture("release-check")
        signIn(app, email: "i2-a@example.test", password: "fictional i2 password")
        waitForLabel(balance, "R$ 845,00")
        show(app, original)
        XCTAssertTrue(accessibleText(original).contains("+R$ 45,00"))
        XCTAssertFalse(pending.exists)
        attachScreen(app, named: "Conferência recuperada com ação para registrar lançamento")

        register(app, amountDigits: "1800", description: "FICTITIOUS-I2-COFFEE", expectsReceipt: false)
        show(app, pending)
        XCTAssertFalse(app.staticTexts["mvp.transaction.confirmedID"].exists)
        app.terminate()
        try await fixture("release-coffee")
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        waitForLabel(balance, "R$ 827,00")
        XCTAssertGreaterThan(balance.frame.height, standardBalanceHeight)
        XCTAssertFalse(pending.exists)
        try await fixture("fail-list")
        let openChecks = app.descendants(matching: .any).matching(identifier: "mvp.checks.open").firstMatch
        show(app, openChecks)
        tap(openChecks)
        let retryList = app.buttons["Atualizar conferências"]
        show(app, retryList)
        let current = app.descendants(matching: .any)["mvp.check.currentBalance"]
        XCTAssertFalse(current.exists)
        XCTAssertFalse(original.exists)
        tap(retryList)
        show(app, current)
        XCTAssertEqual(current.label, "Saldo calculado atual")
        XCTAssertTrue(accessibleText(current).contains("R$ 827,00"))
        attachScreen(app, named: "Saldo calculado atual em Dynamic Type máximo")
        try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription])
        show(app, original)
        XCTAssertTrue(accessibleText(original).contains("+R$ 45,00"))
        XCTAssertTrue(app.staticTexts["mvp.check.reference"].exists)
        let remaining = app.descendants(matching: .any)["mvp.check.remainingDifference"]
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("+R$ 45,00"))
        try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription])
        attachScreen(app, named: "Saldo atual e pendência histórica com Dynamic Type máximo")
        tap(app.navigationBars.firstMatch.buttons.firstMatch)
        let coffeeID = app.staticTexts["mvp.transaction.confirmedID"]
        show(app, coffeeID)
        XCTAssertNotNil(UUID(uuidString: coffeeID.label))
    }

    @MainActor
    func testI3ReviewsLinksDefersAndRecoversConfirmedExpenseOverHTTPS() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I3_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I3 HTTPS fixture.")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let baseURL = "https://localhost:55448"
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account"]
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = baseURL
        app.launch()
        if app.buttons["Sair"].waitForExistence(timeout: 2) { tap(app.buttons["Sair"]) }
        signIn(app, email: "i3-a@example.test", password: "fictional i3 password")

        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 827,00")
        let standardBalanceHeight = balance.frame.height
        let checks = app.descendants(matching: .any).matching(identifier: "mvp.checks.open").firstMatch
        show(app, checks)
        tap(checks)

        openRecovery(app)
        enterRecovery(app, amount: "55,00", time: "")
        let error = app.staticTexts["mvp.recovery.error"]
        show(app, error)
        XCTAssertTrue(error.label.contains("Tente novamente"))
        let preview = app.buttons["mvp.recovery.preview"]
        show(app, preview)
        tap(preview)
        let candidate = app.buttons.matching(identifier: "mvp.recovery.candidate").firstMatch
        show(app, candidate)
        XCTAssertTrue(candidate.label.contains("Despesa anterior"))
        let deferAction = app.buttons["mvp.recovery.defer"]
        show(app, deferAction)
        tap(deferAction)
        let current = app.descendants(matching: .any)["mvp.check.currentBalance"]
        show(app, current)
        XCTAssertTrue(accessibleText(current).contains("R$ 827,00"))
        let deferredRequestCount = try await recoveryRequestCount(baseURL)
        XCTAssertEqual(deferredRequestCount, "0")

        openRecovery(app)
        enterRecovery(app, amount: "54,00", time: "")
        let history = app.buttons["mvp.recovery.history"]
        show(app, history)
        tap(history)
        let historicalExpense = app.buttons.matching(identifier: "mvp.recovery.historyMovement").firstMatch
        show(app, historicalExpense)
        XCTAssertTrue(historicalExpense.label.contains("Despesa anterior"))
        tap(historicalExpense)
        typeRecoveryEvidence(app, "Despesa conferida no histórico")
        let link = app.buttons["mvp.recovery.reviewLink"]
        show(app, link)
        tap(link)
        let confirmLink = app.buttons["mvp.recovery.confirm"]
        show(app, confirmLink)
        tap(confirmLink)
        show(app, current)
        XCTAssertTrue(accessibleText(current).contains("R$ 827,00"))

        openRecovery(app)
        enterRecovery(app, amount: "25,00", time: "08:00:00")
        typeRecoveryEvidence(app, "Comprovante de padaria")
        confirmDistinctRecovery(app)
        let retry = app.buttons["mvp.recovery.retry"]
        show(app, retry)
        attachScreen(app, named: "Recuperação com resposta HTTPS interrompida")
        app.terminate()
        app.launch()
        let stored = app.staticTexts["mvp.intent.pending"]
        show(app, stored)
        let beforeSwitch = try await recoveryRequestCount(baseURL)
        tap(app.buttons["Sair"])
        signIn(app, email: "i3-b@example.test", password: "fictional i3 password")
        XCTAssertTrue(app.buttons["Abrir conta pessoal em reais"].waitForExistence(timeout: 10))
        XCTAssertFalse(stored.exists)
        XCTAssertFalse(balance.exists)
        let afterSwitch = try await recoveryRequestCount(baseURL)
        XCTAssertEqual(beforeSwitch, afterSwitch)
        tap(app.buttons["Sair"])

        var release = URLRequest(url: try XCTUnwrap(URL(string: baseURL + "/__i3/release")))
        release.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: release)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        signIn(app, email: "i3-a@example.test", password: "fictional i3 password")
        waitForLabel(balance, "R$ 802,00")
        XCTAssertFalse(stored.exists)
        show(app, checks)
        tap(checks)
        let remaining = app.descendants(matching: .any)["mvp.check.remainingDifference"]
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("+R$ 20,00"))
        openRecovery(app)
        enterRecovery(app, amount: "20,00", time: "08:10:00")
        typeRecoveryEvidence(app, "Outro comprovante identificado")
        confirmDistinctRecovery(app)
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("R$ 0,00"))
        let original = app.descendants(matching: .any)["mvp.check.originalDifference"]
        show(app, original)
        XCTAssertTrue(accessibleText(original).contains("+R$ 45,00"))
        XCTAssertTrue(accessibleText(current).contains("R$ 782,00"))
        XCTAssertTrue(app.staticTexts["Resolvida por lançamentos identificados"].exists)

        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        waitForLabel(balance, "R$ 782,00")
        XCTAssertGreaterThan(balance.frame.height, standardBalanceHeight)
        show(app, checks)
        tap(checks)
        show(app, remaining)
        XCTAssertTrue(accessibleText(remaining).contains("R$ 0,00"))
        try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription])
        attachScreen(app, named: "Conferência resolvida com Dynamic Type máximo")
    }

    @MainActor
    func testApplicationLocalePreflightPortugueseBrazil() {
        verifyApplicationLocalePreflight(language: "pt-BR", region: "pt_BR", emailLabel: "E-mail")
    }

    @MainActor
    func testApplicationLocalePreflightEnglishUnitedStates() {
        verifyApplicationLocalePreflight(language: "en", region: "en_US", emailLabel: "Email")
    }

    @MainActor
    private func verifyApplicationLocalePreflight(language: String, region: String, emailLabel: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account"]
        configureAppLocale(app, language: language, region: region)
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:1"
        app.launch()
        XCTAssertTrue(app.textFields[emailLabel].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["authentication.submit"].exists)
        attachScreen(app, named: "Pré-voo de locale \(language)_\(region)")
        app.terminate()
    }

    @MainActor
    func testI5RequiresIdentityAndConfirmsBaseChangesOverHTTPS() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I5_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I5 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI5()
        signOutOfExistingIdentitySession(app)
        let password = "fictional i5 password"
        signIn(app, email: "i5-a@example.test", password: password)
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 827,00")

        openBaseAction(app, "suspend_base")
        let suspension = "Base em verificacao I5"
        typeAudit(app, amount: nil, reason: suspension)
        submitAuditPassword(app, "incorrect synthetic password")
        let blocked = app.staticTexts["mvp.audit.error"]
        show(app, blocked)
        XCTAssertTrue(accessibleText(blocked).contains("Nenhuma alteração foi enviada"))
        XCTAssertFalse(app.staticTexts["mvp.audit.receipt.id"].exists)
        XCTAssertFalse(app.staticTexts["mvp.audit.pending"].exists)
        attachScreen(app, named: "RF-039: senha incorreta e nenhum envio financeiro")
        _ = try confirmAuditReceipt(app, action: "Suspender saldo e conferências",
                                    reason: suspension, revision: "5", password: password)

        openBaseAction(app, "correct_base")
        let correction = "Base conferida I5"
        typeAudit(app, amount: "910,00", reason: correction)
        assertI4Amount(app, identifier: "mvp.audit.projectedBalance", amount: "R$ 837,00")
        submitAuditPassword(app, password)
        let pending = app.staticTexts["mvp.audit.pending"]
        show(app, pending)
        XCTAssertFalse(app.staticTexts["mvp.audit.receipt.id"].exists)
        let interrupted = try await i5Status("replay")
        XCTAssertEqual(interrupted, "interrupted")
        var release = URLRequest(url: i5URL.appending(path: "__i5/release"))
        release.httpMethod = "POST"
        let (_, released) = try await URLSession.shared.data(for: release)
        XCTAssertEqual((released as? HTTPURLResponse)?.statusCode, 204)
        let recover = app.buttons["Recuperar envio"]
        show(app, recover)
        tap(recover)
        _ = try readAuditReceipt(app, action: "Corrigir base inicial", reason: correction, revision: "6")
        let recovered = try await i5Status("replay")
        let attempts = try await i5Status("attempts")
        XCTAssertEqual(recovered, "verified")
        XCTAssertEqual(attempts, "1")
        waitForLabel(balance, "R$ 837,00")
        XCTAssertFalse(app.staticTexts["mvp.intent.pending"].exists)
    }

    @MainActor
    func testI5RefinesDayOnlyMovementUsingAccountZoneOverHTTPS() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I5_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I5 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI5()
        if app.buttons["Sair"].waitForExistence(timeout: 2) { tap(app.buttons["Sair"]) }
        signIn(app, email: "i5-c@example.test", password: "fictional i5 password")
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 827,00")

        openMovement(app, named: "Café depois do corte")
        let movement = app.staticTexts["mvp.history.canonicalID"]
        show(app, movement)
        let movementID = try XCTUnwrap(UUID(uuidString: movement.label))
        assertI4Amount(app, title: "Despesa", amount: "R$ 18,00")
        XCTAssertTrue(app.staticTexts["Café depois do corte"].exists)

        let refine = app.buttons["mvp.audit.refineOccurrence"]
        show(app, refine)
        tap(refine)
        let time = app.textFields["mvp.audit.instantTime"]
        show(app, time)
        tap(time)
        time.typeText("07:10:00")
        let reason = "Horário conferido no extrato I5"
        let reasonField = app.descendants(matching: .any).matching(identifier: "mvp.audit.reason").firstMatch
        show(app, reasonField)
        tap(reasonField)
        reasonField.typeText(reason)
        let preview = app.buttons["mvp.audit.preview"]
        show(app, preview)
        tap(preview)

        let previewHierarchy = XCTAttachment(string: app.debugDescription)
        previewHierarchy.name = "RF-041 preview raw values and accessibility hierarchy"
        previewHierarchy.lifetime = .keepAlways
        add(previewHierarchy)
        assertI4Amount(app, identifier: "mvp.audit.projectedBalance", amount: "R$ 827,00")
        let localInstant = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "07:10:00")).firstMatch
        show(app, localInstant)
        show(app, app.staticTexts["UTC−03:00"])
        show(app, app.staticTexts["Motivo: \(reason)"])

        let receiptID = try confirmAuditReceipt(
            app, action: "Informar horário do lançamento", reason: reason, revision: "5"
        )
        XCTAssertNotEqual(receiptID, movementID)
        assertI4Version(app, title: "Hora registrada", amount: "R$ 18,00", reason: reason)
        show(app, app.staticTexts["Dia 2026-11-18, sem hora informada"])
        let displayedMovement = app.staticTexts["mvp.history.canonicalID"]
        for _ in 0..<6 where !displayedMovement.isHittable { app.swipeDown() }
        XCTAssertTrue(displayedMovement.isHittable)
        XCTAssertEqual(try XCTUnwrap(UUID(uuidString: displayedMovement.label)), movementID)
        let recordedTime = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "7:10:00")).firstMatch
        show(app, recordedTime)
        XCTAssertTrue(app.staticTexts["Café depois do corte"].exists)
        let historyEvidence = XCTAttachment(string: app.debugDescription)
        historyEvidence.name = "RF-041 original movement and temporal version hierarchy"
        historyEvidence.lifetime = .keepAlways
        add(historyEvidence)

        selectI4Tab(app, "home")
        assertI4Amount(app, identifier: "mvp.account.balance", amount: "R$ 827,00")
        selectI4Tab(app, "review")
        assertI4Amount(app, identifier: "mvp.check.originalDifference", amount: "+R$ 45,00")
        assertI4Amount(app, identifier: "mvp.check.remainingDifference", amount: "+R$ 27,00")
        attachScreen(app, named: "RF-041: mesmo movimento refinado para 07:10 UTC−03:00")
    }

    @MainActor
    func testI5VerifiesOpeningRegistrationAndRecoveryOverHTTPS() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I5_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I5 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI5()
        if app.buttons["Sair"].waitForExistence(timeout: 2) { tap(app.buttons["Sair"]) }
        signIn(app, email: "i5-d@example.test", password: "fictional i5 password")
        tap(app.buttons["Abrir conta pessoal em reais"])
        let base = app.textFields["mvp.account.openingAmount"]
        tap(base)
        base.typeText("900,00")
        tap(app.buttons["Revisar abertura"])
        tap(app.buttons["Confirmar abertura"])
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 900,00")
        register(app, amountDigits: "5500", description: "Lancamento ficticio I5")
        waitForLabel(balance, "R$ 845,00")
        let check = app.buttons["Conferir saldo"]
        show(app, check)
        tap(check)
        let observed = app.textFields["mvp.check.amount"]
        tap(observed)
        observed.typeText("800,00")
        tap(app.buttons["Revisar conferência"])
        let confirm = app.buttons["Confirmar conferência"]
        show(app, confirm)
        tap(confirm)
        tap(app.buttons["mvp.check.done"])
        waitForLabel(balance, "R$ 845,00")
        tap(app.buttons["Sair"])

        signIn(app, email: "i5-c@example.test", password: "fictional i5 password")
        waitForLabel(balance, "R$ 827,00")
        openChecks(app)
        openRecovery(app)
        enterRecovery(app, amount: "25,00", time: "08:00:00")
        typeRecoveryEvidence(app, "Comprovante ficticio I5")
        confirmDistinctRecovery(app)
        let residual = app.descendants(matching: .any)["mvp.check.remainingDifference"]
        show(app, residual)
        XCTAssertTrue(accessibleText(residual).contains("+R$ 20,00"))
        attachScreen(app, named: "I5: recuperação retroativa no fluxo existente")
    }

    @MainActor
    func testI5ReadsBaseVersionDetailsAtMaximumDynamicType() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I5_HISTORY_TEST"] == "1" else {
            throw XCTSkip("Requires the completed I5 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI5(maximumDynamicType: true)
        if app.buttons["Sair"].waitForExistence(timeout: 2) { tap(app.buttons["Sair"]) }
        signIn(app, email: "i5-a@example.test", password: "fictional i5 password")
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 827,00")
        let versions = app.buttons["mvp.base.versions"]
        show(app, versions)
        tap(versions)

        let original = app.descendants(matching: .any)["mvp.base.version.amount.original"]
        show(app, original)
        XCTAssertTrue(accessibleText(original).contains("R$ 900,00"))
        XCTAssertFalse(app.descendants(matching: .any)["mvp.base.version.correct_base"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["mvp.base.version.suspend_base"].exists)
        attachScreen(app, named: "I5: base original em Dynamic Type máximo; correções bloqueadas")
        try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription])
    }

#if compiler(>=6.4)
    @MainActor
    func testI5VoiceOverReadsOriginalBalanceAndDifferenceWhileBaseChangesAreBlocked() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I5_VOICEOVER_TEST"] == "1", #available(iOS 27.0, *) else {
            throw XCTSkip("Requires iOS 27 and the disposable I5 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI5()
        if !app.buttons["Sair"].waitForExistence(timeout: 2) {
            signIn(app, email: "i5-a@example.test", password: "fictional i5 password")
        }
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 827,00")
        openChecks(app)
        XCTAssertTrue(app.descendants(matching: .any)["mvp.check.currentBalance"].waitForExistence(timeout: 10))
        let voiceOver = XCUIDevice.shared.voiceOverService
        try voiceOver.enable()
        defer { try? voiceOver.disable() }
        var expected = [
            ["Saldo calculado atual", "827"],
            ["Data e hora da conferência"],
            ["Divergência original", "mais", "45"],
            ["Divergência restante no corte", "mais", "45"],
        ]
        var spoken: [String] = []
        for _ in 0..<40 {
            let utterance = try voiceOver.moveForward().utterance
            spoken.append(utterance)
            if let next = expected.first, next.allSatisfy({ utterance.localizedCaseInsensitiveContains($0) }) {
                expected.removeFirst()
                if expected.isEmpty { break }
            }
        }
        let evidence = XCTAttachment(string: spoken.joined(separator: "\n"))
        evidence.name = "I5 VoiceOver utterances"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertTrue(expected.isEmpty, spoken.joined(separator: " | "))
    }
#endif

    private var i5URL: URL { URL(string: "https://localhost:55465")! }

    @MainActor
    private func launchI5(
        maximumDynamicType: Bool = false,
        language: String = "pt-BR",
        region: String = "pt_BR"
    ) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account", "-identity-v1"]
        configureAppLocale(app, language: language, region: region)
        if maximumDynamicType {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = i5URL.absoluteString
        app.launch()
        return app
    }

    @MainActor
    private func openBaseAction(_ app: XCUIApplication, _ action: String) {
        let link = app.descendants(matching: .any).matching(identifier: "mvp.audit.open.\(action)").firstMatch
        show(app, link)
        tap(link)
    }

    private func i5Status(_ action: String) async throws -> String {
        let (data, _) = try await URLSession.shared.data(from: i5URL.appending(path: "__i5/\(action)"))
        return String(decoding: data, as: UTF8.self)
    }

    @MainActor
    func testV44ProtectedCorrectionLookupAfterRelaunchAndHolderSwitch() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I4_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I4 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI4()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 782,00")
        openMovement(app, named: "Padaria I4")
        let correction = app.buttons["mvp.audit.correct"]
        show(app, correction)
        tap(correction)
        typeAudit(app, amount: "24,00", reason: "Valor do comprovante")
        submitAuditPassword(app, "fictional i4 password")

        let origin = try XCTUnwrap(URL(string: "https://localhost:55456"))
        let statusURL = origin.appending(path: "__i4/replay")
        func status() async throws -> String {
            let (bytes, _) = try await URLSession.shared.data(from: statusURL)
            return String(decoding: bytes, as: UTF8.self)
        }
        var interrupted = false
        for _ in 0..<30 {
            if try await status() == "interrupted" {
                interrupted = true
                break
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertTrue(interrupted)
        app.terminate()
        app.launch()

        let pending = app.staticTexts["mvp.intent.pending"]
        show(app, pending)
        let beforeSwitch = try await status()
        XCTAssertEqual(beforeSwitch, "interrupted")
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-b@example.test", password: "fictional i4 password")
        waitForLabel(balance, "R$ 782,00")
        XCTAssertFalse(pending.exists)
        let afterSwitch = try await status()
        XCTAssertEqual(afterSwitch, "interrupted")

        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        show(app, pending)
        var release = URLRequest(url: origin.appending(path: "__i4/release"))
        release.httpMethod = "POST"
        let (_, releaseResponse) = try await URLSession.shared.data(for: release)
        XCTAssertEqual((releaseResponse as? HTTPURLResponse)?.statusCode, 204)
        tap(app.buttons["mvp.intent.retry"])
        XCTAssertTrue(pending.waitForNonExistence(timeout: 10))
        let recovered = try await status()
        XCTAssertEqual(recovered, "verified")
        let receiptID = app.staticTexts["mvp.intent.receiptID"]
        show(app, receiptID)
        let rawID = receiptID.label.components(separatedBy: ",").last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotNil(rawID.flatMap(UUID.init(uuidString:)))
        attachScreen(app, named: "V4.4 · Recibo original recuperado")
        let acknowledged = app.buttons["mvp.intent.acknowledge"]
        show(app, acknowledged)
        tap(acknowledged)
        XCTAssertTrue(acknowledged.waitForNonExistence(timeout: 10))
        app.swipeDown()
        app.swipeDown()
        waitForLabel(balance, "R$ 783,00")
    }

    @MainActor
    func testV44BPrepareIntentForJointLocalLoss() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_V44B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable V4.4B HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI4()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")

        let initial = try await v44BState(holder: "a")
        XCTAssertEqual(initial["balanceMinor"] as? String, "78200")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 782,00")
        register(app, amountDigits: "100", description: "Reserva recuperável V4.4B", expectsReceipt: false)

        let pending = app.staticTexts["mvp.intent.pending"]
        show(app, pending)
        let state = try await waitForV44BState(holder: "a") { state in
            let rows = state["intentRows"] as? [[String: Any]] ?? []
            return rows.contains { $0["status"] as? String == "reserved" }
        }
        let intent = try v44BIntent(in: state, description: "Reserva recuperável V4.4B")
        let terms = try XCTUnwrap(intent["terms"] as? [String: Any])
        let fixture = try v44BFixture(in: state)
        XCTAssertEqual(state["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(state["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(intent["holder"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(intent["targetId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(terms["amountMinor"] as? String, "100")
        XCTAssertEqual(terms["description"] as? String, "Reserva recuperável V4.4B")
        XCTAssertEqual(terms["expectedRevision"] as? String, initial["revision"] as? String)
        XCTAssertEqual(fixture["scenario"] as? String, "reserve-loss")
        XCTAssertEqual(fixture["capturedIntentKey"] as? String, intent["intentKey"] as? String)
        XCTAssertEqual(fixture["reserveAttempts"] as? Int, 1)
        XCTAssertEqual(fixture["writeAttempts"] as? Int, 0)
        XCTAssertEqual(intent["receiptCount"] as? Int, 0)
        XCTAssertEqual(intent["movementCount"] as? Int, 0)
        XCTAssertEqual(state["balanceMinor"] as? String, initial["balanceMinor"] as? String)
        XCTAssertEqual(state["revision"] as? String, initial["revision"] as? String)
        app.terminate()
    }

    @MainActor
    func testV44BRecoverJointLocalLossReplayAndIsolation() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_V44B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable V4.4B HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI4()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")

        let initial = try await v44BState(holder: "a")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 782,00")
        let pending = app.staticTexts["mvp.intent.pending"]
        show(app, pending)
        let recovered = try await waitForV44BState(holder: "a") { state in
            let fixture = state["fixture"] as? [String: Any]
            return fixture?["receiptLookupMatched"] as? Bool == true
        }
        let original = try v44BIntent(in: recovered, description: "Reserva recuperável V4.4B")
        let originalKey = try XCTUnwrap(original["intentKey"] as? String)
        XCTAssertEqual(original["status"] as? String, "reserved")
        XCTAssertEqual(original["receiptCount"] as? Int, 0)
        XCTAssertEqual(original["movementCount"] as? Int, 0)

        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-b@example.test", password: "fictional i4 password")
        waitForLabel(balance, "R$ 782,00")
        XCTAssertTrue(app.buttons["Registrar movimentação"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(pending.waitForNonExistence(timeout: 10))
        let holderB = try await v44BState(holder: "b")
        XCTAssertNotEqual(holderB["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertTrue((holderB["pendingIntentKeys"] as? [String] ?? []).isEmpty)
        XCTAssertTrue((holderB["intentRows"] as? [[String: Any]] ?? []).isEmpty)

        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        show(app, pending)
        app.terminate()
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:55457"
        app.launch()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        waitForLabel(balance, "R$ 782,00")
        XCTAssertTrue(app.buttons["Registrar movimentação"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(pending.waitForNonExistence(timeout: 10))
        let isolatedEnvironment = try await v44BState(holder: "a", port: 55457)
        XCTAssertEqual(isolatedEnvironment["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(isolatedEnvironment["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertNotEqual(try XCTUnwrap(isolatedEnvironment["environment"] as? String),
                          try XCTUnwrap(initial["environment"] as? String))
        XCTAssertTrue(try XCTUnwrap(isolatedEnvironment["pendingIntentKeys"] as? [String]).isEmpty)
        XCTAssertTrue(try XCTUnwrap(isolatedEnvironment["intentRows"] as? [[String: Any]]).isEmpty)
        let beforeReplay = try await v44BState(holder: "a")
        XCTAssertTrue(try XCTUnwrap(beforeReplay["pendingIntentKeys"] as? [String]).contains(originalKey))
        XCTAssertEqual(try v44BFixture(in: beforeReplay)["writeAttempts"] as? Int, 0)

        app.terminate()
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:55456"
        app.launch()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        waitForLabel(balance, "R$ 782,00")
        show(app, pending)

        let resubmit = app.buttons["mvp.intent.resubmit"]
        show(app, resubmit)
        tap(resubmit)
        let acknowledgement = app.buttons["mvp.intent.acknowledge"]
        show(app, acknowledgement)
        let finalState = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Reserva recuperável V4.4B") else {
                return false
            }
            return intent["status"] as? String == "committed" &&
                intent["receiptCount"] as? Int == 1 &&
                intent["movementCount"] as? Int == 1
        }
        let committed = try v44BIntent(in: finalState, description: "Reserva recuperável V4.4B")
        let receipt = try XCTUnwrap(committed["receipt"] as? [String: Any])
        let fixture = try v44BFixture(in: finalState)
        XCTAssertEqual(finalState["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(finalState["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(receipt["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(receipt["amountMinor"] as? String, "100")
        XCTAssertEqual(receipt["description"] as? String, "Reserva recuperável V4.4B")
        XCTAssertEqual(fixture["capturedIntentKey"] as? String, originalKey)
        XCTAssertEqual(fixture["sameKeyAndTerms"] as? Bool, true)
        XCTAssertEqual(fixture["sameReservationWindow"] as? Bool, true)
        XCTAssertEqual(fixture["reserveAttempts"] as? Int, 2)
        XCTAssertEqual(fixture["writeAttempts"] as? Int, 1)
        XCTAssertGreaterThan(fixture["receiptLookupCount"] as? Int ?? 0, 0)
        XCTAssertEqual(fixture["receiptLookupMatched"] as? Bool, true)
        XCTAssertEqual(finalState["balanceMinor"] as? String, "78100")
        XCTAssertEqual(finalState["revision"] as? String, String(try v44BRevision(initial) + 1))

        let receiptID = try v44BUIReceiptID(app)
        XCTAssertEqual(
            UUID(uuidString: receiptID)?.uuidString,
            UUID(uuidString: try XCTUnwrap(receipt["id"] as? String))?.uuidString
        )
        attachScreen(app, named: "V4.4B · reserva recuperada, replay explícito e recibo único")
        app.swipeDown(velocity: .fast)
        waitForLabel(balance, "R$ 781,00")
        show(app, acknowledgement)
        tap(acknowledgement)
        XCTAssertTrue(acknowledgement.waitForNonExistence(timeout: 10))
        let acknowledged = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Reserva recuperável V4.4B") else {
                return false
            }
            return intent["acknowledgedAt"] is String
        }
        XCTAssertEqual(
            try v44BIntent(in: acknowledged, description: "Reserva recuperável V4.4B")["status"] as? String,
            "committed"
        )
    }

    @MainActor
    func testS06AdoptsLegacyAccountAndRecoversReceiptAfterRelaunch() throws {
        guard ProcessInfo.processInfo.environment["LENVER_S06_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable S06 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account", "-s06-ui-fixture"]
        configureAppLocale(app, language: "pt", region: "pt_BR")
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:55469"
        app.launch()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "s06@example.test", password: "fictional s06 password")
        tap(app.buttons["Conta legada S06"])
        XCTAssertTrue(app.staticTexts["Saldo indisponível. Esta conta ainda não tem uma base confirmada."]
            .waitForExistence(timeout: 15))
        tap(app.buttons["Definir base para esta conta"])
        let amount = app.textFields["mvp.account.openingAmount"]
        show(app, amount)
        tap(amount)
        amount.typeText("845")
        let review = app.buttons["Revisar adoção"]
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        XCTAssertTrue(review.isEnabled, "A revisão deve estar habilitada após informar o saldo")
        tap(review)
        let previewBase = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "845,00")).firstMatch
        XCTAssertTrue(previewBase.waitForExistence(timeout: 10), "A prévia deve exibir a base de R$ 845,00")
        let confirm = app.buttons["Confirmar adoção"]
        show(app, confirm)
        tap(confirm)
        show(app, app.staticTexts["mvp.intent.pending"])
        app.terminate()
        app.launch()
        let acknowledgement = app.buttons["mvp.intent.acknowledge"]
        show(app, acknowledgement, swipeLimit: 8)
        let identifier = app.staticTexts["mvp.intent.receiptID"]
        show(app, identifier)
        let rawID = identifier.label.components(separatedBy: ",").last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotNil(rawID.flatMap(UUID.init(uuidString:)))
        attachScreen(app, named: "S06 · recibo recuperado após reabrir o app")
        tap(acknowledgement)
        XCTAssertTrue(acknowledgement.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["Início"].waitForExistence(timeout: 15))
        let balance = app.staticTexts["mvp.account.balance"]
        let homeForm = app.collectionViews.firstMatch
        for _ in 0..<8 {
            if balance.exists && balance.isHittable { break }
            homeForm.swipeDown()
        }
        waitForLabel(balance, "R$ 827,00")
        XCTAssertTrue(balance.isHittable, "O saldo precisa estar visível na tela Início")
        attachScreen(app, named: "S06 · saldo de R$ 827,00")
    }

    @MainActor
    func testS06PostAdoptionFixturePresentsAcknowledgedBalance() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["LENVER_S06_HTTPS_TEST"] == "1",
              environment["LENVER_S06_POST_ADOPTION_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable post-adoption S06 fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account", "-s06-ui-fixture"]
        configureAppLocale(app, language: "pt", region: "pt_BR")
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:55469"
        app.launch()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "s06@example.test", password: "fictional s06 password")

        XCTAssertTrue(app.navigationBars["Início"].waitForExistence(timeout: 15))
        let balance = app.staticTexts["mvp.account.balance"]
        XCTAssertTrue(balance.waitForExistence(timeout: 15))
        XCTAssertTrue(balance.isHittable, "O saldo precisa estar visível na tela Início")
        XCTAssertEqual(normalizedLabel(balance.label), "R$ 827,00")
        attachScreen(app, named: "S06 · saldo R$ 827,00 após recibo reconhecido")
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "S06 · hierarquia do saldo pós-adoção"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }

    @MainActor
    func testV44BCanonicalReceiptRecoversWithoutDuplicateEffect() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_V44B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable V4.4B HTTPS fixture.")
        }
        continueAfterFailure = false
        let auditProtectedSurfaces = ProcessInfo.processInfo.environment["FINTECH_V44B_ACCESSIBILITY_TEST"] == "1"
        let app = launchI4(maximumDynamicType: auditProtectedSurfaces)
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")

        let initial = try await v44BState(holder: "a")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 782,00")
        register(app, amountDigits: "1234", description: "Resposta perdida V4.4B", expectsReceipt: false)
        let committed = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Resposta perdida V4.4B") else {
                return false
            }
            return intent["status"] as? String == "committed" &&
                intent["receiptCount"] as? Int == 1 &&
                intent["movementCount"] as? Int == 1
        }
        let committedIntent = try v44BIntent(in: committed, description: "Resposta perdida V4.4B")
        XCTAssertEqual(committed["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(committed["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(committedIntent["status"] as? String, "committed")
        XCTAssertEqual(committedIntent["receiptCount"] as? Int, 1)
        XCTAssertEqual(committedIntent["movementCount"] as? Int, 1)
        if auditProtectedSurfaces {
            let registration = app.navigationBars["Registrar movimentação"]
            let returnedHome = registration.waitForNonExistence(timeout: 40)
            if !returnedHome { attachScreen(app, named: "Registro ainda aberto após perda de resposta em AX5") }
            XCTAssertTrue(returnedHome)
            show(app, app.buttons["mvp.intent.retry"], swipeLimit: 12)
            XCTAssertTrue(app.staticTexts["mvp.intent.pending"].exists)
            attachScreen(app, named: "Envio protegido pendente em AX5")
            continueAfterFailure = true
            try auditV23Accessibility(app)
            continueAfterFailure = false
        } else {
            show(app, app.staticTexts["mvp.intent.pending"])
        }

        app.terminate()
        app.launch()
        let acknowledgement = app.buttons["mvp.intent.acknowledge"]
        show(app, acknowledgement, swipeLimit: auditProtectedSurfaces ? 12 : 4)
        let recovered = try await waitForV44BState(holder: "a") { state in
            (state["fixture"] as? [String: Any])?["receiptLookupMatched"] as? Bool == true
        }
        let intent = try v44BIntent(in: recovered, description: "Resposta perdida V4.4B")
        let receipt = try XCTUnwrap(intent["receipt"] as? [String: Any])
        let fixture = try v44BFixture(in: recovered)
        XCTAssertEqual(recovered["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(recovered["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(intent["status"] as? String, "committed")
        XCTAssertEqual(intent["receiptCount"] as? Int, 1)
        XCTAssertEqual(intent["movementCount"] as? Int, 1)
        XCTAssertEqual(receipt["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(receipt["amountMinor"] as? String, "1234")
        XCTAssertEqual(receipt["description"] as? String, "Resposta perdida V4.4B")
        XCTAssertGreaterThan(fixture["receiptLookupCount"] as? Int ?? 0, 0)
        XCTAssertEqual(fixture["receiptLookupMatched"] as? Bool, true)
        XCTAssertEqual(fixture["writeAttempts"] as? Int, 1)
        XCTAssertEqual(recovered["balanceMinor"] as? String, "76966")
        XCTAssertEqual(recovered["revision"] as? String, String(try v44BRevision(initial) + 1))
        let receiptID = try v44BUIReceiptID(app)
        XCTAssertEqual(
            UUID(uuidString: receiptID)?.uuidString,
            UUID(uuidString: try XCTUnwrap(receipt["id"] as? String))?.uuidString
        )
        attachScreen(app, named: "V4.4B · recibo canônico recuperado sem efeito duplicado")
        if auditProtectedSurfaces {
            attachScreen(app, named: "Recibo protegido recuperado em AX5")
            continueAfterFailure = true
            try auditV23Accessibility(app)
            continueAfterFailure = false
        }
        if auditProtectedSurfaces {
            for _ in 0..<12 {
                if balance.isHittable { break }
                app.swipeDown()
            }
            XCTAssertTrue(balance.exists && balance.isHittable)
        } else {
            show(app, balance)
        }
        waitForLabel(balance, "R$ 769,66")
        show(app, acknowledgement, swipeLimit: auditProtectedSurfaces ? 12 : 4)
        tap(acknowledgement)
        XCTAssertTrue(acknowledgement.waitForNonExistence(timeout: 10))
        let finalState = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Resposta perdida V4.4B") else {
                return false
            }
            return intent["acknowledgedAt"] is String
        }
        XCTAssertEqual(
            try v44BIntent(in: finalState, description: "Resposta perdida V4.4B")["receiptCount"] as? Int,
            1
        )
    }

    func testKnownDynamicTypeIssueNegativeControlsRejectMissingExtraAndWrongDevice() {
        for (isPad, expected) in [(false, 1), (true, 3)] {
            XCTAssertEqual(maximumRecognizedDynamicTypeIssueCount(isPad: isPad), expected)
            XCTAssertTrue(hasExpectedKnownDynamicTypeIssueCount(expected, expectedCount: expected))
            XCTAssertFalse(
                hasExpectedKnownDynamicTypeIssueCount(expected - 1, expectedCount: expected),
                "A missing known issue must fail the audit on \(isPad ? "iPad" : "iPhone")."
            )
            XCTAssertFalse(
                hasExpectedKnownDynamicTypeIssueCount(expected + 1, expectedCount: expected),
                "An extra known-signature issue must fail the audit on \(isPad ? "iPad" : "iPhone")."
            )
        }
        XCTAssertTrue(hasExpectedKnownDynamicTypeIssueCount(0, expectedCount: 0))
        XCTAssertFalse(hasExpectedKnownDynamicTypeIssueCount(1, expectedCount: 0), "A new iPhone warning must fail the zero-issue screen baseline.")
        XCTAssertTrue(shouldIgnoreKnownDynamicTypeIssue(matchesKnownSignature: true, occurrenceIndex: 0, expectedCount: 1))
        XCTAssertFalse(shouldIgnoreKnownDynamicTypeIssue(matchesKnownSignature: true, occurrenceIndex: 1, expectedCount: 1))
        XCTAssertFalse(shouldIgnoreKnownDynamicTypeIssue(matchesKnownSignature: true, occurrenceIndex: 0, expectedCount: 0))
        XCTAssertFalse(shouldIgnoreKnownDynamicTypeIssue(matchesKnownSignature: false, occurrenceIndex: 0, expectedCount: 1))

        let phoneSignature = "User will not be able to change the font size of this SwiftUI.AccessibilityNode"
        XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true, isPad: false, hasElement: false,
            identifier: nil, label: nil, detail: phoneSignature
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true, isPad: false, hasElement: false,
            identifier: nil, label: nil, detail: phoneSignature, occurrenceIndex: 1
        ))

        let padSignature = "User will not be able to change the font size of this UILabel"
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true, isPad: true, hasElement: false,
            identifier: nil, label: nil, detail: "A different iPad Dynamic Type issue"
        ), "A matching count cannot dismiss a different iPad issue signature.")
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true, isPad: true, hasElement: true,
            identifier: "mvp.tab.home", label: "Início", detail: padSignature
        ), "A matching count cannot dismiss an iPad issue with an element identity.")
        for index in 0..<maximumRecognizedDynamicTypeIssueCount(isPad: true) {
            XCTAssertTrue(matchesKnownDynamicTypeIssueSignature(
                isDynamicType: true, isPad: true, hasElement: false,
                identifier: nil, label: nil, detail: padSignature, occurrenceIndex: index
            ))
        }
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true, isPad: true, hasElement: false,
            identifier: nil, label: nil, detail: padSignature, occurrenceIndex: 3
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true, isPad: false, hasElement: false,
            identifier: nil, label: nil, detail: padSignature
        ))
        XCTAssertFalse(matchesKnownDynamicTypeIssueSignature(
            isDynamicType: true, isPad: true, hasElement: false,
            identifier: nil, label: nil, detail: phoneSignature
        ))
    }

    @MainActor
    func testV44BHomeDynamicTypeAuditAtAX5() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_V44B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable V4.4B HTTPS fixture.")
        }
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("This isolated audit targets the iPad tab bar.")
        }
        continueAfterFailure = false
        let app = launchI4(maximumDynamicType: true)
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 782,00")
        XCTAssertTrue(app.navigationBars["Início"].exists)
        for identifier in ["mvp.tab.home", "mvp.tab.movements", "mvp.tab.review"] {
            XCTAssertTrue(app.buttons[identifier].exists, "Expected iPad tab \(identifier).")
        }
        attachHierarchy(app, named: "Hierarquia Início iPad em Dynamic Type XXXL")
        attachScreen(app, named: "Início iPad em Dynamic Type XXXL")
        try auditV23Accessibility(app, expectingKnownDynamicTypeIssueCount: 3)
    }

    @MainActor
    func testV44BMovementDetailDynamicTypeAuditAtAX5() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_V44B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable V4.4B HTTPS fixture.")
        }
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            throw XCTSkip("This isolated audit targets the iPhone movement detail.")
        }
        continueAfterFailure = false
        let app = launchI4(maximumDynamicType: true)
        signOutOfExistingIdentitySession(app)
        let emailField = app.textFields.firstMatch
        tap(emailField)
        if let previous = emailField.value as? String, !["Email", "E-mail"].contains(previous), !previous.isEmpty {
            emailField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
        }
        emailField.typeText("i4-a@example.test")
        let passwordField = app.secureTextFields.firstMatch
        tap(passwordField)
        passwordField.typeText("fictional i4 password")
        let submit = app.buttons["authentication.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 15))
        XCTAssertTrue(submit.isEnabled)
        let returnKey = app.keyboards.buttons["Return"]
        XCTAssertTrue(
            returnKey.waitForExistence(timeout: 10),
            "The software keyboard must expose its native Return key."
        )
        XCTAssertTrue(returnKey.isHittable)
        returnKey.tap()
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: 5),
            "Return must close password editing before the sign-in button is tapped."
        )
        XCTAssertTrue(submit.exists, "Dismissing password editing must leave the sign-in form available.")
        XCTAssertFalse(app.staticTexts["mvp.account.balance"].exists, "Dismissing password editing must not submit the form.")
        XCTAssertTrue(
            submit.isHittable,
            "The sign-in button must be reachable after dismissing the software keyboard in this iPhone AX5 scenario."
        )
        attachHierarchy(app, named: "Autenticação iPhone AX5 com envio acessível")
        attachScreen(app, named: "Autenticação iPhone AX5 com envio acessível")
        submit.tap()
        let skipPasswordSave = app.buttons["Not Now"]
        for _ in 0..<3 {
            guard skipPasswordSave.waitForExistence(timeout: 3) else { break }
            skipPasswordSave.tap()
        }
        attachHierarchy(app, named: "Hierarquia iPhone após autenticação em Dynamic Type XXXL")
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 782,00")
        openMovement(app, named: "Padaria I4")
        XCTAssertTrue(app.navigationBars["Lançamento"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["mvp.history.canonicalID"].waitForExistence(timeout: 10))
        let originalVersion = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Registro original")
        ).firstMatch
        show(app, originalVersion, swipeLimit: 12)
        XCTAssertTrue(originalVersion.isHittable, "Registro original precisa estar visível em AX5")
        attachHierarchy(app, named: "Hierarquia detalhe Padaria I4 iPhone em Dynamic Type XXXL")
        attachScreen(app, named: "Detalhe do lançamento iPhone em Dynamic Type XXXL")
        try auditV23Accessibility(app, expectingKnownDynamicTypeIssueCount: 0)
    }

    @MainActor
    func testV44BClosesWithoutEffectAndRejectsLateWrite() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_V44B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable V4.4B HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI4()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        let initial = try await v44BState(holder: "a")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 782,00")
        register(app, amountDigits: "100", description: "Sem efeito V4.4B", expectsReceipt: false)

        let pending = app.staticTexts["mvp.intent.pending"]
        show(app, pending)
        let reserved = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Sem efeito V4.4B") else {
                return false
            }
            return intent["status"] as? String == "reserved"
        }
        let reservedIntent = try v44BIntent(in: reserved, description: "Sem efeito V4.4B")
        XCTAssertEqual(reserved["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(reserved["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(reservedIntent["holder"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(reservedIntent["targetId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(reservedIntent["receiptCount"] as? Int, 0)
        XCTAssertEqual(reservedIntent["movementCount"] as? Int, 0)
        closeV44BPending(app)
        XCTAssertTrue(pending.waitForNonExistence(timeout: 15))

        let closed = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Sem efeito V4.4B") else {
                return false
            }
            return intent["status"] as? String == "closed_no_effect" &&
                intent["acknowledgedAt"] is String
        }
        let closedIntent = try v44BIntent(in: closed, description: "Sem efeito V4.4B")
        XCTAssertEqual(closed["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(closed["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(closedIntent["holder"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(closedIntent["targetId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(closedIntent["receiptCount"] as? Int, 0)
        XCTAssertEqual(closedIntent["movementCount"] as? Int, 0)
        XCTAssertEqual(closed["balanceMinor"] as? String, initial["balanceMinor"] as? String)
        XCTAssertEqual(closed["revision"] as? String, initial["revision"] as? String)
        XCTAssertEqual(try v44BFixture(in: closed)["closeStatus"] as? String, "closed_no_effect")

        var lateWrite = URLRequest(url: try XCTUnwrap(URL(string: "https://localhost:55456/__i4/v44b/late-write")))
        lateWrite.httpMethod = "POST"
        let (data, response) = try await URLSession.shared.data(for: lateWrite)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let lateResult = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(lateResult["status"] as? Int, 409)
        XCTAssertEqual((lateResult["payload"] as? [String: Any])?["code"] as? String, "INTENT_CLOSED_NO_EFFECT")

        let afterLateWrite = try await v44BState(holder: "a")
        let stillClosed = try v44BIntent(in: afterLateWrite, description: "Sem efeito V4.4B")
        XCTAssertEqual(afterLateWrite["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(afterLateWrite["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(stillClosed["status"] as? String, "closed_no_effect")
        XCTAssertEqual(stillClosed["receiptCount"] as? Int, 0)
        XCTAssertEqual(stillClosed["movementCount"] as? Int, 0)
        XCTAssertEqual(afterLateWrite["balanceMinor"] as? String, initial["balanceMinor"] as? String)
        XCTAssertEqual(afterLateWrite["revision"] as? String, initial["revision"] as? String)
        XCTAssertEqual(try v44BFixture(in: afterLateWrite)["lateWriteStatus"] as? Int, 409)
    }

    @MainActor
    func testV44BStaleRevisionRequiresClosureAndNewConfirmation() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_V44B_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable V4.4B HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI4()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        let initial = try await v44BState(holder: "a")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 782,00")
        register(app, amountDigits: "1234", description: "Revisão obsoleta V4.4B", expectsReceipt: false)

        let pending = app.staticTexts["mvp.intent.pending"]
        show(app, pending)
        XCTAssertTrue(pending.label.contains("A conta mudou"))
        let conflict = try await waitForV44BState(holder: "a") { state in
            (state["fixture"] as? [String: Any])?["originalWriteStatus"] as? Int == 409
        }
        let oldIntent = try v44BIntent(in: conflict, description: "Revisão obsoleta V4.4B")
        let conflictFixture = try v44BFixture(in: conflict)
        XCTAssertEqual(oldIntent["status"] as? String, "reserved")
        XCTAssertEqual(oldIntent["holder"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(oldIntent["targetId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(oldIntent["receiptCount"] as? Int, 0)
        XCTAssertEqual(oldIntent["movementCount"] as? Int, 0)
        XCTAssertEqual(conflict["balanceMinor"] as? String, "78150")
        XCTAssertEqual(conflict["revision"] as? String, String(try v44BRevision(initial) + 1))
        let concurrent = try XCTUnwrap(conflictFixture["concurrentReceipt"] as? [String: Any])
        XCTAssertEqual(concurrent["amountMinor"] as? String, "50")
        XCTAssertEqual(concurrent["description"] as? String, "Concorrência V4.4B")

        closeV44BPending(app)
        XCTAssertTrue(pending.waitForNonExistence(timeout: 15))
        let closed = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Revisão obsoleta V4.4B") else {
                return false
            }
            return intent["status"] as? String == "closed_no_effect"
        }
        app.swipeDown(velocity: .fast)
        register(app, amountDigits: "1234", description: "Nova confirmação V4.4B")
        waitForLabel(balance, "R$ 769,16")
        let acknowledgement = app.buttons["mvp.intent.acknowledge"]
        show(app, acknowledgement)
        let expectedRevision = try v44BRevision(initial) + 2
        let finalState = try await waitForV44BState(holder: "a") { state in
            (state["revision"] as? String) == String(expectedRevision)
        }
        let old = try v44BIntent(in: finalState, description: "Revisão obsoleta V4.4B")
        let concurrentRow = try v44BIntent(in: finalState, description: "Concorrência V4.4B")
        let confirmed = try v44BIntent(in: finalState, description: "Nova confirmação V4.4B")
        let oldTerms = try XCTUnwrap(old["terms"] as? [String: Any])
        let confirmedTerms = try XCTUnwrap(confirmed["terms"] as? [String: Any])
        let receipt = try XCTUnwrap(confirmed["receipt"] as? [String: Any])
        XCTAssertEqual(old["status"] as? String, "closed_no_effect")
        XCTAssertEqual(old["holder"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(old["targetId"] as? String, initial["accountId"] as? String)
        XCTAssertNotEqual(old["intentKey"] as? String, confirmed["intentKey"] as? String)
        XCTAssertEqual(oldTerms["expectedRevision"] as? String, initial["revision"] as? String)
        XCTAssertEqual(old["receiptCount"] as? Int, 0)
        XCTAssertEqual(old["movementCount"] as? Int, 0)
        XCTAssertEqual(concurrentRow["status"] as? String, "committed")
        XCTAssertEqual(concurrentRow["receiptCount"] as? Int, 1)
        XCTAssertEqual(concurrentRow["movementCount"] as? Int, 1)
        XCTAssertEqual(confirmed["status"] as? String, "committed")
        XCTAssertEqual(confirmed["receiptCount"] as? Int, 1)
        XCTAssertEqual(confirmed["movementCount"] as? Int, 1)
        XCTAssertEqual(confirmedTerms["amountMinor"] as? String, "1234")
        XCTAssertEqual(confirmedTerms["expectedRevision"] as? String, String(try v44BRevision(initial) + 1))
        XCTAssertEqual(receipt["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(receipt["amountMinor"] as? String, "1234")
        XCTAssertEqual(receipt["description"] as? String, "Nova confirmação V4.4B")
        XCTAssertEqual(finalState["principalId"] as? String, initial["principalId"] as? String)
        XCTAssertEqual(finalState["accountId"] as? String, initial["accountId"] as? String)
        XCTAssertEqual(finalState["balanceMinor"] as? String, "76916")
        let receiptID = try v44BUIReceiptID(app)
        XCTAssertEqual(
            UUID(uuidString: receiptID)?.uuidString,
            UUID(uuidString: try XCTUnwrap(receipt["id"] as? String))?.uuidString
        )
        tap(acknowledgement)
        XCTAssertTrue(acknowledgement.waitForNonExistence(timeout: 10))
        let acknowledged = try await waitForV44BState(holder: "a") { state in
            guard let intent = try? self.v44BIntent(in: state, description: "Nova confirmação V4.4B") else {
                return false
            }
            return intent["acknowledgedAt"] is String
        }
        XCTAssertEqual(
            try v44BIntent(in: acknowledged, description: "Nova confirmação V4.4B")["status"] as? String,
            "committed"
        )
        XCTAssertEqual(
            try v44BIntent(in: closed, description: "Revisão obsoleta V4.4B")["status"] as? String,
            "closed_no_effect"
        )
    }

    @MainActor
    private func v44BState(holder: String, port: Int = 55456) async throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: "https://localhost:\(port)/__i4/v44b/state?holder=\(holder)"))
        let (data, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @MainActor
    private func waitForV44BState(
        holder: String,
        matching predicate: ([String: Any]) -> Bool
    ) async throws -> [String: Any] {
        var latest = try await v44BState(holder: holder)
        for _ in 0..<60 {
            if predicate(latest) { return latest }
            try await Task.sleep(for: .milliseconds(250))
            latest = try await v44BState(holder: holder)
        }
        XCTFail("The V4.4B fixture did not reach the expected persisted state.")
        return latest
    }

    @MainActor
    private func v44BIntent(in state: [String: Any], description: String) throws -> [String: Any] {
        let rows = try XCTUnwrap(state["intentRows"] as? [[String: Any]])
        return try XCTUnwrap(rows.first {
            ($0["terms"] as? [String: Any])?["description"] as? String == description
        })
    }

    @MainActor
    private func v44BFixture(in state: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap(state["fixture"] as? [String: Any])
    }

    @MainActor
    private func v44BRevision(_ state: [String: Any]) throws -> Int {
        try XCTUnwrap(Int(try XCTUnwrap(state["revision"] as? String)))
    }

    @MainActor
    private func v44BUIReceiptID(_ app: XCUIApplication) throws -> String {
        let receiptID = app.staticTexts["mvp.transaction.confirmedID"]
        show(app, receiptID)
        return try XCTUnwrap(UUID(uuidString: receiptID.label)?.uuidString)
    }

    @MainActor
    private func closeV44BPending(_ app: XCUIApplication) {
        let close = app.buttons["mvp.intent.close"]
        show(app, close)
        tap(close)
        tap(app.sheets.buttons["Encerrar sem efeito"])
    }

    @MainActor
    func testI4CorrectionRecoversAfterRelaunchOverHTTPS() async throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I4_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I4 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI4()
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        let balance = app.staticTexts["mvp.account.balance"]
        waitForLabel(balance, "R$ 782,00")
        let standardHeight = balance.frame.height

        openMovement(app, named: "Padaria I4")
        tap(app.buttons["mvp.audit.open.correct"])
        typeAudit(app, amount: "24,00", reason: "Valor do comprovante")
        let projected = app.descendants(matching: .any)["mvp.audit.projectedBalance"]
        show(app, projected)
        XCTAssertTrue(accessibleText(projected).contains("R$ 783,00"))
        let projectedDifference = app.descendants(matching: .any)["mvp.audit.projectedDifference"]
        show(app, projectedDifference)
        XCTAssertTrue(accessibleText(projectedDifference).contains("+R$ 1,00"))
        submitAuditPassword(app, "fictional i4 password")
        let replayURL = try XCTUnwrap(URL(string: "https://localhost:55456/__i4/replay"))
        var interrupted = false
        for _ in 0..<30 {
            let (status, _) = try await URLSession.shared.data(from: replayURL)
            if String(decoding: status, as: UTF8.self) == "interrupted" {
                interrupted = true
                break
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertTrue(interrupted, "The proxy must drop the response after commit before terminating the app.")
        app.terminate()

        var release = URLRequest(url: try XCTUnwrap(URL(string: "https://localhost:55456/__i4/release")))
        release.httpMethod = "POST"
        let (_, releaseResponse) = try await URLSession.shared.data(for: release)
        XCTAssertEqual((releaseResponse as? HTTPURLResponse)?.statusCode, 204)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        waitForLabel(balance, "R$ 783,00")
        XCTAssertGreaterThan(balance.frame.height, standardHeight)
        let retry = app.buttons["mvp.intent.retry"]
        show(app, retry)
        tap(retry)
        var replayed = false
        for _ in 0..<40 {
            let (proof, _) = try await URLSession.shared.data(from: replayURL)
            if String(decoding: proof, as: UTF8.self) == "verified" {
                replayed = true
                break
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertTrue(replayed)

        openChecks(app)
        let original = app.descendants(matching: .any)["mvp.check.originalDifference"]
        show(app, original)
        XCTAssertTrue(accessibleText(original).contains("+R$ 45,00"))
        let residual = app.descendants(matching: .any)["mvp.check.remainingDifference"]
        show(app, residual)
        XCTAssertTrue(accessibleText(residual).contains("+R$ 1,00"))
        try app.performAccessibilityAudit(for: [.dynamicType, .sufficientElementDescription])
        attachScreen(app, named: "I4 S03: R$ 1 reaberto, original R$ 45, Dynamic Type máximo")
    }

    @MainActor
    func testI4CorrectsAndShowsReceiptWithoutReplayOverHTTPS() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I4_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I4 HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = launchI4(portuguese: true)
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 782,00")
        openMovement(app, named: "Padaria I4")
        let movement = app.staticTexts["mvp.history.canonicalID"]
        show(app, movement)
        let movementID = try XCTUnwrap(UUID(uuidString: movement.label))
        let correct = app.buttons["mvp.audit.correct"]
        show(app, correct)
        tap(correct)
        let reason = "Valor do comprovante"
        typeAudit(app, amount: "24,00", reason: reason)
        assertI4Amount(app, identifier: "mvp.audit.projectedBalance", amount: "R$ 783,00")
        assertI4Amount(app, identifier: "mvp.audit.projectedDifference", amount: "+R$ 1,00")
        let receiptID = try confirmAuditReceipt(app, action: "Corrigir lançamento", reason: reason, revision: "7", password: "fictional i4 password")
        XCTAssertNotEqual(receiptID, movementID)

        assertI4Version(app, title: "Registro original", amount: "R$ 25,00")
        assertI4Version(app, title: "Correção", amount: "R$ 24,00", reason: reason)
        selectI4Tab(app, "home")
        assertI4Amount(app, identifier: "mvp.account.balance", amount: "R$ 783,00")
        selectI4Tab(app, "review")
        assertI4Amount(app, identifier: "mvp.check.originalDifference", amount: "+R$ 45,00")
        assertI4Amount(app, identifier: "mvp.check.remainingDifference", amount: "+R$ 1,00")
        attachScreen(app, named: "RF-036: divergência original e resíduo após correção")
    }

    @MainActor
    func testI4InvalidatesAndReplacesOverHTTPS() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I4_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires the disposable I4 HTTPS fixture with I4_V42B_SUCCESSION=1.")
        }
        continueAfterFailure = false
        let app = launchI4(portuguese: true)
        signOutOfExistingIdentitySession(app)
        signIn(app, email: "i4-b@example.test", password: "fictional i4 password")
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 782,00")
        openMovement(app, named: "Despesa duplicada I4")
        let movement = app.staticTexts["mvp.history.canonicalID"]
        show(app, movement)
        let movementID = try XCTUnwrap(UUID(uuidString: movement.label))
        let invalidate = app.buttons["mvp.audit.invalidate"]
        show(app, invalidate)
        tap(invalidate)
        let reason = "Lancamento duplicado"
        typeAudit(app, amount: nil, reason: reason)
        assertI4Amount(app, identifier: "mvp.audit.projectedBalance", amount: "R$ 802,00")
        assertI4Amount(app, identifier: "mvp.audit.projectedDifference", title: "Resíduo projetado", amount: "+R$ 20,00")
        _ = try confirmAuditReceipt(app, action: "Invalidar lançamento", reason: reason, revision: "8", password: "fictional i4 password")

        assertI4Version(app, title: "Invalidação", amount: "R$ 20,00", reason: reason)
        assertI4Version(app, title: "Registro original", amount: "R$ 20,00")
        show(app, movement)
        XCTAssertEqual(UUID(uuidString: movement.label), movementID)
        selectI4Tab(app, "home")
        assertI4Amount(app, identifier: "mvp.account.balance", amount: "R$ 802,00")
        selectI4Tab(app, "review")
        assertI4Amount(app, identifier: "mvp.check.originalDifference", title: "Divergência original", amount: "+R$ 45,00")
        assertI4Amount(app, identifier: "mvp.check.remainingDifference", title: "Divergência restante no corte", amount: "+R$ 20,00")
        attachScreen(app, named: "RF-037: resíduo após invalidação")

        let firstReason = "Erro de digitacao"
        let secondReason = "Valor revisto no comprovante"
        let replace = app.buttons.matching(identifier: "mvp.check.replace").firstMatch
        app.swipeDown(velocity: .fast)
        show(app, replace)
        tap(replace)
        assertI4Amount(app, title: "Valor registrado", amount: "R$ 802,00")
        typeAudit(app, amount: "801,00", reason: firstReason)
        assertI4Amount(app, identifier: "mvp.audit.projectedDifference", amount: "+R$ 1,00")
        let middle = try confirmAuditReceipt(app, action: "Substituir conferência", reason: firstReason, revision: "9", password: "fictional i4 password")

        show(app, replace)
        tap(replace)
        assertI4Amount(app, title: "Valor registrado", amount: "R$ 801,00")
        typeAudit(app, amount: "802,00", reason: secondReason)
        assertI4Amount(app, identifier: "mvp.audit.projectedDifference", amount: "R$ 0,00")
        let successor = try confirmAuditReceipt(app, action: "Substituir conferência", reason: secondReason, revision: "10", password: "fictional i4 password")

        let lineage = app.buttons.matching(identifier: "mvp.check.lineage").firstMatch
        show(app, lineage)
        tap(lineage)
        let identity = app.staticTexts["mvp.check.lineage.id"]
        waitForLabel(identity, successor.uuidString)
        XCTAssertNotEqual(middle, successor)
        assertI4Amount(app, title: "Valor informado", amount: "R$ 802,00")
        let predecessor = app.buttons["mvp.check.lineage.predecessor"]
        show(app, predecessor)
        tap(predecessor)
        waitForLabel(identity, middle.uuidString)
        assertI4Amount(app, title: "Valor informado", amount: "R$ 801,00")
        show(app, app.staticTexts["Motivo: \(firstReason)"])
        show(app, app.staticTexts["Motivo: \(secondReason)"])
        attachScreen(app, named: "RF-038: identidade de B e motivos de A→B e B→C")
        show(app, predecessor)
        tap(predecessor)
        show(app, identity)
        let original = try XCTUnwrap(UUID(uuidString: identity.label))
        XCTAssertNotEqual(original, middle)
        XCTAssertNotEqual(original, successor)
        assertI4Amount(app, title: "Valor informado", amount: "R$ 802,00")
        let next = app.buttons["mvp.check.lineage.successor"]
        show(app, next)
        tap(next)
        waitForLabel(identity, middle.uuidString)
        show(app, next)
        tap(next)
        waitForLabel(identity, successor.uuidString)
        attachScreen(app, named: "RF-038: identidade de C após navegação A→B→C")
    }

    @MainActor
    private func submitAuditPassword(_ app: XCUIApplication, _ password: String) {
        let field = app.secureTextFields["mvp.audit.password"]
        show(app, field)
        tap(field)
        field.typeText(password)
        let confirm = app.buttons["mvp.audit.confirm"]
        show(app, confirm)
        tap(confirm)
    }

    @MainActor
    private func confirmAuditReceipt(
        _ app: XCUIApplication, action: String, reason: String, revision: String, password: String? = nil
    ) throws -> UUID {
        if let password {
            submitAuditPassword(app, password)
        } else {
            let confirm = app.buttons["mvp.audit.confirm"]
            show(app, confirm)
            tap(confirm)
        }
        return try readAuditReceipt(app, action: action, reason: reason, revision: revision)
    }

    @MainActor
    private func readAuditReceipt(
        _ app: XCUIApplication, action: String, reason: String, revision: String
    ) throws -> UUID {
        let receipt = app.staticTexts["mvp.audit.receipt.id"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 10), "Recibo esperado para \(action)")
        let rawLabel = receipt.label
        let rawValue = receipt.value as? String
        let evidence = XCTAttachment(
            string: "label=\(String(reflecting: rawLabel))\nvalue=\(String(reflecting: rawValue))\n\n\(app.debugDescription)"
        )
        evidence.name = "Receipt accessibility hierarchy · \(action)"
        evidence.lifetime = .keepAlways
        add(evidence)
        let rawID = rawLabel.components(separatedBy: ",").last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let id = try XCTUnwrap(
            rawID.flatMap { UUID(uuidString: $0) },
            "UUID parsing failed for the final label field; label=\(String(reflecting: rawLabel)), value=\(String(reflecting: rawValue))"
        )
        let revisionElement = app.staticTexts["mvp.audit.receipt.revision"]
        XCTAssertTrue(revisionElement.waitForExistence(timeout: 10), "Revisão esperada para \(action)")
        let publishedRevision = revisionElement.label.components(separatedBy: ",").last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(publishedRevision, revision, "Revisão bruta publicada: \(String(reflecting: revisionElement.label))")
        let actionLabel = app.staticTexts.matching(NSPredicate(format: "label == %@", action)).firstMatch
        XCTAssertTrue(actionLabel.exists, "Ação publicada no recibo: \(action)")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", reason)).firstMatch.exists)
        attachScreen(app, named: "\(action), recibo \(id.uuidString), revisão \(revision)")
        tap(app.buttons["mvp.audit.done"])
        return id
    }

    @MainActor
    private func assertI4Version(_ app: XCUIApplication, title: String, amount: String, reason: String? = nil) {
        show(app, app.staticTexts[title])
        assertI4Amount(app, title: "Valor", amount: amount)
        if let reason { show(app, app.staticTexts["Motivo: \(reason)"]) }
        attachScreen(app, named: "I4: \(title), \(amount)")
    }

    @MainActor
    private func assertI4Amount(_ app: XCUIApplication, identifier: String? = nil, title: String? = nil, amount: String) {
        let query = identifier.map { app.staticTexts.matching(identifier: $0) } ?? app.staticTexts
        if let title {
            let expected = "\(title)\n\(amount)"
            let labels = [" ", "\u{00A0}", "\u{202F}"].map {
                expected.replacingOccurrences(of: "R$ ", with: "R$\($0)")
            }
            let matching = query.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
            show(app, matching)
            XCTAssertEqual(normalizedLabel(matching.label), expected)
        } else {
            let element = query.firstMatch
            show(app, element)
            XCTAssertTrue(normalizedLabel(element.label).split(separator: "\n").contains(Substring(amount)),
                          "Esperado: \(amount). Observado: \(element.label)")
        }
    }

    @MainActor
    private func selectI4Tab(_ app: XCUIApplication, _ name: String) {
        let tab = app.buttons.matching(identifier: "mvp.tab.\(name)").firstMatch
        if !tab.isSelected { tap(tab) }
        XCTAssertTrue(tab.isSelected, "A aba \(name) deve estar selecionada")
    }

#if compiler(>=6.4)
    @MainActor
    func testI4VoiceOverReadsTheReopenedDifference() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I4_VOICEOVER_TEST"] == "1", #available(iOS 27.0, *) else {
            throw XCTSkip("Requires iOS 27 and the completed I4 correction fixture.")
        }
        continueAfterFailure = false
        let app = launchI4()
        if !app.buttons["Sair"].waitForExistence(timeout: 2) {
            signIn(app, email: "i4-a@example.test", password: "fictional i4 password")
        }
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 783,00")
        openChecks(app)
        XCTAssertTrue(app.descendants(matching: .any)["mvp.check.currentBalance"].waitForExistence(timeout: 10))
        let voiceOver = XCUIDevice.shared.voiceOverService
        try voiceOver.enable()
        defer { try? voiceOver.disable() }
        var expected = [
            ["Saldo calculado atual", "783"],
            ["Divergência original", "mais", "45"],
            ["Divergência restante no corte", "mais", "1"],
        ]
        var spoken: [String] = []
        for _ in 0..<40 {
            let utterance = try voiceOver.moveForward().utterance
            spoken.append(utterance)
            if let next = expected.first, next.allSatisfy({ utterance.localizedCaseInsensitiveContains($0) }) {
                expected.removeFirst()
                if expected.isEmpty { break }
            }
        }
        let evidence = XCTAttachment(string: spoken.joined(separator: "\n"))
        evidence.name = "I4 VoiceOver utterances"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertTrue(expected.isEmpty, spoken.joined(separator: " | "))
    }
#endif

    @MainActor
    private func launchI4(
        portuguese: Bool = true,
        apiBaseURL: String = "https://localhost:55456",
        maximumDynamicType: Bool = false
    ) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account", "-identity-v1"]
        configureAppLocale(
            app,
            language: portuguese ? "pt-BR" : "en",
            region: portuguese ? "pt_BR" : "en_US"
        )
        if maximumDynamicType {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = apiBaseURL
        app.launch()
        return app
    }

    @MainActor
    private func configureAppLocale(_ app: XCUIApplication, language: String, region: String) {
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", region]
    }

    @MainActor
    private func openMovement(_ app: XCUIApplication, named name: String) {
        let movementsTab = app.buttons.matching(identifier: "mvp.tab.movements").firstMatch
        if !movementsTab.isSelected { tap(movementsTab) }
        XCTAssertTrue(movementsTab.isSelected)
        let row = app.buttons.matching(identifier: "mvp.history.entry")
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        show(app, row)
        tap(row)
    }

    @MainActor
    private func openChecks(_ app: XCUIApplication) {
        let checks = app.descendants(matching: .any).matching(identifier: "mvp.checks.open").firstMatch
        show(app, checks)
        tap(checks)
    }

    @MainActor
    private func typeAudit(_ app: XCUIApplication, amount: String?, reason: String) {
        if let amount {
            let field = app.textFields["mvp.audit.amount"]
            show(app, field)
            tap(field)
            field.typeText(amount)
        }
        let field = app.descendants(matching: .any).matching(identifier: "mvp.audit.reason").firstMatch
        show(app, field)
        tap(field)
        field.typeText(reason)
        let preview = app.buttons["mvp.audit.preview"]
        show(app, preview)
        tap(preview)
    }

    @MainActor
    private func openRecovery(_ app: XCUIApplication) {
        let recovery = app.descendants(matching: .any).matching(identifier: "mvp.recovery.open").firstMatch
        show(app, recovery)
        tap(recovery)
    }

    @MainActor
    private func enterRecovery(_ app: XCUIApplication, amount: String, time: String) {
        let value = app.textFields["mvp.recovery.amount"]
        show(app, value)
        if let previous = value.value as? String, previous != "Valor em reais", !previous.isEmpty {
            tap(value)
            value.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
        }
        tap(value)
        value.typeText(amount)
        if !time.isEmpty {
            let hour = app.textFields["mvp.recovery.time"]
            show(app, hour)
            tap(hour)
            hour.typeText(time)
        }
        let preview = app.buttons["mvp.recovery.preview"]
        show(app, preview)
        tap(preview)
    }

    @MainActor
    private func typeRecoveryEvidence(_ app: XCUIApplication, _ text: String) {
        let evidence = app.descendants(matching: .any).matching(identifier: "mvp.recovery.evidence").firstMatch
        show(app, evidence)
        tap(evidence)
        evidence.typeText(text)
    }

    @MainActor
    private func confirmDistinctRecovery(_ app: XCUIApplication) {
        let create = app.buttons["mvp.recovery.reviewCreate"]
        show(app, create)
        tap(create)
        let confirm = app.buttons["mvp.recovery.confirm"]
        show(app, confirm)
        tap(confirm)
    }

    private func recoveryRequestCount(_ baseURL: String) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: XCTUnwrap(URL(string: baseURL + "/__i3/count")))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return String(decoding: data, as: UTF8.self)
    }

#if compiler(>=6.4)
    @MainActor
    func testI3VoiceOverReadsResolutionAndPreservedDifference() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I3_VOICEOVER_TEST"] == "1", #available(iOS 27.0, *) else {
            throw XCTSkip("Requires iOS 27 and the completed S03 fixture.")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account"]
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:55448"
        app.launch()
        if !app.buttons["Sair"].waitForExistence(timeout: 2) {
            signIn(app, email: "i3-a@example.test", password: "fictional i3 password")
        }
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 782,00")
        let checks = app.descendants(matching: .any).matching(identifier: "mvp.checks.open").firstMatch
        attachScreen(app, named: "Conta antes de abrir a conferência no iOS 27")
        tap(checks)
        XCTAssertTrue(app.descendants(matching: .any)["mvp.check.currentBalance"].waitForExistence(timeout: 10))

        let voiceOver = XCUIDevice.shared.voiceOverService
        try voiceOver.enable()
        defer { try? voiceOver.disable() }
        XCTAssertTrue(voiceOver.isEnabled)
        let expected = [
            ["Saldo calculado atual", "782"],
            ["Resolvida por lançamentos identificados"],
            ["Valor informado", "800"],
            ["Divergência original", "mais", "45"],
            ["Divergência restante no corte", "0"],
        ]
        var spoken: [String] = []
        var next = 0
        for _ in 0..<35 {
            let speech = try voiceOver.moveForward().utterance
            spoken.append(speech)
            if expected[next].allSatisfy({ speech.localizedCaseInsensitiveContains($0) }) {
                next += 1
                if next == expected.count { break }
            }
        }
        let evidence = XCTAttachment(string: spoken.joined(separator: "\n"))
        evidence.name = "I3 VoiceOver utterances"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertEqual(next, expected.count, spoken.joined(separator: " | "))
    }
#endif

#if compiler(>=6.4)
    @MainActor
    func testI2VoiceOverReadsTheCutAndSeparateBalances() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I2_VOICEOVER_TEST"] == "1" else {
            throw XCTSkip("Requires the S02 HTTPS fixture after the coffee has been recovered.")
        }
        guard #available(iOS 27.0, *) else {
            throw XCTSkip("XCUIVoiceOverService requires iOS 27 or later.")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account"]
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:55445"
        app.launch()
        if !app.buttons["Sair"].waitForExistence(timeout: 2) {
            signIn(app, email: "i2-a@example.test", password: "fictional i2 password")
        }
        waitForLabel(app.staticTexts["mvp.account.balance"], "R$ 827,00")
        let link = app.descendants(matching: .any).matching(identifier: "mvp.checks.open").firstMatch
        show(app, link)
        tap(link)
        let current = app.descendants(matching: .any)["mvp.check.currentBalance"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))

        let voiceOver = XCUIDevice.shared.voiceOverService
        try voiceOver.enable()
        defer { try? voiceOver.disable() }
        XCTAssertTrue(voiceOver.isEnabled)

        let expected = [
            ["Saldo calculado atual", "827"],
            ["Divergência em aberto"],
            ["Data e hora da conferência"],
            ["Valor informado", "800"],
            ["Saldo calculado na conferência", "845"],
            ["Divergência original", "mais", "45"],
            ["Divergência restante no corte", "mais", "45"],
        ]
        var spoken: [String] = []
        var next = 0
        for _ in 0..<35 {
            let speech = try voiceOver.moveForward().utterance
            spoken.append(speech)
            if expected[next].allSatisfy({ speech.localizedCaseInsensitiveContains($0) }) {
                next += 1
                if next == expected.count { break }
            }
        }
        let evidence = XCTAttachment(string: spoken.joined(separator: "\n"))
        evidence.name = "VoiceOver utterances in navigation order"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertEqual(next, expected.count, spoken.joined(separator: " | "))
    }
#endif

    @MainActor
    func testSignInConfirmBaseAndReadOwnedBalanceOverHTTPS() throws {
        guard ProcessInfo.processInfo.environment["FINTECH_I1A_HTTPS_TEST"] == "1" else {
            throw XCTSkip("Requires a disposable HTTPS API and dedicated simulator.")
        }
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchArguments = ["-firstAccessDestination.v1", "authentication", "-staging", "-mvp-account"]
        app.launchEnvironment["LENVER_STAGING_API_BASE_URL"] = "https://localhost:55440"
        app.launch()

        if app.buttons["Sair"].exists { tap(app.buttons["Sair"]) }
        signIn(app, email: "i1a-a@example.test")
        tap(app.buttons["Abrir conta pessoal em reais"])

        let amount = app.textFields["mvp.account.openingAmount"]
        tap(amount)
        amount.typeText("900,25")
        tap(app.buttons["Revisar abertura"])
        tap(app.buttons["Confirmar abertura"])

        let balance = app.staticTexts["mvp.account.balance"]
        XCTAssertTrue(balance.waitForExistence(timeout: 15))
        XCTAssertEqual(balance.label, "R$ 900,25")
        attachScreen(app, named: "Saldo confirmado")
        tap(app.buttons["Sair"])
        XCTAssertTrue(balance.waitForNonExistence(timeout: 5))

        signIn(app, email: "i1a-b@example.test")
        tap(app.buttons["Conta antiga fictícia"])
        XCTAssertTrue(app.staticTexts["Saldo indisponível. Esta conta ainda não tem uma base confirmada."].waitForExistence(timeout: 10))
        XCTAssertFalse(balance.exists)
        attachScreen(app, named: "Conta sem base")
        tap(app.buttons["Sair"])
    }

    @MainActor
    private func signOutOfExistingIdentitySession(_ app: XCUIApplication, label: String = "Sair") {
        let account = app.buttons["identity.open"]
        if account.waitForExistence(timeout: 3) {
            tap(account)
            show(app, app.buttons[label].firstMatch)
            tap(app.buttons[label].firstMatch)
            tap(app.sheets.buttons[label].firstMatch)
        } else if app.buttons[label].exists {
            tap(app.buttons[label])
        }
    }

    @MainActor
    private func signIn(_ app: XCUIApplication, email: String, password: String = "i1a disposable password") {
        let emailField = app.textFields.firstMatch
        tap(emailField)
        if let previous = emailField.value as? String, !["Email", "E-mail"].contains(previous), !previous.isEmpty {
            emailField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
        }
        emailField.typeText(email)
        let passwordField = app.secureTextFields.firstMatch
        tap(passwordField)
        passwordField.typeText(password)
        let submit = app.buttons["authentication.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 15))
        XCTAssertTrue(submit.isEnabled)
        submit.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        let skipPasswordSave = app.buttons["Not Now"]
        for _ in 0..<3 {
            guard skipPasswordSave.waitForExistence(timeout: 3) else { break }
            skipPasswordSave.tap()
        }
    }

    @MainActor
    private func register(
        _ app: XCUIApplication, amountDigits: String, description: String,
        income: Bool = false, expectsReceipt: Bool = true, verifyV234Receipt: Bool = false
    ) {
        let open = app.buttons["Registrar movimentação"]
        show(app, open)
        tap(open)
        if income { tap(app.segmentedControls["createTransaction.type"].buttons["Receita"]) }
        let field = app.textViews["createTransaction.description"]
        tap(field)
        field.typeText(description)
        let amount = app.textFields["createTransaction.amount"]
        tap(amount)
        amount.typeText(amountDigits)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            let title = app.navigationBars["Registrar movimentação"].staticTexts["Registrar movimentação"]
            tap(title)
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        }
        let submit = app.buttons["createTransaction.submit"]
        show(app, submit)
        if verifyV234Receipt { attachScreen(app, named: "Antes do envio") }
        tap(submit)
        if expectsReceipt {
            let receipt = app.descendants(matching: .any)["createTransaction.status"]
            let receiptDescription = receipt.staticTexts["createTransaction.successDescription"]
            let receiptReady = receiptDescription.waitForExistence(timeout: 15)
            if verifyV234Receipt {
                attachScreen(app, named: "Após o envio")
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "Hierarquia após o envio"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
            }
            XCTAssertTrue(receiptReady, "O recibo não apareceu após o envio")
            if verifyV234Receipt {
                XCTAssertTrue(receipt.staticTexts["Lançamento registrado"].exists)
                let receiptType = receipt.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Despesa", "Despesa")
                ).firstMatch
                XCTAssertTrue(receiptType.exists)
                let receiptAmount = receipt.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "55,00", "55,00")
                ).firstMatch
                show(app, receiptAmount)
                XCTAssertTrue(receiptAmount.exists)
                XCTAssertEqual(receiptDescription.label, description)
            }
            let done = app.buttons.matching(identifier: "createTransaction.submit")
                .matching(NSPredicate(format: "label IN %@", ["Concluir", "Done"])).firstMatch
            show(app, done)
            if verifyV234Receipt {
                XCTAssertEqual(done.label, "Concluir")
                attachScreen(app, named: "Ação Concluir")
            }
            tap(done)
            if verifyV234Receipt { XCTAssertTrue(done.waitForNonExistence(timeout: 5)) }
        }
    }

    @MainActor
    private func show(_ app: XCUIApplication, _ element: XCUIElement, swipeLimit: Int = 4) {
        for _ in 0..<swipeLimit {
            if element.waitForExistence(timeout: 2) {
                let frame = element.frame
                let navigationBottom = app.navigationBars.firstMatch.frame.maxY
                if element.isHittable && frame.midY > navigationBottom && frame.midY < app.frame.maxY { return }
                if frame.midY <= navigationBottom {
                    app.swipeDown()
                    continue
                }
            }
            app.swipeUp()
        }
        XCTAssertTrue(element.exists && element.isHittable)
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, _ label: String) {
        let expected = normalizedLabel(label)
        let predicate = NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return self.normalizedLabel(element.label) == expected
        }
        let wait = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 15), .completed)
    }

    @MainActor
    private func normalizedLabel(_ value: String) -> String {
        value.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }

    @MainActor
    private func normalizedAccessibleText(_ element: XCUIElement) -> String {
        normalizedLabel(accessibleText(element))
    }

    @MainActor
    private func accessibleText(_ element: XCUIElement) -> String {
        [element.label, element.value as? String ?? ""].joined(separator: " ")
    }

    @MainActor
    private func attachScreen(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func attachHierarchy(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), file: file, line: line)
        element.tap()
    }
}
