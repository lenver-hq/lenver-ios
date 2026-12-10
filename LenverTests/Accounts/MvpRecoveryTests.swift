import CryptoKit
import Foundation
import Security
import Synchronization
import Testing
@testable import Lenver

@MainActor
struct MvpRecoveryTests {
    @Test(arguments: ["2", "1"])
    func attributionReceiptMatchesTheFrozenRevisionAndPrecedesReread(receiptRevision: String) async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.installAttribution(receiptRevision: receiptRevision)
        let model = try await fixture.model(token: "a")
        await model.load()
        let input = MvpAuditInput(accountId: RecoveryFixture.accountID, targetId: RecoveryFixture.checkID,
                                  action: .withdrawAttribution, reason: "Fictitious review")
        let preview = MvpAuditPreview(
            accountId: input.accountId, targetId: input.targetId, revision: "1",
            balanceMinor: "90000", projectedBalanceMinor: "90000", checks: [],
            previewToken: String(repeating: "0", count: 64), previousBaseMinor: nil, previousCoverageStart: nil,
            proposedBaseMinor: nil, proposedCoverageStart: nil, coverageChanges: nil
        )
        let confirmed = await model.confirmAudit(MvpAuditConfirmation(input: input, preview: preview))
        #expect(confirmed == (receiptRevision == "2"))
        if receiptRevision == "2" {
            let receipt = try #require(model.auditReceipt)
            guard case .loaded = model.state else {
                Issue.record("The review lost its loaded context before showing the receipt.")
                return
            }
            #expect(model.auditRefreshID == nil)
            await model.finishAttributionReview(receipt)
            #expect(model.auditRefreshID == receipt.id)
            #expect(model.auditReceipt?.id == receipt.id)
        } else {
            #expect(model.auditReceipt == nil)
            #expect(model.hasPendingAudit)
            await model.consultPendingOutcome()
            #expect(fixture.posts.withLock { $0.count } == 1)
        }
    }

    @Test
    func contextualReauthenticationRejectionPreservesUncertainty() async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install(rejectAuditWithCode: "CONTEXTUAL_REAUTHENTICATION_REQUIRED")
        let model = try await fixture.model(token: "a")
        await model.load()
        let input = MvpAuditInput(accountId: RecoveryFixture.accountID, targetId: RecoveryFixture.accountID,
                                  action: .suspendBase, reason: "Fictitious base review")
        let preview = MvpAuditPreview(
            accountId: input.accountId, targetId: input.targetId, revision: "1",
            balanceMinor: "90000", projectedBalanceMinor: nil, checks: [],
            previewToken: String(repeating: "0", count: 64), previousBaseMinor: "90000",
            previousCoverageStart: MvpTimestamp(date: .now), proposedBaseMinor: "90000",
            proposedCoverageStart: MvpTimestamp(date: .now),
            coverageChanges: []
        )

        #expect(await model.confirmAudit(
            MvpAuditConfirmation(input: input, preview: preview), credential: .password("synthetic password")
        ) == false)
        #expect(model.hasPendingAudit)
        #expect(!model.canWrite)
        #expect(model.auditReceipt == nil)
        #expect(fixture.posts.withLock { $0.count } == 1)

        await model.consultPendingOutcome()
        #expect(model.hasPendingAudit)
        #expect(fixture.posts.withLock { $0.compactMap { $0.url?.path } == [
            "/mvp/audited-changes", "/mvp/audited-changes/receipt"
        ] })
    }

    @Test
    func contextualReceiptLookupKeepsUncertaintyAndNeverResubmitsTheEffect() async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.installContextualRecovery()
        let model = try await fixture.model(token: "a")
        await model.load()
        let input = MvpAuditInput(accountId: RecoveryFixture.accountID, targetId: RecoveryFixture.accountID,
                                  action: .suspendBase, reason: "Fictitious base review")
        let preview = MvpAuditPreview(
            accountId: input.accountId, targetId: input.targetId, revision: "1",
            balanceMinor: "90000", projectedBalanceMinor: nil, checks: [],
            previewToken: String(repeating: "0", count: 64), previousBaseMinor: "90000",
            previousCoverageStart: MvpTimestamp(date: .now), proposedBaseMinor: "90000",
            proposedCoverageStart: MvpTimestamp(date: .now),
            coverageChanges: []
        )
        #expect(await model.confirmAudit(
            MvpAuditConfirmation(input: input, preview: preview), credential: .password("synthetic password")
        ) == false)
        #expect(model.hasPendingContextualAudit)
        await model.consultPendingOutcome()
        #expect(model.hasPendingContextualAudit)
        await model.consultPendingOutcome()
        #expect(!model.hasPendingAudit)
        #expect(model.auditReceipt?.revision == "2")
        let requests = fixture.posts.withLock { $0 }
        #expect(requests.compactMap { $0.url?.path } == [
            "/mvp/audit-authorizations", "/mvp/audited-changes", "/mvp/audited-changes/receipt", "/mvp/audited-changes/receipt"
        ])
        #expect(Set(requests.compactMap { $0.value(forHTTPHeaderField: "Idempotency-Key") }).count == 1)
        try #require(requests.count == 4)
        #expect(requests[1].value(forHTTPHeaderField: "Contextual-Proof") != nil)
        #expect(requests[2...].allSatisfy { $0.value(forHTTPHeaderField: "Contextual-Proof") == nil })
    }

    @Test func auditReceiptsMatchTheFrozenOperationAndRevision() {
        let correction = MvpAuditInput(
            accountId: RecoveryFixture.accountID, targetId: RecoveryFixture.transactionID,
            action: .correct, reason: "Receipt correction"
        )
        let movementReceipt = MvpAuditReceipt(
            id: UUID(), accountId: RecoveryFixture.accountID, authorId: RecoveryFixture.principalA,
            action: .correct, reason: correction.reason, createdAt: MvpTimestamp(date: .now), revision: "8",
            transactionId: RecoveryFixture.transactionID, replacesCheckId: nil, recoveryId: nil
        )
        #expect(movementReceipt.matches(correction, expectedRevision: "7"))
        #expect(!movementReceipt.matches(correction, expectedRevision: "6"))
        let invalidation = MvpAuditInput(
            accountId: RecoveryFixture.accountID, targetId: RecoveryFixture.transactionID,
            action: .invalidate, reason: correction.reason
        )
        #expect(!movementReceipt.matches(invalidation, expectedRevision: "7"))

        let replacement = MvpAuditInput(
            accountId: RecoveryFixture.accountID, targetId: RecoveryFixture.checkID,
            action: .replaceCheck, reason: "Receipt replacement"
        )
        let replacementReceipt = MvpAuditReceipt(
            id: UUID(), accountId: RecoveryFixture.accountID, authorId: RecoveryFixture.principalA,
            action: .replaceCheck, reason: replacement.reason, createdAt: MvpTimestamp(date: .now), revision: "8",
            transactionId: nil, replacesCheckId: RecoveryFixture.checkID, recoveryId: nil
        )
        #expect(replacementReceipt.matches(replacement, expectedRevision: "7"))
        #expect(!replacementReceipt.matches(replacement, expectedRevision: "6"))
    }

    @Test(arguments: [URLError.Code.timedOut, .notConnectedToInternet])
    func relaunchRecoversFrozenTransactionWithoutReplayingAsAnotherUser(failure: URLError.Code) async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        let historicalReceipt = failure == .notConnectedToInternet
        fixture.install(firstFailure: failure, historicalReceipt: historicalReceipt)
        let a = try await fixture.model(token: "a")
        await a.load()
        let form = try #require(openForm(a))
        await form.submit()
        #expect(a.hasPendingTransaction)
        #expect(a.confirmedID == nil)
        #expect(fixture.posts.withLock { $0.count } == 1)

        let b = try await fixture.model(token: "b")
        await b.load(recover: true)
        #expect(!b.hasPendingTransaction)
        #expect(b.confirmedID == nil)
        #expect(fixture.posts.withLock { $0.count } == 1)

        let reopened = try await fixture.model(token: "a")
        await reopened.load(recover: true)
        #expect(!reopened.hasPendingTransaction)
        #expect(reopened.confirmedID == RecoveryFixture.transactionID)
        #expect(reopened.entries.map(\.id) == [RecoveryFixture.transactionID])
        let posts = fixture.posts.withLock { $0 }
        try #require(posts.count == 2)
        #expect(posts.map { $0.url?.path } == ["/mvp/transactions", "/mvp/transactions/receipt"])
        #expect(posts[0].httpBody == posts[1].httpBody)
        #expect(posts[0].value(forHTTPHeaderField: "Idempotency-Key") == posts[1].value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(posts.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer a" })

        let body = try #require(posts[0].httpBody)
        let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(fields["expectedRevision"] as? String == "1")
        #expect(fields["amountMinor"] as? String == "5500")
        #expect((fields["accountId"] as? String).flatMap(UUID.init(uuidString:)) == RecoveryFixture.accountID)

        let beforeAcknowledgement = try await fixture.model(token: "a")
        await beforeAcknowledgement.load(recover: true)
        #expect(beforeAcknowledgement.confirmedID == RecoveryFixture.transactionID)
        #expect(beforeAcknowledgement.hasUnacknowledgedReceipt)
        await beforeAcknowledgement.acknowledgeReceipt()
        let afterAcknowledgement = try await fixture.model(token: "a")
        await afterAcknowledgement.load(recover: true)
        #expect(!afterAcknowledgement.hasUnacknowledgedReceipt)
        let commands = fixture.intentCommands.withLock { $0 }
        if historicalReceipt {
            try #require(commands.count == 4)
            #expect(commands.map { $0.url?.path } == [
                "/mvp/transactions/reserve", "/mvp/intents/acknowledge",
                "/mvp/transactions/reserve", "/mvp/intents/acknowledge"
            ])
            #expect(commands[2].httpBody == posts[0].httpBody)
            #expect(commands[2].value(forHTTPHeaderField: "Idempotency-Key") ==
                    posts[0].value(forHTTPHeaderField: "Idempotency-Key"))
        }
        let acknowledgement = try #require(fixture.intentCommands.withLock { $0.last })
        #expect(acknowledgement.url?.path == "/mvp/intents/acknowledge")
        #expect(acknowledgement.value(forHTTPHeaderField: "Idempotency-Key") ==
                posts[0].value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(fixture.posts.withLock { $0.map { $0.url?.path } } == [
            "/mvp/transactions", "/mvp/transactions/receipt", "/mvp/transactions/receipt"
        ])
    }

    @Test(arguments: [false, true])
    func consultsTheOriginalCheckOnlyForItsPrincipal(expireSession: Bool) async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install(
            firstFailure: expireSession ? nil : .timedOut, expireFirstSession: expireSession, checkingBalance: true
        )
        let a = try await fixture.model(token: "a")
        await a.load()
        await a.reviewCheck(amount: "800,00", reference: Date(timeIntervalSince1970: 1_795_428_000))
        #expect(a.checkPreview?.differenceMinor == "10000")
        await a.confirmCheck()
        #expect(a.hasPendingCheck)
        #expect(a.checkReceipt == nil)
        #expect(!a.canWrite)

        let b = try await fixture.model(token: "b")
        await b.load(recover: true)
        #expect(!b.hasPendingCheck)
        #expect(b.checkReceipt == nil)
        #expect(fixture.posts.withLock { $0.count } == 1)

        let reopened = try await fixture.model(token: "a")
        await reopened.load(recover: true)
        #expect(!reopened.hasPendingCheck)
        #expect(reopened.checkReceipt?.originalDifferenceMinor == "10000")
        #expect(reopened.entries.isEmpty)
        let posts = fixture.posts.withLock { $0 }
        try #require(posts.count == 2)
        #expect(posts.map { $0.url?.path } == ["/mvp/checks", "/mvp/checks/receipt"])
        #expect(posts[0].httpBody == posts[1].httpBody)
        #expect(posts[0].value(forHTTPHeaderField: "Idempotency-Key") == posts[1].value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(posts.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer a" })
        let body = try #require(posts[0].httpBody)
        let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(fields["expectedRevision"] as? String == "1")
        #expect(fields["observedMinor"] as? String == "80000")
        #expect(fields["referenceAt"] as? String == "2026-11-22T12:00:00.123456Z")
    }

    @Test
    func checkPreviewIsReplacedAfterStaleConfirmation() async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install(checkingBalance: true, rejectFirstCheck: true)

        let model = try await fixture.model(token: "a")
        await model.load()

        let reference = Date(timeIntervalSince1970: 1_795_428_000)

        await model.reviewCheck(amount: "800,00", reference: reference)
        #expect(model.checkPreview?.revision == "1")
        await model.confirmCheck()

        #expect(model.checkReceipt == nil)
        #expect(model.hasPendingCheck)
        #expect(!model.canWrite)
        #expect(fixture.posts.withLock { $0.count } == 1)

        await model.closePendingIntentWithoutEffect()

        #expect(model.checkPreview == nil)
        #expect(model.checkReceipt == nil)
        #expect(!model.hasPendingCheck)
        #expect(model.canWrite)
        #expect(fixture.posts.withLock { $0.count } == 1)

        await model.reviewCheck(amount: "800,00", reference: reference)
        #expect(model.checkPreview?.revision == "2")
        await model.confirmCheck()

        let posts = fixture.posts.withLock { $0 }
        try #require(posts.count == 2)

        let originalKey = try #require(posts[0].value(forHTTPHeaderField: "Idempotency-Key"))
        let replacementKey = try #require(posts[1].value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(originalKey != replacementKey)
        let commands = fixture.intentCommands.withLock { $0 }
        try #require(commands.count == 5)
        #expect(commands.map { $0.url?.path } == [
            "/mvp/checks/reserve", "/mvp/checks/reserve", "/mvp/intents/close",
            "/mvp/intents/acknowledge", "/mvp/checks/reserve"
        ])
        #expect(commands.map { $0.value(forHTTPHeaderField: "Idempotency-Key") } ==
                [originalKey, originalKey, originalKey, originalKey, replacementKey])
        #expect(commands[0].httpBody == posts[0].httpBody)
        #expect(commands[1].httpBody == posts[0].httpBody)
        #expect(commands[4].httpBody == posts[1].httpBody)
        let replacementBody = try #require(posts[1].httpBody)
        let replacementTerms = try #require(JSONSerialization.jsonObject(with: replacementBody) as? [String: Any])
        #expect(replacementTerms["expectedRevision"] as? String == "2")
        #expect(model.checkReceipt?.originalDifferenceMinor == "10000")
        guard case let .loaded(summary) = model.state else {
            Issue.record("Expected the account after the replacement check.")
            return
        }
        #expect(summary.revision == "3")
    }

    @Test
    func protectedWriteFailureDoesNotStartNetwork() async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install()
        let model = try await fixture.model(token: "a")
        await model.load()
        let form = try #require(openForm(model))
        try Data([1]).write(to: fixture.root)
        await form.submit()
        #expect(fixture.posts.withLock { $0.isEmpty })
        #expect(fixture.intentCommands.withLock { $0.isEmpty })
        #expect(model.confirmedID == nil)
        #expect(!model.hasPendingTransaction)
        guard case .failure(.requestRejected) = form.state else {
            Issue.record("Expected an explicit local storage failure")
            return
        }
    }

    @Test
    func expiredSessionKeepsIntentUntilSamePrincipalSignsInAgain() async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install(expireFirstSession: true)
        let session = fixture.session(token: "a")
        let original = try await fixture.model(token: "a", session: session)
        await original.load()
        let form = try #require(openForm(original))
        await form.submit()
        let generation = await session.currentGeneration()
        #expect(!(await session.hasActiveSession(generation: generation)))
        #expect(original.hasPendingTransaction)
        #expect(original.confirmedID == nil)
        await original.consultPendingOutcome()
        #expect(fixture.posts.withLock { $0.count } == 1)

        let reopened = try await fixture.model(token: "a")
        await reopened.load(recover: true)
        #expect(reopened.confirmedID == RecoveryFixture.transactionID)
        #expect(fixture.posts.withLock { $0.count } == 2)
    }

    @Test
    func storeReopensWithProtectionAndSeparatesEnvironmentAndPrincipal() async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        let a = RecoveryFixture.accountID
        let b = UUID()
        let intent = MvpIntent(
            environment: fixture.baseURL.absoluteString, principalID: a, accountID: a,
            operation: .transaction, key: UUID(), body: Data("fictitious".utf8)
        )
        try await MvpIntentStore(root: fixture.root).save(intent)
        let reopened = MvpIntentStore(root: fixture.root)
        #expect(try await reopened.load(environment: intent.environment, principalID: a) == intent)
        #expect(try await reopened.load(environment: intent.environment, principalID: b) == nil)
        #expect(try await reopened.load(environment: "https://other.unit.test", principalID: a) == nil)

        let file = try #require(FileManager.default.contentsOfDirectory(
            at: fixture.root, includingPropertiesForKeys: nil
        ).first)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
