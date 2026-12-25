import Foundation
import Synchronization
import Testing
@testable import Lenver

struct OfxImportServiceTests {
    @Test @MainActor
    func receivedDocumentCannotPreviewAfterLogoutOrInAnotherEnvironment() async throws {
        let baseURL = Self.makeBaseURL()
        let accountID = UUID()
        let requests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: #"{"intents":[]}"#)
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountID, movementId: UUID()))
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }
        let tokens = AuthTokens(accessToken: "synthetic", refreshToken: "synthetic", tokenType: "Bearer", expiresIn: 900)
        let session = AuthenticationSession(
            service: ControlledAuthenticationService(), credentialStore: ControlledCredentialStore(tokens: tokens)
        )
        #expect(try await session.restore())
        let service = OfxImportService(apiClient: APIClient(
            baseURL: baseURL, session: Self.makeURLSession(), authenticationSession: session
        ))
        let model = OfxImportViewModel(service: service)
        #expect(!(await model.recoverPending()))
        let document = OfxDocument(id: UUID(), name: "synthetic.ofx", source: "<OFX/>", receivedAt: .now)
        let oldScope = OfxDocumentSession(generation: 0, environmentID: service.environmentID)
        let signOut = await session.signOutLocally()
        #expect(signOut.confirmed)
        try await session.login(AuthenticationCredentials(email: "synthetic@example.test", password: "synthetic-password"))
        await #expect(throws: OfxImportServiceError.sessionChanged) {
            try await service.preview(accountId: UUID(), ofx: document.source, expectedGeneration: oldScope.generation)
        }
        await model.importDocument(.init(document: document, session: oldScope), accountID: accountID)
        #expect(model.errorMessage != nil)
        let generation = await session.currentGeneration()
        let otherEnvironment = OfxDocumentSession(generation: generation, environmentID: "synthetic-other")
        await model.importDocument(.init(document: document, session: otherEnvironment), accountID: accountID)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".ofx")
        try Data(document.source.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await model.importFile(at: file, accountID: accountID, expectedGeneration: oldScope.generation)
        #expect(model.preview == nil)
        #expect(requests.withLock { $0.map { $0.url?.path } } == ["/mvp/ofx-imports/intents"])
        let current = OfxDocumentSession(generation: generation, environmentID: service.environmentID)
        await model.importDocument(.init(document: document, session: current), accountID: accountID)
        #expect(model.preview != nil)
        #expect(requests.withLock { $0.map { $0.url?.path } } == [
            "/mvp/ofx-imports/intents", "/mvp/ofx-imports/preview"
        ])
    }

    @Test
    func previewReserveAndConfirmUseTheSameFrozenKeyAndExplicitDecisions() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        let importedMovementId = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!
        let linkedMovementId = UUID(uuidString: "00000000-0000-4000-8000-000000000004")!
        let ofx = "SYNTHETIC OFX TEST DOCUMENT"
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])

        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            switch request.url?.path {
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: movementId))
            case "/mvp/ofx-imports/reserve":
                let key = request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""
                return Self.response(request, body: Self.reservationJSON(key: key, accountId: accountId))
            case "/mvp/ofx-imports/confirm":
                let receiptId = try #require(UUID(uuidString: request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""))
                return Self.response(request, body: Self.receiptJSON(
                    receiptId: receiptId,
                    accountId: accountId,
                    importedMovementId: importedMovementId,
                    linkedMovementId: linkedMovementId
                ))
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let review = try await service.preview(accountId: accountId, ofx: ofx, expectedGeneration: nil)
        let decisions = [
            try OfxImportDecision(row: 1, action: .import),
            try OfxImportDecision(row: 2, action: .link, movementId: movementId),
            try OfxImportDecision(row: 3, action: .ignore)
        ]
        let operation = try await service.prepareImport(review: review, decisions: decisions)
        let reservation = try await service.reserve(operation)
        #expect(OfxImportState.afterReservation(reservation) == .reserved(idempotencyKey: operation.idempotencyKey))
        let receipt = try await service.confirm(operation)

        let captured = requests.withLock { $0 }
        #expect(captured.map { $0.url?.path } == [
            "/mvp/ofx-imports/preview", "/mvp/ofx-imports/reserve", "/mvp/ofx-imports/confirm"
        ])
        #expect(captured[1].value(forHTTPHeaderField: "Idempotency-Key") == operation.idempotencyKey.uuidString)
        #expect(captured[2].value(forHTTPHeaderField: "Idempotency-Key") == operation.idempotencyKey.uuidString)
        #expect(captured[1].httpBody == captured[2].httpBody)

        let previewBody = try #require(captured[0].httpBody)
        let previewJSON = try #require(JSONSerialization.jsonObject(with: previewBody) as? [String: Any])
        #expect(previewJSON["accountId"] as? String == accountId.uuidString)
        #expect(previewJSON["ofx"] as? String == ofx)

        let confirmationBody = try #require(captured[1].httpBody)
        let confirmationJSON = try #require(JSONSerialization.jsonObject(with: confirmationBody) as? [String: Any])
        #expect(confirmationJSON["accountId"] as? String == accountId.uuidString)
        #expect(confirmationJSON["ofx"] as? String == ofx)
        #expect(confirmationJSON["previewToken"] as? String == "ofx.preview:\(String(repeating: "a", count: 64))")
        let encodedDecisions = try #require(confirmationJSON["decisions"] as? [[String: Any]])
        #expect(encodedDecisions.count == 3)
        #expect(encodedDecisions[0]["action"] as? String == "import")
        #expect(encodedDecisions[1]["action"] as? String == "link")
        #expect(encodedDecisions[1]["movementId"] as? String == movementId.uuidString)
        #expect(encodedDecisions[2]["action"] as? String == "ignore")

        #expect(receipt.summary.imported == 1)
        #expect(receipt.summary.linked == 1)
        #expect(receipt.summary.ignored == 1)
        #expect(receipt.summary.ineligible == 1)
        #expect(receipt.summary.total == 4)
        #expect(receipt.items.map(\.status) == [.imported, .linked, .ignored, .ineligible])
        #expect(receipt.id == operation.idempotencyKey)
        #expect(OfxImportState.afterReceiptLookup(receipt, idempotencyKey: operation.idempotencyKey) == .committed(receipt))
    }

    @Test
    func reviewMustHaveOneValidDecisionForEveryReviewableRow() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000011")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000012")!
        let baseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: baseURL) { request in
            Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: movementId))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let review = try await service.preview(accountId: accountId, ofx: "SYNTHETIC REVIEW", expectedGeneration: nil)
        let incomplete = [
            try OfxImportDecision(row: 1, action: .import),
            try OfxImportDecision(row: 2, action: .link, movementId: movementId)
        ]
        await #expect(throws: OfxImportDecisionError.missingDecision) {
            try await service.prepareImport(review: review, decisions: incomplete)
        }

        #expect(throws: OfxImportDecisionError.movementIDRequiredForLink) {
            try OfxImportDecision(row: 2, action: .link)
        }
    }

    @Test
    func previewAndReviewCannotCrossAccountOrEnvironment() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000015")!
        let otherAccountId = UUID(uuidString: "00000000-0000-4000-8000-000000000016")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000017")!
        let previewBaseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: previewBaseURL) { request in
            Self.response(request, body: Self.previewJSON(accountId: otherAccountId, movementId: movementId))
        }
        defer { URLProtocolStub.reset(for: previewBaseURL) }

        let service = Self.makeService(baseURL: previewBaseURL)
        await #expect(throws: OfxImportServiceError.accountMismatch) {
            try await service.preview(accountId: accountId, ofx: "SYNTHETIC ACCOUNT ISOLATION", expectedGeneration: nil)
        }
    }

    @Test
    func reviewCannotBePreparedUnderAnotherEnvironment() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000018")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000019")!
        let firstBaseURL = Self.makeBaseURL()
        let secondBaseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: firstBaseURL) { request in
            Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: movementId))
        }
        defer {
            URLProtocolStub.reset(for: firstBaseURL)
            URLProtocolStub.reset(for: secondBaseURL)
        }

        let firstService = Self.makeService(baseURL: firstBaseURL)
        let secondService = Self.makeService(baseURL: secondBaseURL)
        let review = try await firstService.preview(accountId: accountId, ofx: "SYNTHETIC ENVIRONMENT ISOLATION", expectedGeneration: nil)
        let operation = try await firstService.prepareImport(
            review: review,
            decisions: Self.decisions(movementId: movementId)
        )
        await #expect(throws: OfxImportServiceError.environmentMismatch) {
            try await secondService.prepareImport(
                review: review,
                decisions: Self.decisions(movementId: movementId)
            )
        }
        await #expect(throws: OfxImportServiceError.environmentMismatch) {
            try await secondService.lookupReceipt(for: operation)
        }
    }

    @Test
    func preparedOperationCannotCrossAuthenticationSessionGeneration() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-00000000001a")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-00000000001b")!
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            guard request.url?.path == "/mvp/ofx-imports/preview" else {
                throw URLError(.unsupportedURL)
            }
            return Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: movementId))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let credentials = AuthTokens(
            accessToken: "synthetic-session-access",
            refreshToken: "synthetic-session-refresh",
            tokenType: "Bearer",
            expiresIn: 900
        )
        let authenticationSession = AuthenticationSession(
            service: ControlledAuthenticationService(),
            credentialStore: ControlledCredentialStore(tokens: credentials)
        )
        #expect(try await authenticationSession.restore())

        let apiClient = APIClient(
            baseURL: baseURL,
            session: Self.makeURLSession(),
            authenticationSession: authenticationSession
        )
        let service = OfxImportService(apiClient: apiClient)
        let review = try await service.preview(accountId: accountId, ofx: "SYNTHETIC SESSION SCOPE", expectedGeneration: 0)
        let operation = try await service.prepareImport(
            review: review,
            decisions: Self.decisions(movementId: movementId)
        )

        let signOut = await authenticationSession.signOutLocally()
        #expect(signOut.confirmed)
        await #expect(throws: OfxImportServiceError.sessionChanged) {
            try await service.preview(accountId: accountId, ofx: "SYNTHETIC OLD DOCUMENT", expectedGeneration: 0)
        }
        await #expect(throws: OfxImportServiceError.sessionChanged) {
            try await service.reserve(operation)
        }
        try await authenticationSession.login(
            AuthenticationCredentials(email: "synthetic@example.test", password: "synthetic-password")
        )
        await #expect(throws: OfxImportServiceError.sessionChanged) {
            try await service.preview(accountId: accountId, ofx: "SYNTHETIC OLD DOCUMENT", expectedGeneration: 0)
        }
        await #expect(throws: OfxImportServiceError.sessionChanged) {
            try await service.lookupReceipt(for: operation)
        }

        let captured = requests.withLock { $0 }
        #expect(captured.map { $0.url?.path } == ["/mvp/ofx-imports/preview"])
        #expect(captured[0].value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-session-access")
    }

    @Test
    func staleRevisionConflictRemainsRecoverableAndIsNotClassifiedAsNoEffect() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000021")!
        let baseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: baseURL) { request in
            switch request.url?.path {
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: UUID()))
            case "/mvp/ofx-imports/reserve":
                return Self.response(
                    request,
                    statusCode: 409,
                    body: #"{"statusCode":409,"code":"OFX_PREVIEW_STALE","message":"Synthetic conflict."}"#
                )
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let review = try await service.preview(accountId: accountId, ofx: "SYNTHETIC STALE REVISION", expectedGeneration: nil)
        let decisions = try Self.decisions(movementId: review.preview.items[1].candidates[0].id)
        let operation = try await service.prepareImport(
            review: review,
            decisions: decisions
        )

        await #expect(throws: APIError.mvpConflict(code: "OFX_PREVIEW_STALE")) {
            try await service.reserve(operation)
        }
        #expect(
            OfxImportState.afterWriteFailure(
                .mvpConflict(code: "OFX_PREVIEW_STALE"),
                idempotencyKey: operation.idempotencyKey,
                stage: .reservation
            ) == .outcomeUnresolved(
                idempotencyKey: operation.idempotencyKey,
                stage: .reservation,
                reason: .conflict
            )
        )
    }

    @Test
    func lostReservationResponseCanBeRetriedWithTheOriginalKeyAndBody() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000025")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000026")!
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])
        let reservationCount = Mutex(0)
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            switch request.url?.path {
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: movementId))
            case "/mvp/ofx-imports/reserve":
                let attempt = reservationCount.withLock { count in
                    count += 1
                    return count
                }
                if attempt == 1 { return .failure(URLError(.timedOut)) }
                let key = request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""
                return Self.response(request, body: Self.reservationJSON(key: key, accountId: accountId))
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let review = try await service.preview(accountId: accountId, ofx: "SYNTHETIC RESERVATION RETRY", expectedGeneration: nil)
        let operation = try await service.prepareImport(
            review: review,
            decisions: Self.decisions(movementId: movementId)
        )
        await #expect(throws: APIError.transport(code: .timedOut)) {
            try await service.reserve(operation)
        }
        let reservation = try await service.reserve(operation)
        let reserveRequests = requests.withLock { $0.filter { $0.url?.path == "/mvp/ofx-imports/reserve" } }

        #expect(reservation.status == .reserved)
        #expect(reserveRequests.count == 2)
        #expect(reserveRequests.allSatisfy {
            $0.value(forHTTPHeaderField: "Idempotency-Key") == operation.idempotencyKey.uuidString
        })
        #expect(reserveRequests[0].httpBody == reserveRequests[1].httpBody)
    }

    @Test
    func timeoutAndNullReceiptRemainUnresolvedAndOriginalOperationCanBeRetried() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000031")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000032")!
        let importedMovementId = UUID(uuidString: "00000000-0000-4000-8000-000000000033")!
        let linkedMovementId = UUID(uuidString: "00000000-0000-4000-8000-000000000034")!
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])
        let confirmationCount = Mutex(0)

        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            switch request.url?.path {
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: movementId))
            case "/mvp/ofx-imports/reserve":
                let key = request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""
                return Self.response(request, body: Self.reservationJSON(key: key, accountId: accountId))
            case "/mvp/ofx-imports/confirm":
                let attempt = confirmationCount.withLock { count in
                    count += 1
                    return count
                }
                if attempt == 1 { return .failure(URLError(.timedOut)) }
                let receiptId = try #require(UUID(uuidString: request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""))
                return Self.response(request, body: Self.receiptJSON(
                    receiptId: receiptId,
                    accountId: accountId,
                    importedMovementId: importedMovementId,
                    linkedMovementId: linkedMovementId
                ))
            case "/mvp/ofx-imports/receipt":
                return Self.response(request, body: #"{"receipt":null}"#)
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let review = try await service.preview(accountId: accountId, ofx: "SYNTHETIC RECOVERY DOCUMENT", expectedGeneration: nil)
        let operation = try await service.prepareImport(
            review: review,
            decisions: Self.decisions(movementId: movementId)
        )

        _ = try await service.reserve(operation)
        await #expect(throws: APIError.transport(code: .timedOut)) {
            try await service.confirm(operation)
        }
        #expect(
            OfxImportState.afterWriteFailure(
                .transport(code: .timedOut),
                idempotencyKey: operation.idempotencyKey,
                stage: .confirmation
            ) == .outcomeUnresolved(
                idempotencyKey: operation.idempotencyKey,
                stage: .confirmation,
                reason: .transportFailure
            )
        )
        let missingReceipt = try await service.lookupReceipt(for: operation)
        #expect(missingReceipt == nil)
        #expect(
            OfxImportState.afterReceiptLookup(missingReceipt, idempotencyKey: operation.idempotencyKey)
                == .outcomeUnresolved(
                    idempotencyKey: operation.idempotencyKey,
                    stage: .receiptLookup,
                    reason: .receiptUnavailable
                )
        )

        let recoveredReceipt = try await service.confirm(operation)
        let captured = requests.withLock { $0 }
        let reserveRequests = captured.filter { $0.url?.path == "/mvp/ofx-imports/reserve" }
        let confirmationRequests = captured.filter { $0.url?.path == "/mvp/ofx-imports/confirm" }
        let receiptRequest = try #require(captured.first { $0.url?.path == "/mvp/ofx-imports/receipt" })
        #expect(reserveRequests.count == 1)
        #expect(confirmationRequests.count == 2)
        #expect(reserveRequests.allSatisfy {
            $0.value(forHTTPHeaderField: "Idempotency-Key") == operation.idempotencyKey.uuidString
        })
        #expect(confirmationRequests.allSatisfy {
            $0.value(forHTTPHeaderField: "Idempotency-Key") == operation.idempotencyKey.uuidString
        })
        #expect(reserveRequests[0].httpBody == confirmationRequests[0].httpBody)
        #expect(confirmationRequests[0].httpBody == confirmationRequests[1].httpBody)
        let receiptJSON = try #require(JSONSerialization.jsonObject(with: receiptRequest.httpBody ?? Data()) as? [String: Any])
        #expect(Set(receiptJSON.keys) == Set(["accountId"]))
        #expect(recoveredReceipt.id == operation.idempotencyKey)
    }

    @Test
    func relaunchRecoveryCanCloseAndAcknowledgeWithoutTheOriginalDocument() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000041")!
        let intentKey = UUID(uuidString: "00000000-0000-4000-8000-000000000042")!
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: Self.intentsJSON(key: intentKey, accountId: accountId, status: "reserved"))
            case "/mvp/intents/close":
                return Self.response(request, body: Self.closeJSON(key: intentKey, status: "closed_no_effect"))
            case "/mvp/intents/acknowledge":
                return Self.response(request, body: #"{"acknowledged":true}"#)
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let intent = try #require(try await service.pendingIntents().first)
        #expect(intent.accountId == accountId)
        #expect(try await service.recover(intent) == .reserved(idempotencyKey: intentKey))
        let resolution = try await service.close(intent)
        #expect(OfxImportState.afterClose(resolution) == .closedNoEffect(idempotencyKey: intentKey))
        let acknowledged = try await service.acknowledge(intent, after: resolution)
        #expect(acknowledged == .acknowledged(idempotencyKey: intentKey))

        let captured = requests.withLock { $0 }
        #expect(captured.map { $0.url?.path } == [
            "/mvp/ofx-imports/intents", "/mvp/intents/close", "/mvp/intents/acknowledge"
        ])
        #expect(captured[1].value(forHTTPHeaderField: "Idempotency-Key") == intentKey.uuidString)
        #expect(captured[2].value(forHTTPHeaderField: "Idempotency-Key") == intentKey.uuidString)
        #expect(captured[0].httpBody == nil)
        for request in captured.dropFirst() {
            let body = try #require(request.httpBody)
            let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(json["confirmed"] as? Bool == true)
        }
    }

    @Test
    func committedIntentRecoversCanonicalReceiptWithoutTheOriginalDocument() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000051")!
        let intentKey = UUID(uuidString: "00000000-0000-4000-8000-000000000052")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000053")!
        let baseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: baseURL) { request in
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: Self.intentsJSON(key: intentKey, accountId: accountId, status: "committed"))
            case "/mvp/ofx-imports/receipt":
                let receipt = Self.receiptJSON(
                    receiptId: intentKey,
                    accountId: accountId,
                    importedMovementId: movementId,
                    linkedMovementId: UUID(uuidString: "00000000-0000-4000-8000-000000000055")!
                )
                return Self.response(request, body: "{\"receipt\":\(receipt)}")
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let intent = try #require(try await service.pendingIntents().first)
        let state = try await service.recover(intent)
        guard case let .committed(receipt) = state else {
            Issue.record("A committed intent with a receipt should recover as committed.")
            return
        }
        #expect(receipt.accountId == accountId)
        #expect(receipt.id == intentKey)
        #expect(receipt.summary.imported == 1)
    }

    @Test
    func confirmationRejectsReceiptFromAnotherBatchForTheSameAccount() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000061")!
        let operationKey = UUID(uuidString: "00000000-0000-4000-8000-000000000062")!
        let otherBatchKey = UUID(uuidString: "00000000-0000-4000-8000-000000000063")!
        let baseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: baseURL) { request in
            Self.response(request, body: Self.receiptJSON(
                receiptId: otherBatchKey,
                accountId: accountId,
                importedMovementId: UUID(),
                linkedMovementId: UUID()
            ))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let operation = Self.makeOperation(
            key: operationKey,
            accountId: accountId,
            environmentID: baseURL.absoluteString
        )
        await #expect(throws: OfxImportServiceError.receiptIdMismatch) {
            try await service.confirm(operation)
        }
    }

    @Test
    func recoveryRejectsReceiptFromAnotherBatchForTheSameAccount() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000064")!
        let operationKey = UUID(uuidString: "00000000-0000-4000-8000-000000000065")!
        let otherBatchKey = UUID(uuidString: "00000000-0000-4000-8000-000000000066")!
        let baseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: baseURL) { request in
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: Self.intentsJSON(key: operationKey, accountId: accountId, status: "committed"))
            case "/mvp/ofx-imports/receipt":
                let receipt = Self.receiptJSON(
                    receiptId: otherBatchKey,
                    accountId: accountId,
                    importedMovementId: UUID(),
                    linkedMovementId: UUID()
                )
                return Self.response(request, body: "{\"receipt\":\(receipt)}")
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let operation = Self.makeOperation(
            key: operationKey,
            accountId: accountId,
            environmentID: baseURL.absoluteString
        )
        let otherReceipt = try JSONDecoder().decode(
            OfxImportReceipt.self,
            from: Data(Self.receiptJSON(
                receiptId: otherBatchKey,
                accountId: accountId,
                importedMovementId: UUID(),
                linkedMovementId: UUID()
            ).utf8)
        )
        #expect(
            OfxImportState.afterReceiptLookup(otherReceipt, idempotencyKey: operationKey) == .outcomeUnresolved(
                idempotencyKey: operationKey,
                stage: .receiptLookup,
                reason: .receiptUnavailable
            )
        )
        await #expect(throws: OfxImportServiceError.receiptIdMismatch) {
            try await service.lookupReceipt(for: operation)
        }
        let intent = try #require(try await service.pendingIntents().first)
        await #expect(throws: OfxImportServiceError.receiptIdMismatch) {
            try await service.recover(intent)
        }
    }

    @Test
    func closeRejectsReceiptFromAnotherBatchForTheSameAccount() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000067")!
        let intentKey = UUID(uuidString: "00000000-0000-4000-8000-000000000068")!
        let otherBatchKey = UUID(uuidString: "00000000-0000-4000-8000-000000000069")!
        let baseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: baseURL) { request in
            let receipt = Self.receiptJSON(
                receiptId: otherBatchKey,
                accountId: accountId,
                importedMovementId: UUID(),
                linkedMovementId: UUID()
            )
            return Self.response(request, body: Self.closeJSON(
                key: intentKey,
                status: "committed",
                receipt: receipt
            ))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let intent = try Self.makeIntent(
            key: intentKey,
            accountId: accountId,
            status: .reserved,
            environmentID: baseURL.absoluteString
        )
        await #expect(throws: OfxImportServiceError.receiptIdMismatch) {
            try await service.close(intent)
        }
    }

    @Test
    func acknowledgementRejectsReceiptFromAnotherBatchForTheSameAccount() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-00000000006a")!
        let intentKey = UUID(uuidString: "00000000-0000-4000-8000-00000000006b")!
        let otherBatchKey = UUID(uuidString: "00000000-0000-4000-8000-00000000006c")!
        let baseURL = Self.makeBaseURL()
        URLProtocolStub.install(for: baseURL) { request in
            Self.response(request, body: Self.intentsJSON(key: intentKey, accountId: accountId, status: "committed"))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = Self.makeService(baseURL: baseURL)
        let intent = try #require(try await service.pendingIntents().first)
        let receiptJSON = Self.receiptJSON(
            receiptId: otherBatchKey,
            accountId: accountId,
            importedMovementId: UUID(),
            linkedMovementId: UUID()
        )
        let receipt = try JSONDecoder().decode(OfxImportReceipt.self, from: Data(receiptJSON.utf8))
        let resolutionJSON = Self.closeJSON(key: intentKey, status: "committed", receipt: receiptJSON)
        let resolution = try JSONDecoder().decode(OfxIntentResolution.self, from: Data(resolutionJSON.utf8))

        await #expect(throws: OfxImportServiceError.receiptIdMismatch) {
            try await service.acknowledge(intent, after: receipt)
        }
        await #expect(throws: OfxImportServiceError.receiptIdMismatch) {
            try await service.acknowledge(intent, after: resolution)
        }
    }

    @Test
    func committedIntentCannotRecoverReceiptAfterAuthenticationSessionChanges() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-00000000006d")!
        let intentKey = UUID(uuidString: "00000000-0000-4000-8000-00000000006e")!
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: Self.intentsJSON(key: intentKey, accountId: accountId, status: "committed"))
            case "/mvp/ofx-imports/receipt":
                return Self.response(request, body: #"{"receipt":null}"#)
            case "/mvp/intents/acknowledge":
                return Self.response(request, body: #"{"acknowledged":true}"#)
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let credentials = AuthTokens(
            accessToken: "synthetic-original-access",
            refreshToken: "synthetic-original-refresh",
            tokenType: "Bearer",
            expiresIn: 900
        )
        let authenticationSession = AuthenticationSession(
            service: ControlledAuthenticationService(),
            credentialStore: ControlledCredentialStore(tokens: credentials)
        )
        #expect(try await authenticationSession.restore())
        let service = OfxImportService(apiClient: APIClient(
            baseURL: baseURL,
            session: Self.makeURLSession(),
            authenticationSession: authenticationSession
        ))
        let intent = try #require(try await service.pendingIntents().first)

        let signOut = await authenticationSession.signOutLocally()
        #expect(signOut.confirmed)
        try await authenticationSession.login(
            AuthenticationCredentials(email: "synthetic@example.test", password: "synthetic-password")
        )
        await #expect(throws: OfxImportServiceError.sessionChanged) {
            try await service.recover(intent)
        }

        #expect(requests.withLock { $0.map { $0.url?.path } } == ["/mvp/ofx-imports/intents"])
    }

    @Test @MainActor
    func viewModelRetriesAmbiguousReservationAndConfirmationWithTheOriginalFrozenRequest() async throws {
        let accountId = UUID(uuidString: "00000000-0000-4000-8000-000000000051")!
        let movementId = UUID(uuidString: "00000000-0000-4000-8000-000000000052")!
        let importedMovementId = UUID(uuidString: "00000000-0000-4000-8000-000000000053")!
        let linkedMovementId = UUID(uuidString: "00000000-0000-4000-8000-000000000054")!
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])
        let reservationCount = Mutex(0)
        let confirmationCount = Mutex(0)
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            switch request.url?.path {
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountId, movementId: movementId))
            case "/mvp/ofx-imports/reserve":
                let attempt = reservationCount.withLock { count in
                    count += 1
                    return count
                }
                guard attempt > 1 else { return .failure(URLError(.timedOut)) }
                let key = request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""
                return Self.response(request, body: Self.reservationJSON(key: key, accountId: accountId))
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: #"{"intents":[]}"#)
            case "/mvp/ofx-imports/confirm":
                let attempt = confirmationCount.withLock { count in
                    count += 1
                    return count
                }
                guard attempt > 1 else { return .failure(URLError(.timedOut)) }
                let key = try #require(UUID(uuidString: request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""))
                return Self.response(request, body: Self.receiptJSON(
                    receiptId: key,
                    accountId: accountId,
                    importedMovementId: importedMovementId,
                    linkedMovementId: linkedMovementId
                ))
            case "/mvp/ofx-imports/receipt":
                return Self.response(request, body: #"{"receipt":null}"#)
            case "/mvp/intents/acknowledge":
                return Self.response(request, body: #"{"acknowledged":true}"#)
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let source = "SYNTHETIC OFX RESPONSE-LOSS TEST"
        let fileURL = FileManager.default.temporaryDirectory
            .appending(path: "lenver-ofx-\(UUID().uuidString).ofx")
        try Data(source.utf8).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let model = OfxImportViewModel(service: Self.makeService(baseURL: baseURL))
        #expect(!(await model.recoverPending()))
        await model.importFile(at: fileURL, accountID: accountId, expectedGeneration: nil)
        #expect(model.preview?.items.count == 4)
        model.choose(row: 2, action: .link, movementID: movementId)
        #expect(model.canReserve)

        await model.reserve()
        guard case .outcomeUnresolved(_, .reservation, _) = model.state else {
            Issue.record("A lost reservation response with no listed intent must stay unresolved.")
            return
        }
        let originalOperation = try #require(model.operation)
        #expect(await model.retryRecovery())
        #expect(model.state == .reserved(idempotencyKey: originalOperation.idempotencyKey))

        await model.confirm()
        guard case .outcomeUnresolved(_, .confirmation, _) = model.state else {
            Issue.record("A lost confirmation response and missing receipt must stay unresolved.")
            return
        }
        #expect(await model.retryRecovery())
        let receipt = try #require(model.receipt)
        #expect(model.state == .committed(receipt))
        #expect(receipt.summary.imported == 1)
        #expect(receipt.summary.linked == 1)
        #expect(receipt.summary.ignored == 1)
        #expect(receipt.summary.ineligible == 1)
        #expect(await model.acknowledgeAndFinish())
        #expect(model.state == .reviewing)
        #expect(model.canStartImport)
        #expect(model.preview == nil)
        #expect(model.operation == nil)
        #expect(model.intent == nil)

        let captured = requests.withLock { $0 }
        let previewRequest = try #require(captured.first { $0.url?.path == "/mvp/ofx-imports/preview" })
        let previewJSON = try #require(JSONSerialization.jsonObject(with: previewRequest.httpBody ?? Data()) as? [String: Any])
        #expect(previewJSON["ofx"] as? String == source)
        let reserveRequests = captured.filter { $0.url?.path == "/mvp/ofx-imports/reserve" }
        let confirmationRequests = captured.filter { $0.url?.path == "/mvp/ofx-imports/confirm" }
        #expect(reserveRequests.count == 2)
        #expect(confirmationRequests.count == 2)
        #expect(reserveRequests.allSatisfy {
            $0.value(forHTTPHeaderField: "Idempotency-Key") == originalOperation.idempotencyKey.uuidString
        })
        #expect(confirmationRequests.allSatisfy {
            $0.value(forHTTPHeaderField: "Idempotency-Key") == originalOperation.idempotencyKey.uuidString
        })
        #expect(reserveRequests[0].httpBody == reserveRequests[1].httpBody)
        #expect(confirmationRequests[0].httpBody == confirmationRequests[1].httpBody)
    }

    @Test @MainActor
    func reservationRecoveryRejectsAnotherAccountWithTheSameKey() async throws {
        let accountID = UUID()
        let otherAccount = UUID()
        let candidate = UUID()
        let baseURL = Self.makeBaseURL()
        let key = Mutex<UUID?>(nil)
        let useOriginalAccount = Mutex(false)
        URLProtocolStub.install(for: baseURL) { request in
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                guard let originalKey = key.withLock({ $0 }) else {
                    return Self.response(request, body: #"{"intents":[]}"#)
                }
                let target = useOriginalAccount.withLock { $0 } ? accountID : otherAccount
                return Self.response(request, body: Self.intentsJSON(
                    key: originalKey, accountId: target, status: "reserved"
                ))
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountID, movementId: candidate))
            case "/mvp/ofx-imports/reserve":
                let originalKey = try #require(UUID(uuidString: request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""))
                key.withLock { $0 = originalKey }
                return .failure(URLError(.timedOut))
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).ofx")
        try Data("Synthetic".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = OfxImportViewModel(service: Self.makeService(baseURL: baseURL))
        #expect(!(await model.recoverPending()))
        await model.importFile(at: file, accountID: accountID, expectedGeneration: nil)
        model.choose(row: 2, action: .link, movementID: candidate)
        await model.reserve()
        let original = try #require(model.operation)
        #expect(model.intent == nil)
        #expect(!model.canCloseReservation)
        guard case .outcomeUnresolved(_, .reservation, _) = model.state else {
            Issue.record("An unrelated account must not resolve the reservation.")
            return
        }
        useOriginalAccount.withLock { $0 = true }
        await model.retryUnresolved()
        #expect(model.operation == original)
        #expect(model.intent?.accountId == accountID)
        #expect(model.intent?.idempotencyKey == original.idempotencyKey)
    }

    @Test
    func pendingReservationLookupRejectsChangedSessionAndEnvironment() async throws {
        let baseURL = Self.makeBaseURL()
        let requests = Mutex(0)
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0 += 1 }
            return Self.response(request, body: #"{"intents":[]}"#)
        }
        defer { URLProtocolStub.reset(for: baseURL) }
        let tokens = AuthTokens(
            accessToken: "synthetic-access", refreshToken: "synthetic-refresh",
            tokenType: "Bearer", expiresIn: 900
        )
        let session = AuthenticationSession(
            service: ControlledAuthenticationService(),
            credentialStore: ControlledCredentialStore(tokens: tokens)
        )
        #expect(try await session.restore())
        let service = OfxImportService(apiClient: APIClient(
            baseURL: baseURL, session: Self.makeURLSession(), authenticationSession: session
        ))
        let generation = await session.currentGeneration()
        let operation = Self.makeOperation(
            key: UUID(), accountId: UUID(), environmentID: baseURL.absoluteString,
            sessionGeneration: generation
        )
        _ = await session.signOutLocally()
        await #expect(throws: OfxImportServiceError.sessionChanged) {
            try await service.pendingIntents(for: operation)
        }
        let other = Self.makeOperation(key: UUID(), accountId: UUID(), environmentID: "other-environment")
        await #expect(throws: OfxImportServiceError.environmentMismatch) {
            try await service.pendingIntents(for: other)
        }
        #expect(requests.withLock { $0 } == 0)
    }

    @Test @MainActor
    func reservationLocksReviewAndConflictCanCloseTheOriginalOperation() async throws {
        let accountID = UUID()
        let candidate = UUID()
        let movement = UUID()
        let baseURL = Self.makeBaseURL()
        let requests = Mutex<[URLRequest]>([])
        let entered = Mutex(false)
        let release = DispatchSemaphore(value: 0)
        URLProtocolStub.install(for: baseURL) { request in
            requests.withLock { $0.append(request) }
            let key = request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: #"{"intents":[]}"#)
            case "/mvp/ofx-imports/preview":
                return Self.response(request, body: Self.previewJSON(accountId: accountID, movementId: candidate))
            case "/mvp/ofx-imports/reserve":
                entered.withLock { $0 = true }
                _ = release.wait(timeout: .now() + 10)
                return Self.response(request, body: Self.reservationJSON(key: key, accountId: accountID))
            case "/mvp/ofx-imports/confirm":
                return Self.response(request, statusCode: 409, body: #"{"code":"OFX_PREVIEW_STALE"}"#)
            case "/mvp/ofx-imports/receipt":
                return Self.response(request, body: #"{"receipt":null}"#)
            case "/mvp/intents/close":
                let id = try #require(UUID(uuidString: key))
                let receipt = Self.receiptJSON(
                    receiptId: id, accountId: accountID,
                    importedMovementId: movement, linkedMovementId: candidate
                )
                return Self.response(request, body: Self.closeJSON(key: id, status: "committed", receipt: receipt))
            case "/mvp/intents/acknowledge":
                return Self.response(request, body: #"{"acknowledged":true}"#)
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { release.signal(); URLProtocolStub.reset(for: baseURL) }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).ofx")
        try Data("Synthetic".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var refreshes = 0
        let model = OfxImportViewModel(service: Self.makeService(baseURL: baseURL)) { refreshes += 1 }
        #expect(!(await model.recoverPending()))
        await model.importFile(at: file, accountID: accountID, expectedGeneration: nil)
        model.choose(row: 2, action: .link, movementID: candidate)
        let originalDecision = model.decision(for: 2)
        let reservation = Task { await model.reserve() }
        for _ in 0..<200 where !entered.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(entered.withLock { $0 })
        let original = try #require(model.operation)
        model.choose(row: 2, action: .ignore)
        model.discardReview()
        await model.reserve()
        await model.importFile(at: file, accountID: accountID, expectedGeneration: nil)
        #expect(model.operation == original)
        #expect(model.decision(for: 2) == originalDecision)
        release.signal()
        await reservation.value
        await model.reserve()
        model.choose(row: 2, action: .ignore)
        #expect(model.operation == original)
        #expect(model.decision(for: 2) == originalDecision)
        await model.confirm()
        guard case .outcomeUnresolved(_, .confirmation, .conflict) = model.state else {
            Issue.record("A stale confirmation must remain unresolved.")
            return
        }
        #expect(model.canCloseReservation)
        await model.cancelReservation()
        #expect(model.receipt?.id == original.idempotencyKey)
        #expect(refreshes == 1)
        #expect(await model.acknowledgeAndFinish())
        let writes = requests.withLock { $0 }.filter {
            ["/mvp/ofx-imports/reserve", "/mvp/ofx-imports/confirm", "/mvp/intents/close"].contains($0.url?.path ?? "")
        }
        #expect(writes.count == 3)
        #expect(writes.allSatisfy { $0.value(forHTTPHeaderField: "Idempotency-Key") == original.idempotencyKey.uuidString })
    }

    @Test @MainActor
    func recoveryDrainsEveryIntentAndRefreshesEachCommittedReceipt() async throws {
        let accountID = UUID()
        let first = UUID()
        let second = UUID()
        let baseURL = Self.makeBaseURL()
        let remaining = Mutex([first, second])
        URLProtocolStub.install(for: baseURL) { request in
            let key = UUID(uuidString: request.value(forHTTPHeaderField: "Idempotency-Key") ?? "")
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                let keys = remaining.withLock { $0 }
                let intents = try keys.map { id -> [String: Any] in
                    let json = try JSONSerialization.jsonObject(
                        with: Data(Self.intentsJSON(key: id, accountId: accountID, status: "reserved").utf8)
                    ) as? [String: Any]
                    return try #require((json?["intents"] as? [[String: Any]])?.first)
                }
                let data = try JSONSerialization.data(withJSONObject: ["intents": intents])
                return Self.response(request, body: String(decoding: data, as: UTF8.self))
            case "/mvp/intents/close":
                let id = try #require(key)
                let receipt = Self.receiptJSON(
                    receiptId: id, accountId: accountID, importedMovementId: UUID(), linkedMovementId: UUID()
                )
                return Self.response(request, body: Self.closeJSON(key: id, status: "committed", receipt: receipt))
            case "/mvp/intents/acknowledge":
                let id = try #require(key)
                remaining.withLock { $0.removeAll { $0 == id } }
                return Self.response(request, body: #"{"acknowledged":true}"#)
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }
        var refreshes = 0
        let model = OfxImportViewModel(service: Self.makeService(baseURL: baseURL)) { refreshes += 1 }
        #expect(await model.recoverPending())
        let active = try #require(model.intent)
        #expect(!model.canStartImport)
        #expect(await model.recoverPending())
        #expect(model.intent == active)
        await model.cancelReservation()
        #expect(model.receipt?.id == active.idempotencyKey)
        #expect(!(await model.acknowledgeAndFinish()))
        let next = try #require(model.intent)
        #expect(next.idempotencyKey != active.idempotencyKey)
        #expect(!model.canStartImport)
        await model.cancelReservation()
        #expect(await model.acknowledgeAndFinish())
        #expect(model.canStartImport)
        #expect(refreshes == 2)
    }

    @Test @MainActor
    func fileLimitIsMeasuredInUTF8BytesBeforePreview() async throws {
        let accountID = UUID()
        let baseURL = Self.makeBaseURL()
        let previews = Mutex(0)
        URLProtocolStub.install(for: baseURL) { request in
            switch request.url?.path {
            case "/mvp/ofx-imports/intents":
                return Self.response(request, body: #"{"intents":[]}"#)
            case "/mvp/ofx-imports/preview":
                previews.withLock { $0 += 1 }
                return Self.response(request, body: Self.previewJSON(accountId: accountID, movementId: UUID()))
            default:
                throw URLError(.unsupportedURL)
            }
        }
        defer { URLProtocolStub.reset(for: baseURL) }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).ofx")
        defer { try? FileManager.default.removeItem(at: file) }
        let model = OfxImportViewModel(service: Self.makeService(baseURL: baseURL))
        #expect(!(await model.recoverPending()))
        try Data(String(repeating: "é", count: 32_768).utf8).write(to: file)
        await model.importFile(at: file, accountID: accountID, expectedGeneration: nil)
        #expect(previews.withLock { $0 } == 1)
        try Data(String(repeating: "é", count: 32_769).utf8).write(to: file)
        await model.importFile(at: file, accountID: accountID, expectedGeneration: nil)
        #expect(previews.withLock { $0 } == 1)
        try Data([0xff, 0xfe]).write(to: file)
        await model.importFile(at: file, accountID: accountID, expectedGeneration: nil)
        #expect(previews.withLock { $0 } == 1)
    }

    private nonisolated static func makeService(baseURL: URL) -> OfxImportService {
        OfxImportService(apiClient: APIClient(baseURL: baseURL, session: makeURLSession()))
    }

    private nonisolated static func makeURLSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        return URLSession(configuration: configuration)
    }

    private nonisolated static func makeBaseURL() -> URL {
        URL(string: "https://ofx-\(UUID().uuidString.lowercased()).test")!
    }

    private nonisolated static func response(
        _ request: URLRequest,
        statusCode: Int = 200,
        body: String
    ) -> URLProtocolStub.Behavior {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return .response(response, Data(body.utf8))
    }

    private nonisolated static func previewJSON(accountId: UUID, movementId: UUID) -> String {
        #"{"accountId":"\#(accountId.uuidString)","revision":"1","referenceZone":"America/Sao_Paulo","previewToken":"ofx.preview:\#(String(repeating: "a", count: 64))","source":"user_provided_ofx","items":[{"row":1,"type":"expense","amountMinor":"1850","description":"Synthetic market","day":"2026-12-01","instant":"2026-12-01T12:00:00.000000Z","status":"eligible","reason":null,"candidates":[]},{"row":2,"type":"expense","amountMinor":"1850","description":"Synthetic market","day":"2026-12-01","instant":null,"status":"review_required","reason":null,"candidates":[{"id":"\#(movementId.uuidString)","description":"Existing synthetic movement","amountMinor":"1850","day":"2026-12-01","occurredAt":"2026-12-01T12:00:00.000000Z"}]},{"row":3,"type":"income","amountMinor":"5000","description":"Synthetic refund","day":"2026-12-02","instant":null,"status":"eligible","reason":null,"candidates":[]},{"row":4,"type":null,"amountMinor":"0","description":null,"day":null,"instant":null,"status":"ineligible","reason":"insufficient_precision","candidates":[]}]}"#
    }

    private nonisolated static func reservationJSON(key: String, accountId: UUID) -> String {
        #"{"intent":{"intentKey":"\#(key)","operation":"mvp.ofx.confirm","targetId":"\#(accountId.uuidString)","terms":{},"status":"reserved","reservedAt":"2026-12-25T12:00:00.000000Z","expiresAt":"2027-01-24T12:00:00.000000Z","terminalAt":null}}"#
    }

    private nonisolated static func intentsJSON(key: UUID, accountId: UUID, status: String) -> String {
        #"{"intents":[{"intentKey":"\#(key.uuidString)","operation":"mvp.ofx.confirm","targetId":"\#(accountId.uuidString)","terms":{"documentDigest":"synthetic-only"},"status":"\#(status)","reservedAt":"2026-12-25T12:00:00.000000Z","expiresAt":"2027-01-24T12:00:00.000000Z","terminalAt":\#(status == "reserved" ? "null" : "\"2026-12-25T12:01:00.000000Z\"")}] }"#
    }

    private nonisolated static func closeJSON(key: UUID, status: String, receipt: String? = nil) -> String {
        let encodedReceipt = receipt ?? "null"
        return #"{"status":"\#(status)","intentKey":"\#(key.uuidString)","receipt":\#(encodedReceipt),"terminalAt":"2026-12-25T12:01:00.000000Z"}"#
    }

    private nonisolated static func receiptJSON(
        receiptId: UUID,
        accountId: UUID,
        importedMovementId: UUID,
        linkedMovementId: UUID
    ) -> String {
        #"{"id":"\#(receiptId.uuidString)","accountId":"\#(accountId.uuidString)","previousRevision":"1","revision":"2","confirmedAt":"2026-12-25T12:01:00.000000Z","items":[{"row":1,"status":"imported","movementId":"\#(importedMovementId.uuidString)","revision":"2"},{"row":2,"status":"linked","movementId":"\#(linkedMovementId.uuidString)","revision":"2"},{"row":3,"status":"ignored","reason":"user_ignored"},{"row":4,"status":"ineligible","reason":"insufficient_precision"}]}"#
    }

    private nonisolated static func decisions(movementId: UUID) throws -> [OfxImportDecision] {
        [
            try OfxImportDecision(row: 1, action: .import),
            try OfxImportDecision(row: 2, action: .link, movementId: movementId),
            try OfxImportDecision(row: 3, action: .ignore)
        ]
    }

    private nonisolated static func makeOperation(
        key: UUID,
        accountId: UUID,
        environmentID: String,
        sessionGeneration: Int? = nil
    ) -> OfxImportOperation {
        OfxImportOperation(
            idempotencyKey: key,
            accountId: accountId,
            environmentID: environmentID,
            sessionGeneration: sessionGeneration,
            frozenRequestBody: Data("{}".utf8)
        )
    }

    private nonisolated static func makeIntent(
        key: UUID,
        accountId: UUID,
        status: MvpIntentStatus,
        environmentID: String,
        sessionGeneration: Int? = nil
    ) throws -> OfxImportIntent {
        OfxImportIntent(
            idempotencyKey: key,
            accountId: accountId,
            status: status,
            reservedAt: try MvpTimestamp("2026-12-25T12:00:00.000000Z"),
            expiresAt: try MvpTimestamp("2027-01-24T12:00:00.000000Z"),
            terminalAt: status == .reserved ? nil : try MvpTimestamp("2026-12-25T12:01:00.000000Z"),
            environmentID: environmentID,
            sessionGeneration: sessionGeneration
        )
    }
}
