import Foundation

nonisolated struct OfxImportService: Sendable {
    static let intentOperation = "mvp.ofx.confirm"

    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    var environmentID: String { apiClient.environmentID }

    func preview(accountId: UUID, ofx: String, expectedGeneration generation: Int?) async throws -> OfxImportReviewSession {
        try Task.checkCancellation()
        guard await apiClient.currentGeneration() == generation else {
            throw OfxImportServiceError.sessionChanged
        }
        let request = OfxPreviewRequest(accountId: accountId, ofx: ofx)
        let preview: OfxPreview = try await apiClient.post(
            path: "/mvp/ofx-imports/preview",
            body: request,
            headers: [:],
            expectedStatusCode: 200,
            expectedGeneration: generation
        )
        guard preview.accountId == accountId else { throw OfxImportServiceError.accountMismatch }
        return OfxImportReviewSession(
            preview: preview,
            environmentID: apiClient.environmentID,
            sessionGeneration: generation,
            sourceDocument: ofx
        )
    }

    func prepareImport(
        review: OfxImportReviewSession,
        decisions: [OfxImportDecision]
    ) async throws -> OfxImportOperation {
        guard review.environmentID == apiClient.environmentID else {
            throw OfxImportServiceError.environmentMismatch
        }
        guard await apiClient.currentGeneration() == review.sessionGeneration else {
            throw OfxImportServiceError.sessionChanged
        }
        try Self.validate(decisions: decisions, against: review.preview)

        let request = OfxConfirmationRequest(
            accountId: review.preview.accountId,
            ofx: review.sourceDocument,
            previewToken: review.preview.previewToken,
            decisions: decisions
        )
        return OfxImportOperation(
            idempotencyKey: UUID(),
            accountId: review.preview.accountId,
            environmentID: review.environmentID,
            sessionGeneration: review.sessionGeneration,
            frozenRequestBody: try APIClient.freeze(request)
        )
    }

    /// Revalidates the current preview on every call. Keep the key and frozen body if a
    /// reservation response is lost; resolve a conflict through the receipt/intents API.
    func reserve(_ operation: OfxImportOperation) async throws -> OfxIntentReservation {
        try await validateScope(of: operation)
        let response: OfxIntentReservationEnvelope = try await apiClient.post(
            path: "/mvp/ofx-imports/reserve",
            frozenBody: operation.frozenRequestBody,
            headers: idempotencyHeaders(operation.idempotencyKey),
            expectedStatusCode: 200,
            expectedGeneration: operation.sessionGeneration
        )
        let reservation = response.intent
        guard reservation.intentKey == operation.idempotencyKey else {
            throw OfxImportServiceError.intentKeyMismatch
        }
        guard reservation.operation == Self.intentOperation else {
            throw OfxImportServiceError.intentOperationMismatch
        }
        guard reservation.targetId == operation.accountId else {
            throw OfxImportServiceError.accountMismatch
        }
        return reservation
    }

    /// Confirms or replays the exact frozen operation. Retry this method with the same
    /// operation after a lost confirmation response; a fresh reserve call can conflict
    /// after a successful commit because reserve revalidates the current revision.
    func confirm(_ operation: OfxImportOperation) async throws -> OfxImportReceipt {
        try await validateScope(of: operation)
        let receipt: OfxImportReceipt = try await apiClient.post(
            path: "/mvp/ofx-imports/confirm",
            frozenBody: operation.frozenRequestBody,
            headers: idempotencyHeaders(operation.idempotencyKey),
            expectedStatusCode: 200,
            expectedGeneration: operation.sessionGeneration
        )
        try validateReceipt(
            receipt,
            accountId: operation.accountId,
            idempotencyKey: operation.idempotencyKey
        )
        return receipt
    }

    func pendingIntents() async throws -> [OfxImportIntent] {
        try await pendingIntents(generation: apiClient.currentGeneration())
    }

    func pendingIntents(for operation: OfxImportOperation) async throws -> [OfxImportIntent] {
        try await validateScope(of: operation)
        let intents = try await pendingIntents(generation: operation.sessionGeneration)
        try await validateScope(of: operation)
        return intents
    }

    private func pendingIntents(generation: Int?) async throws -> [OfxImportIntent] {
        let response: OfxPendingIntentsEnvelope = try await apiClient.get(
            path: "/mvp/ofx-imports/intents",
            expectedGeneration: generation
        )
        return try response.intents.map {
            try makeIntent(from: $0, generation: generation)
        }
    }

    func lookupReceipt(for operation: OfxImportOperation) async throws -> OfxImportReceipt? {
        try await validateScope(of: operation)
        return try await lookupReceipt(
            accountId: operation.accountId,
            idempotencyKey: operation.idempotencyKey,
            environmentID: operation.environmentID,
            generation: operation.sessionGeneration
        )
    }

    func recover(_ intent: OfxImportIntent) async throws -> OfxImportState {
        try await validateScope(of: intent)
        switch intent.status {
        case .reserved:
            return .reserved(idempotencyKey: intent.idempotencyKey)
        case .closedNoEffect:
            return .closedNoEffect(idempotencyKey: intent.idempotencyKey)
        case .committed:
            let receipt = try await lookupReceipt(
                accountId: intent.accountId,
                idempotencyKey: intent.idempotencyKey,
                environmentID: intent.environmentID,
                generation: intent.sessionGeneration
            )
            return OfxImportState.afterReceiptLookup(receipt, idempotencyKey: intent.idempotencyKey)
        }
    }

    func close(_ intent: OfxImportIntent) async throws -> OfxIntentResolution {
        try await validateScope(of: intent)
        guard intent.status == .reserved else { throw OfxImportServiceError.intentNotReserved }
        let resolution: OfxIntentResolution = try await apiClient.post(
            path: "/mvp/intents/close",
            body: OfxIntentConfirmation(),
            headers: idempotencyHeaders(intent.idempotencyKey),
            expectedStatusCode: 200,
            expectedGeneration: intent.sessionGeneration
        )
        guard resolution.intentKey == intent.idempotencyKey else {
            throw OfxImportServiceError.intentKeyMismatch
        }
        if let receipt = resolution.receipt {
            try validateReceipt(
                receipt,
                accountId: intent.accountId,
                idempotencyKey: intent.idempotencyKey
            )
        }
        return resolution
    }

    func acknowledge(_ intent: OfxImportIntent) async throws -> OfxImportState {
        try await validateScope(of: intent)
        guard intent.status != .reserved else {
            throw OfxImportServiceError.acknowledgementRequiresTerminalIntent
        }
        guard intent.status != .committed else {
            throw OfxImportServiceError.receiptRequiredForAcknowledgement
        }
        try await acknowledge(idempotencyKey: intent.idempotencyKey, generation: intent.sessionGeneration)
        return .acknowledged(idempotencyKey: intent.idempotencyKey)
    }

    func acknowledge(
        _ intent: OfxImportIntent,
        after receipt: OfxImportReceipt
    ) async throws -> OfxImportState {
        try await validateScope(of: intent)
        guard intent.status == .committed else {
            throw OfxImportServiceError.acknowledgementRequiresTerminalIntent
        }
        try validateReceipt(receipt, accountId: intent.accountId, idempotencyKey: intent.idempotencyKey)
        try await acknowledge(idempotencyKey: intent.idempotencyKey, generation: intent.sessionGeneration)
        return .acknowledged(idempotencyKey: intent.idempotencyKey)
    }

    func acknowledge(
        _ intent: OfxImportIntent,
        after resolution: OfxIntentResolution
    ) async throws -> OfxImportState {
        try await validateScope(of: intent)
        guard resolution.intentKey == intent.idempotencyKey else {
            throw OfxImportServiceError.intentKeyMismatch
        }
        guard resolution.status != .reserved else {
            throw OfxImportServiceError.acknowledgementRequiresTerminalIntent
        }
        if resolution.status == .committed, resolution.receipt == nil {
            throw OfxImportServiceError.receiptRequiredForAcknowledgement
        }
        if let receipt = resolution.receipt {
            try validateReceipt(
                receipt,
                accountId: intent.accountId,
                idempotencyKey: intent.idempotencyKey
            )
        }
        try await acknowledge(idempotencyKey: intent.idempotencyKey, generation: intent.sessionGeneration)
        return .acknowledged(idempotencyKey: intent.idempotencyKey)
    }

    private func lookupReceipt(
        accountId: UUID,
        idempotencyKey: UUID,
        environmentID: String,
        generation: Int?
    ) async throws -> OfxImportReceipt? {
        guard environmentID == apiClient.environmentID else {
            throw OfxImportServiceError.environmentMismatch
        }
        let response: OfxReceiptEnvelope = try await apiClient.post(
            path: "/mvp/ofx-imports/receipt",
            body: OfxAccountRequest(accountId: accountId),
            headers: idempotencyHeaders(idempotencyKey),
            expectedStatusCode: 200,
            expectedGeneration: generation
        )
        if let receipt = response.receipt {
            try validateReceipt(receipt, accountId: accountId, idempotencyKey: idempotencyKey)
        }
        return response.receipt
    }

    private func validateReceipt(
        _ receipt: OfxImportReceipt,
        accountId: UUID,
        idempotencyKey: UUID
    ) throws {
        guard receipt.accountId == accountId else {
            throw OfxImportServiceError.accountMismatch
        }
        guard receipt.id == idempotencyKey else {
            throw OfxImportServiceError.receiptIdMismatch
        }
    }

    private func acknowledge(idempotencyKey: UUID, generation: Int?) async throws {
        let response: OfxAcknowledgementResponse = try await apiClient.post(
            path: "/mvp/intents/acknowledge",
            body: OfxIntentConfirmation(),
            headers: idempotencyHeaders(idempotencyKey),
            expectedStatusCode: 200,
            expectedGeneration: generation
        )
        guard response.acknowledged else { throw APIError.invalidResponse }
    }

    private func makeIntent(from reservation: OfxIntentReservation, generation: Int?) throws -> OfxImportIntent {
        guard reservation.operation == Self.intentOperation else {
            throw OfxImportServiceError.intentOperationMismatch
        }
        guard let accountId = reservation.targetId else {
            throw OfxImportServiceError.accountMismatch
        }
        return OfxImportIntent(
            idempotencyKey: reservation.intentKey,
            accountId: accountId,
            status: reservation.status,
            reservedAt: reservation.reservedAt,
            expiresAt: reservation.expiresAt,
            terminalAt: reservation.terminalAt,
            environmentID: apiClient.environmentID,
            sessionGeneration: generation
        )
    }

    private func validateScope(of operation: OfxImportOperation) async throws {
        guard operation.environmentID == apiClient.environmentID else {
            throw OfxImportServiceError.environmentMismatch
        }
        guard await apiClient.currentGeneration() == operation.sessionGeneration else {
            throw OfxImportServiceError.sessionChanged
        }
    }

    private func validateScope(of intent: OfxImportIntent) async throws {
        guard intent.environmentID == apiClient.environmentID else {
            throw OfxImportServiceError.environmentMismatch
        }
        guard await apiClient.currentGeneration() == intent.sessionGeneration else {
            throw OfxImportServiceError.sessionChanged
        }
    }

    private func idempotencyHeaders(_ key: UUID) -> [String: String] {
        ["Idempotency-Key": key.uuidString]
    }

    private static func validate(decisions: [OfxImportDecision], against preview: OfxPreview) throws {
        var decisionsByRow: [Int: OfxImportDecision] = [:]
        for decision in decisions {
            guard decisionsByRow.updateValue(decision, forKey: decision.row) == nil else {
                throw OfxImportDecisionError.duplicateRow
            }
        }

        var requiredRows = Set<Int>()
        var linkedMovements = Set<UUID>()
        for item in preview.items {
            switch item.status {
            case .eligible, .reviewRequired:
                requiredRows.insert(item.row)
                guard let decision = decisionsByRow[item.row] else {
                    throw OfxImportDecisionError.missingDecision
                }
                if decision.action == .link {
                    guard let movementId = decision.movementId,
                          item.candidates.contains(where: { $0.id == movementId }) else {
                        throw OfxImportDecisionError.candidateNotListed
                    }
                    guard linkedMovements.insert(movementId).inserted else {
                        throw OfxImportDecisionError.movementLinkedMoreThanOnce
                    }
                }
            case .alreadyRegistered, .ineligible:
                guard decisionsByRow[item.row] == nil else {
                    throw OfxImportDecisionError.unexpectedRow
                }
            }
        }

        guard Set(decisionsByRow.keys).isSubset(of: requiredRows) else {
            throw OfxImportDecisionError.unexpectedRow
        }
        guard Set(decisionsByRow.keys) == requiredRows else {
            throw OfxImportDecisionError.missingDecision
        }
    }
}

private nonisolated struct OfxPreviewRequest: Encodable, Sendable {
    let accountId: UUID
    let ofx: String
}

private nonisolated struct OfxConfirmationRequest: Encodable, Sendable {
    let accountId: UUID
    let ofx: String
    let previewToken: String
    let decisions: [OfxImportDecision]
}

private nonisolated struct OfxAccountRequest: Encodable, Sendable {
    let accountId: UUID
}

private nonisolated struct OfxIntentConfirmation: Encodable, Sendable {
    let confirmed = true
}

private nonisolated struct OfxIntentReservationEnvelope: Decodable, Sendable {
    let intent: OfxIntentReservation
}

private nonisolated struct OfxPendingIntentsEnvelope: Decodable, Sendable {
    let intents: [OfxIntentReservation]
}

private nonisolated struct OfxReceiptEnvelope: Decodable, Sendable {
    let receipt: OfxImportReceipt?
}

private nonisolated struct OfxAcknowledgementResponse: Decodable, Sendable {
    let acknowledged: Bool
}