#if !targetEnvironment(simulator)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let protection = attributes[.protectionKey]
        #expect((protection as? FileProtectionType)?.rawValue == FileProtectionType.complete.rawValue ||
                (protection as? String) == FileProtectionType.complete.rawValue)
#endif

        let originalBytes = try Data(contentsOf: file)
        try JSONEncoder().encode(MvpIntent(
            environment: intent.environment, principalID: a, accountID: a,
            operation: .transaction, key: UUID(), body: intent.body
        )).write(to: file, options: [.atomic, .completeFileProtection])
        do {
            _ = try await reopened.load(environment: intent.environment, principalID: a)
            Issue.record("A mismatched intent file was accepted.")
        } catch MvpIntentStore.StorageError.differentIntent {
        }
        try originalBytes.write(to: file, options: [.atomic, .completeFileProtection])

        try await reopened.remove(intent)
        #expect(try await reopened.load(environment: intent.environment, principalID: a) == nil)
    }

    @Test
    func coordinatedDeletionClearsLocalFinancialAndIdentityIntents() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let environment = "https://deletion-local-store.unit.test"
        let principalID = UUID()
        let family = UUID()
        let financialStore = MvpIntentStore(root: root.appending(path: "mvp", directoryHint: .isDirectory))
        let identityStore = IdentityMethodIntentStore(environment: environment, root: root.appending(path: "identity", directoryHint: .isDirectory))
        let financialIntent = MvpIntent(
            environment: environment,
            principalID: principalID,
            accountID: UUID(),
            operation: .transaction,
            key: UUID(),
            body: Data("synthetic deletion intent".utf8)
        )
        let identityIntent = IdentityMethodIntent(id: UUID(), action: .unlinkApple)

        try await financialStore.save(financialIntent)
        try await identityStore.save(identityIntent, family: family)
        #expect(try await financialStore.load(environment: environment, principalID: principalID) == financialIntent)
        #expect(try await identityStore.load(family: family) == identityIntent)

        try await financialStore.clear(environment: environment, principalID: principalID)
        try await identityStore.clear(family: family)
        #expect(try await financialStore.load(environment: environment, principalID: principalID) == nil)
        #expect(try await identityStore.load(family: family) == nil)
    }

    @Test(arguments: [false, true])
    func unknownExpenseRecoveryIsPreservedForTheSamePrincipal(expireSession: Bool) async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install(firstFailure: expireSession ? nil : .timedOut, expireFirstSession: expireSession, recoveringExpense: true)
        let a = try await fixture.model(token: "a")
        await a.load()
        let confirmation = expenseConfirmation()
        await a.confirmRecovery(confirmation)
        #expect(a.hasPendingRecovery)
        #expect(a.recoveryReceipt == nil)
        #expect(!a.canWrite)

        let b = try await fixture.model(token: "b")
        await b.load(recover: true)
        #expect(!b.hasPendingRecovery)
        #expect(b.recoveryReceipt == nil)
        #expect(fixture.posts.withLock { $0.count } == 1)

        let restarted = try await fixture.model(token: "a")
        await restarted.load(recover: true)
        #expect(restarted.hasPendingRecovery)
        #expect(restarted.recoveryReceipt == nil)
        #expect(restarted.message == String(localized: "A confirmação está pendente. O envio original continua protegido no dispositivo."))
        let posts = fixture.posts.withLock { $0 }
        try #require(posts.count == 2)
        #expect(posts.map { $0.url?.path } == ["/mvp/recoveries", "/mvp/recoveries/receipt"])
        #expect(posts.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer a" })
        let bytes = try #require(posts[0].httpBody)
        let fields = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(fields["occurredAt"] == nil)
        #expect(fields["day"] as? String == "2026-11-15")
        #expect(fields["action"] as? String == "create")
        #expect(fields["expectedRevision"] as? String == "1")
    }

    @Test
    func storageFailurePreventsTransmissionAndRestartConsultsIntent() async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install(recoveringExpense: true)
        let a = try await fixture.model(token: "a")
        await a.load()
        let confirmation = expenseConfirmation()
        try Data("fictitious blocked directory".utf8).write(to: fixture.root)
        await a.confirmRecovery(confirmation)
        #expect(fixture.posts.withLock { $0.isEmpty })
        #expect(a.message == String(localized: "Não foi possível proteger a recuperação no dispositivo. Nenhum envio foi iniciado."))
        try FileManager.default.removeItem(at: fixture.root)

        let intent = MvpIntent(
            environment: fixture.baseURL.absoluteString, principalID: RecoveryFixture.principalA,
            accountID: RecoveryFixture.accountID, operation: .recovery, key: UUID(),
            body: try APIClient.freeze(confirmation)
        )
        try await MvpIntentStore(root: fixture.root).save(intent)
        #expect(fixture.posts.withLock { $0.isEmpty })
        let b = try await fixture.model(token: "b")
        await b.load(recover: true)
        #expect(!b.hasPendingRecovery)
        #expect(fixture.posts.withLock { $0.isEmpty })

        let restarted = try await fixture.model(token: "a")
        await restarted.load(recover: true)
        #expect(restarted.hasPendingRecovery)
        #expect(restarted.recoveryReceipt == nil)
        #expect(restarted.message == String(localized: "A confirmação está pendente. O envio original continua protegido no dispositivo."))
        #expect(fixture.posts.withLock { $0.map { $0.url?.path } == ["/mvp/recoveries/receipt"] })
    }

    @Test(arguments: [false, true])
    func missingFileUsesOnlyItsOwnCompleteAnchor(legacyDigestOnly: Bool) async throws {
        let fixture = RecoveryFixture()
        defer { fixture.cleanUp() }
        fixture.install(firstFailure: .timedOut)
        let original = try await fixture.model(token: "a")
        await original.load()
        let form = try #require(openForm(original))
        await form.submit()

        let file = try #require(FileManager.default.contentsOfDirectory(
            at: fixture.root, includingPropertiesForKeys: nil
        ).first)
        let savedBytes = try Data(contentsOf: file)
        if legacyDigestOnly {
            let anchor: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.ferrari.lenver.mvp-intents",
                kSecAttrAccount as String: file.lastPathComponent
            ]
            let digest = Data(SHA256.hash(data: savedBytes))
            let status = SecItemUpdate(anchor as CFDictionary, [kSecValueData as String: digest] as CFDictionary)
            try #require(status == errSecSuccess)
        }
        try FileManager.default.removeItem(at: file)

        let reopened = try await fixture.model(token: "a")
        await reopened.load(recover: true)
        if legacyDigestOnly {
            #expect(!reopened.canWrite)
            #expect(reopened.message == String(localized: "O envio protegido está indisponível. Novos envios estão bloqueados."))
            #expect(fixture.posts.withLock { $0.map { $0.url?.path } == ["/mvp/transactions"] })
            try savedBytes.write(to: file, options: [.atomic, .completeFileProtection])
            await reopened.load(recover: true)
        }
        #expect(reopened.confirmedID == RecoveryFixture.transactionID)
        #expect(try Data(contentsOf: file) == savedBytes)
        let otherHolder = try await fixture.model(token: "b")
        await otherHolder.load(recover: true)
        #expect(otherHolder.canWrite)
        let requests = fixture.posts.withLock { $0 }
        #expect(requests.map { $0.url?.path } == ["/mvp/transactions", "/mvp/transactions/receipt"])
        #expect(requests.first?.value(forHTTPHeaderField: "Idempotency-Key") ==
                requests.last?.value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(requests.first?.httpBody == requests.last?.httpBody)
        await reopened.acknowledgeReceipt()
    }

    @Test
    func civilDayAndRepeatedClockUseAccountZone() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let formatter = ISO8601DateFormatter()
        let spring = try #require(formatter.date(from: "2026-03-08T12:00:00Z"))
        let fall = try #require(formatter.date(from: "2026-11-01T12:00:00Z"))
        #expect(MvpRecoveryTime.day(spring, in: zone) == "2026-03-08")
        #expect(MvpRecoveryTime.instants(for: "02:30", on: spring, in: zone).isEmpty)
        let repeated = MvpRecoveryTime.instants(for: "01:30:00", on: fall, in: zone)
        #expect(repeated.map { formatter.string(from: $0) } == ["2026-11-01T05:30:00Z", "2026-11-01T06:30:00Z"])
        #expect(repeated.map { MvpRecoveryTime.offset($0, in: zone) } == ["UTC−04:00", "UTC−05:00"])
        #expect(MvpRecoveryTime.instants(for: "01:60", on: fall, in: zone).isEmpty)
    }

    private func expenseConfirmation() -> MvpRecoveryConfirmation {
        MvpRecoveryConfirmation(
            input: MvpRecoveryInput(accountId: RecoveryFixture.accountID, checkId: RecoveryFixture.checkID,
                                    amountMinor: "2500", day: "2026-11-15", occurredAt: nil,
                                    description: "Padaria", externalSource: nil, externalReference: nil),
            expectedRevision: "1", action: .create, transactionId: nil, evidence: "Comprovante",
            previewToken: String(repeating: "0", count: 64)
        )
    }

    private func openForm(_ model: MvpAccountViewModel) -> CreateTransactionViewModel? {
        model.startTransaction()
        model.transactionForm?.updateAmountDigits("5500")
        return model.transactionForm
    }
}

private nonisolated final class RecoveryFixture: Sendable {
    static let accountID = UUID(uuidString: "f10f00d2-1f56-4df2-9954-a265950ee2c2")!
    static let checkID = UUID(uuidString: "8b5e65d2-2c95-45fb-81f0-3f63dd778a10")!
    static let transactionID = UUID(uuidString: "d1b67397-a4f5-4338-b733-93f8f214e6a6")!
    static let principalA = UUID(uuidString: "00c7b06c-a57b-491d-8f50-3b6574dfbe76")!
    static let principalB = UUID(uuidString: "46c46c22-e57c-45de-9d86-64ca17c5fdad")!

    let baseURL = URL(string: "https://\(UUID().uuidString.lowercased()).unit.test")!
    let root = URL.temporaryDirectory.appending(path: "mvp-\(UUID().uuidString)")
    let posts = Mutex<[URLRequest]>([])
    let intentCommands = Mutex<[URLRequest]>([])
    let completed = Mutex(false)

    func installAttribution(receiptRevision: String) {
        URLProtocolStub.install(for: baseURL) { request in
            let url = try #require(request.url)
            if url.path == "/mvp/intents/pending" {
                return try self.response(url, status: 200, json: #"{"intents":[]}"#)
            }
            if url.path == "/mvp/intents/acknowledge" {
                return try self.response(url, status: 200, json: #"{"acknowledged":true}"#)
            }
            if url.path == "/mvp/audited-changes/reserve" {
                return try self.response(url, status: 200, json: #"{"intent":{"status":"reserved"}}"#)
            }
            if url.path == "/mvp/audited-changes" {
                self.posts.withLock { $0.append(request) }
                self.completed.withLock { $0 = true }
                return try self.response(url, status: 201, json: """
                    {"id":"\(Self.transactionID)","accountId":"\(Self.accountID)","authorId":"\(Self.principalA)",
                    "recoveryId":"\(Self.checkID)","action":"withdraw_attribution","reason":"Fictitious review",
                    "createdAt":"2026-11-23T12:00:00.000000Z","revision":"\(receiptRevision)"}
                    """)
            }
            if url.path == "/mvp/audited-changes/receipt" {
                return try self.response(url, status: 200, json: #"{"receipt":null}"#)
            }
            if self.completed.withLock({ $0 }) {
                return try self.response(url, status: 503, json: "{}")
            }
            let summary = Self.summary(isA: true, confirmed: false, checkingBalance: false)
            return try self.response(url, status: 200, json: url.path.hasSuffix("/history")
                ? "{\"summary\":\(summary),\"entries\":[],\"nextCursor\":null}" : summary)
        }
    }

    func installContextualRecovery() {
        URLProtocolStub.install(for: baseURL) { request in
            let url = try #require(request.url)
            switch url.path {
            case "/mvp/intents/pending":
                return try self.response(url, status: 200, json: #"{"intents":[]}"#)
            case "/mvp/intents/acknowledge":
                return try self.response(url, status: 200, json: #"{"acknowledged":true}"#)
            case let path where path.hasSuffix("/reserve"):
                return try self.response(url, status: 200, json: #"{"intent":{"status":"reserved"}}"#)
            case "/mvp/audit-authorizations":
                self.posts.withLock { $0.append(request) }
                return try self.response(url, status: 200, json: "{\"proofId\":\"\(Self.checkID)\"}")
            case "/mvp/audited-changes":
                self.posts.withLock { $0.append(request) }
                return .failure(URLError(.networkConnectionLost))
            case "/mvp/audited-changes/receipt":
                let count = self.posts.withLock { $0.append(request); return $0.count }
                if count == 3 { return try self.response(url, status: 200, json: #"{"receipt":null}"#) }
                return try self.response(url, status: 200, json: """
                    {"receipt":{"id":"\(Self.transactionID)","accountId":"\(Self.accountID)","authorId":"\(Self.principalA)",
                    "action":"suspend_base","reason":"Fictitious base review","createdAt":"2026-11-23T12:00:00.000000Z","revision":"2"}}
                    """)
            default:
                let summary = Self.summary(isA: true, confirmed: false, checkingBalance: false)
                return try self.response(url, status: 200, json: url.path.hasSuffix("/history")
                    ? "{\"summary\":\(summary),\"entries\":[],\"nextCursor\":null}" : summary)
            }
        }
    }

    func install(
        firstFailure: URLError.Code? = nil, expireFirstSession: Bool = false,
        checkingBalance: Bool = false, rejectFirstCheck: Bool = false, recoveringExpense: Bool = false,
        rejectAuditWithCode: String? = nil, historicalReceipt: Bool = false
    ) {
        let writePath = rejectAuditWithCode != nil ? "/mvp/audited-changes"
            : (recoveringExpense ? "/mvp/recoveries" : (checkingBalance ? "/mvp/checks" : "/mvp/transactions"))
        URLProtocolStub.install(for: baseURL) { request in
            let url = try #require(request.url)
            if url.path == "/mvp/intents/pending" {
                return try self.response(url, status: 200, json: #"{"intents":[]}"#)
            }
            if url.path == "/mvp/intents/close" {
                self.intentCommands.withLock { $0.append(request) }
                return try self.response(
                    url,
                    status: 200,
                    json: #"{"status":"closed_no_effect"}"#
                )
            }
            if url.path == "/mvp/intents/acknowledge" {
                let attempts = self.intentCommands.withLock { commands in
                    commands.append(request)
                    return commands.filter { $0.url?.path == "/mvp/intents/acknowledge" }.count
                }
                if historicalReceipt && attempts == 1 {
                    return try self.response(url, status: 404, json: #"{"message":"Intent not found"}"#)
                }
                return try self.response(url, status: 200, json: #"{"acknowledged":true}"#)
            }
            if url.path == writePath + "/reserve" {
                self.intentCommands.withLock { $0.append(request) }
                let status = historicalReceipt && self.completed.withLock { $0 } ? "committed" : "reserved"
                return try self.response(url, status: 200, json: "{\"intent\":{\"status\":\"\(status)\"}}")
            }
            if rejectAuditWithCode != nil && url.path == "/mvp/audit-authorizations" {
                return try self.response(url, status: 200, json: "{\"proofId\":\"\(Self.checkID)\"}")
            }
            if url.path == writePath + "/receipt" {
                self.posts.withLock { $0.append(request) }
                if recoveringExpense || rejectAuditWithCode != nil {
                    return try self.response(url, status: 200, json: #"{"receipt":null}"#)
                }
                self.completed.withLock { $0 = true }
                let receipt = checkingBalance ? Self.checkReceipt : Self.receipt
                return try self.response(url, status: 200, json: "{\"receipt\":\(receipt)}")
            }
            if url.path == writePath {
                let count = self.posts.withLock { $0.append(request); return $0.count }
                if count == 1 {
                    if let firstFailure { return .failure(URLError(firstFailure)) }
                    if expireFirstSession { return try self.response(url, status: 401, json: "{}") }
                    if let rejectAuditWithCode {
                        return try self.response(url, status: 409, json: "{\"code\":\"\(rejectAuditWithCode)\"}")
                    }
                    if rejectFirstCheck {
                        return try self.response(url, status: 409, json: #"{"code":"STALE_REVISION"}"#)
                    }
                }
                self.completed.withLock { $0 = true }
                let receipt = recoveringExpense ? """
                    {"id":"\(Self.transactionID)","accountId":"\(Self.accountID)","checkId":"\(Self.checkID)",
                    "authorId":"\(Self.principalA)","action":"create","revision":"2","transactionId":"\(Self.transactionID)"}
                    """ : (checkingBalance ? Self.checkReceipt : Self.receipt)
                return try self.response(url, status: 201, json: receipt)
            }
            if url.path == "/mvp/check-previews" {
                let revision = rejectFirstCheck && self.posts.withLock({ !$0.isEmpty }) ? "2" : "1"
                return try self.response(url, status: 200, json: """
                    {"accountId":"\(Self.accountID)","observedMinor":"80000","revision":"\(revision)",
                    "referenceAt":"2026-11-22T12:00:00.123456Z","calculatedMinor":"90000","differenceMinor":"10000"}
                    """)
            }
            if url.path == "/auth/refresh" { return try self.response(url, status: 401, json: "{}") }

            let isA = request.value(forHTTPHeaderField: "Authorization") == "Bearer a"
            let confirmed = self.completed.withLock { $0 }
            let hasNewerRevision = rejectFirstCheck && self.posts.withLock { !$0.isEmpty }
            let summary = Self.summary(isA: isA, confirmed: confirmed || hasNewerRevision,
                                       checkingBalance: checkingBalance, revision: hasNewerRevision && confirmed ? "3" : nil)
            if url.path.hasSuffix("/history") {
                let entries = confirmed && !checkingBalance ? "[\(Self.historyEntry)]" : "[]"
                return try self.response(url, status: 200, json: """
                    {"summary":\(summary),"entries":\(entries),"nextCursor":null}
                    """)
            }
            return try self.response(url, status: 200, json: summary)
        }
    }

    func cleanUp() {
        URLProtocolStub.reset(for: baseURL)
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor
    func model(token: String, session: AuthenticationSession? = nil) async throws -> MvpAccountViewModel {
        let session = session ?? self.session(token: token)
        _ = try await session.restore()
        let apiClient = APIClient(baseURL: baseURL, session: transport(), authenticationSession: session)
        return MvpAccountViewModel(service: MvpAccountService(apiClient: apiClient), session: session,
                                   store: MvpIntentStore(root: root))
    }

    func session(token: String) -> AuthenticationSession {
        AuthenticationSession(
            service: AuthenticationService(apiClient: APIClient(baseURL: baseURL, session: transport())),
            credentialStore: RecoveryCredentials(token: token)
        )
    }

    private func transport() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        return URLSession(configuration: configuration)
    }

    private func response(_ url: URL, status: Int, json: String) throws -> URLProtocolStub.Behavior {
        .response(try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)),
                  Data(json.utf8))
    }

    private static func summary(isA: Bool, confirmed: Bool, checkingBalance: Bool, revision: String? = nil) -> String {
        let asOf = "2026-11-23T12:00:00.000000Z"
        if isA {
            return """
            {"principalId":"\(principalA)","account":{"id":"\(accountID)","name":"Fictícia"},
            "legacyAccounts":[],"status":"available","base":{"baseMinor":"90000",
            "coverageStart":"2026-11-01T12:00:00.000000Z","referenceZone":"UTC"},
            "balanceMinor":"\(confirmed && !checkingBalance ? "84500" : "90000")","revision":"\(revision ?? (confirmed ? "2" : "1"))","asOf":"\(asOf)"}
            """
        }
        return """
        {"principalId":"\(principalB)","account":null,"legacyAccounts":[],"status":"no_account",
        "base":null,"balanceMinor":null,"revision":null,"asOf":"\(asOf)"}
        """
    }

    private static let checkReceipt = """
        {"id":"\(transactionID)","accountId":"\(accountID)","observedMinor":"80000",
        "referenceAt":"2026-11-22T12:00:00.123456Z","originalCalculatedMinor":"90000","originalDifferenceMinor":"10000"}
        """
    private static let receipt = """
        {"id":"\(transactionID)","accountId":"\(accountID)","type":"expense","amountMinor":"5500","currency":"BRL",
        "occurredAt":"2026-11-22T12:00:00.000000Z","createdAt":"2026-11-23T12:00:00.000000Z"}
        """
    private static let historyEntry = """
        {"id":"\(transactionID)","type":"expense","amountMinor":"5500","coverage":"covered",
        "occurredAt":"2026-11-22T12:00:00.000000Z","occurrenceDay":null,"occurrenceZone":null,
        "createdAt":"2026-11-23T12:00:00.000000Z"}
        """
}

private actor RecoveryCredentials: CredentialStoring {
    let token: String

    init(token: String) { self.token = token }

    func load() async throws -> AuthTokens? {
        AuthTokens(accessToken: token, refreshToken: "fake-refresh", tokenType: "Bearer", expiresIn: 900)
    }
    func save(_ tokens: AuthTokens) async throws {}
    func delete() async throws {}
}
