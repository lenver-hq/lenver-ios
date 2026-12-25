import Foundation

nonisolated struct OfxMinorUnits: Codable, Equatable, Sendable {
    let value: Int64

    init(_ value: Int64) throws {
        guard value >= 0, value <= 999_999_999_999 else {
            throw OfxImportModelError.invalidAmount
        }
        self.value = value
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard rawValue.range(
            of: #"^(0|[1-9][0-9]{0,11})$"#,
            options: .regularExpression
        ) != nil, let value = Int64(rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected OFX minor units as a non-negative decimal string."
            )
        }
        self.value = value
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(String(value))
    }
}

nonisolated enum OfxImportDecisionAction: String, Codable, Equatable, Sendable {
    case `import`
    case link
    case ignore
}

nonisolated enum OfxImportDecisionError: Error, Equatable, Sendable {
    case invalidRow
    case movementIDRequiredForLink
    case movementIDOnlyAllowedForLink
    case duplicateRow
    case missingDecision
    case unexpectedRow
    case candidateNotListed
    case movementLinkedMoreThanOnce
}

nonisolated struct OfxImportDecision: Encodable, Equatable, Sendable {
    let row: Int
    let action: OfxImportDecisionAction
    let movementId: UUID?

    init(
        row: Int,
        action: OfxImportDecisionAction,
        movementId: UUID? = nil
    ) throws {
        guard (1...100).contains(row) else {
            throw OfxImportDecisionError.invalidRow
        }
        if action == .link, movementId == nil {
            throw OfxImportDecisionError.movementIDRequiredForLink
        }
        if action != .link, movementId != nil {
            throw OfxImportDecisionError.movementIDOnlyAllowedForLink
        }

        self.row = row
        self.action = action
        self.movementId = movementId
    }
}

nonisolated enum OfxPreviewReason: String, Decodable, Equatable, Sendable {
    case alreadyRegistered = "already_registered"
    case unsupportedMovement = "unsupported_movement"
    case insufficientPrecision = "insufficient_precision"
    case beforeCoverage = "before_coverage"
    case futureOccurrence = "future_occurrence"
    case tooManyCandidates = "too_many_candidates"
}

nonisolated enum OfxPreviewItemStatus: String, Decodable, Equatable, Sendable {
    case eligible
    case reviewRequired = "review_required"
    case alreadyRegistered = "already_registered"
    case ineligible
}

nonisolated enum OfxPreviewSource: String, Decodable, Equatable, Sendable {
    case userProvidedOfx = "user_provided_ofx"
}

nonisolated struct OfxPreviewCandidate: Decodable, Equatable, Identifiable, Sendable {
    let id: UUID
    let description: String?
    let amountMinor: OfxMinorUnits
    let day: String?
    let occurredAt: MvpTimestamp?

    private enum CodingKeys: String, CodingKey {
        case id, description, amountMinor, day, occurredAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        description = try container.decode(OfxNullable<String>.self, forKey: .description).value
        amountMinor = try container.decode(OfxMinorUnits.self, forKey: .amountMinor)
        day = try container.decode(OfxNullable<String>.self, forKey: .day).value
        occurredAt = try container.decode(OfxNullable<MvpTimestamp>.self, forKey: .occurredAt).value
        guard amountMinor.value > 0, amountMinor.value <= 999_999_999 else {
            throw OfxImportModelError.invalidAmount
        }
    }
}

nonisolated struct OfxPreviewItem: Decodable, Equatable, Identifiable, Sendable {
    let row: Int
    let type: TransactionType?
    let amountMinor: OfxMinorUnits
    let description: String?
    let day: String?
    let instant: MvpTimestamp?
    let status: OfxPreviewItemStatus
    let reason: OfxPreviewReason?
    let candidates: [OfxPreviewCandidate]

    var id: Int { row }

    private enum CodingKeys: String, CodingKey {
        case row, type, amountMinor, description, day, instant, status, reason, candidates
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        row = try container.decode(Int.self, forKey: .row)
        type = try container.decode(OfxNullable<TransactionType>.self, forKey: .type).value
        amountMinor = try container.decode(OfxMinorUnits.self, forKey: .amountMinor)
        description = try container.decode(OfxNullable<String>.self, forKey: .description).value
        day = try container.decode(OfxNullable<String>.self, forKey: .day).value
        instant = try container.decode(OfxNullable<MvpTimestamp>.self, forKey: .instant).value
        status = try container.decode(OfxPreviewItemStatus.self, forKey: .status)
        reason = try container.decode(OfxNullable<OfxPreviewReason>.self, forKey: .reason).value
        candidates = try container.decode([OfxPreviewCandidate].self, forKey: .candidates)

        guard (1...100).contains(row) else { throw OfxImportModelError.invalidRow }
        switch status {
        case .eligible:
            guard reason == nil, candidates.isEmpty else { throw OfxImportModelError.invalidPreviewItem }
        case .reviewRequired:
            guard reason == nil, !candidates.isEmpty else { throw OfxImportModelError.invalidPreviewItem }
        case .alreadyRegistered:
            guard reason == .alreadyRegistered, candidates.isEmpty else {
                throw OfxImportModelError.invalidPreviewItem
            }
        case .ineligible:
            guard reason != nil, reason != .alreadyRegistered, candidates.isEmpty else {
                throw OfxImportModelError.invalidPreviewItem
            }
        }
    }
}

nonisolated struct OfxPreview: Decodable, Equatable, Sendable {
    let accountId: UUID
    let revision: String
    let referenceZone: String
    let previewToken: String
    let source: OfxPreviewSource
    let items: [OfxPreviewItem]

    private enum CodingKeys: String, CodingKey {
        case accountId, revision, referenceZone, previewToken, source, items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accountId = try container.decode(UUID.self, forKey: .accountId)
        revision = try container.decode(String.self, forKey: .revision)
        referenceZone = try container.decode(String.self, forKey: .referenceZone)
        previewToken = try container.decode(String.self, forKey: .previewToken)
        source = try container.decode(OfxPreviewSource.self, forKey: .source)
        items = try container.decode([OfxPreviewItem].self, forKey: .items)

        guard revision.range(of: #"^[1-9][0-9]{0,18}$"#, options: .regularExpression) != nil,
              previewToken.range(of: #"^ofx\.preview:[a-f0-9]{64}$"#, options: .regularExpression) != nil,
              !items.isEmpty,
              Set(items.map(\.row)).count == items.count else {
            throw OfxImportModelError.invalidPreview
        }
    }
}

nonisolated enum OfxImportResultStatus: String, Decodable, Equatable, Sendable {
    case imported
    case linked
    case ignored
    case ineligible
}

nonisolated enum OfxImportResultReason: String, Decodable, Equatable, Sendable {
    case alreadyRegistered = "already_registered"
    case userIgnored = "user_ignored"
    case unsupportedMovement = "unsupported_movement"
    case insufficientPrecision = "insufficient_precision"
    case beforeCoverage = "before_coverage"
    case futureOccurrence = "future_occurrence"
    case tooManyCandidates = "too_many_candidates"
}

nonisolated struct OfxImportResultItem: Decodable, Equatable, Identifiable, Sendable {
    let row: Int
    let status: OfxImportResultStatus
    let movementId: UUID?
    let revision: String?
    let reason: OfxImportResultReason?

    var id: Int { row }

    private enum CodingKeys: String, CodingKey {
        case row, status, movementId, revision, reason
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        row = try container.decode(Int.self, forKey: .row)
        status = try container.decode(OfxImportResultStatus.self, forKey: .status)
        movementId = try container.decodeIfPresent(UUID.self, forKey: .movementId)
        revision = try container.decodeIfPresent(String.self, forKey: .revision)
        reason = try container.decodeIfPresent(OfxImportResultReason.self, forKey: .reason)

        guard (1...100).contains(row) else { throw OfxImportModelError.invalidRow }
        switch status {
        case .imported, .linked:
            guard movementId != nil, revision != nil, reason == nil else {
                throw OfxImportModelError.invalidReceiptItem
            }
        case .ignored:
            guard movementId == nil, revision == nil,
                  reason == .alreadyRegistered || reason == .userIgnored else {
                throw OfxImportModelError.invalidReceiptItem
            }
        case .ineligible:
            guard movementId == nil, revision == nil,
                  reason != nil, reason != .alreadyRegistered, reason != .userIgnored else {
                throw OfxImportModelError.invalidReceiptItem
            }
        }
    }
}

nonisolated struct OfxImportSummary: Equatable, Sendable {
    let imported: Int
    let linked: Int
    let ignored: Int
    let ineligible: Int

    init(items: [OfxImportResultItem]) {
        imported = items.filter { $0.status == .imported }.count
        linked = items.filter { $0.status == .linked }.count
        ignored = items.filter { $0.status == .ignored }.count
        ineligible = items.filter { $0.status == .ineligible }.count
    }

    var total: Int { imported + linked + ignored + ineligible }
}

nonisolated struct OfxImportReceipt: Decodable, Equatable, Sendable {
    let id: UUID
    let accountId: UUID
    let previousRevision: String
    let revision: String
    let confirmedAt: MvpTimestamp
    let items: [OfxImportResultItem]

    var summary: OfxImportSummary { OfxImportSummary(items: items) }

    private enum CodingKeys: String, CodingKey {
        case id, accountId, previousRevision, revision, confirmedAt, items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        accountId = try container.decode(UUID.self, forKey: .accountId)
        previousRevision = try container.decode(String.self, forKey: .previousRevision)
        revision = try container.decode(String.self, forKey: .revision)
        confirmedAt = try container.decode(MvpTimestamp.self, forKey: .confirmedAt)
        items = try container.decode([OfxImportResultItem].self, forKey: .items)
        guard !items.isEmpty, Set(items.map(\.row)).count == items.count else {
            throw OfxImportModelError.invalidReceipt
        }
    }
}

nonisolated struct OfxIntentReservation: Decodable, Equatable, Sendable {
    let intentKey: UUID
    let operation: String
    let targetId: UUID?
    let status: MvpIntentStatus
    let reservedAt: MvpTimestamp
    let expiresAt: MvpTimestamp
    let terminalAt: MvpTimestamp?

    private enum CodingKeys: String, CodingKey {
        case intentKey, operation, targetId, status, reservedAt, expiresAt, terminalAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        intentKey = try container.decode(UUID.self, forKey: .intentKey)
        operation = try container.decode(String.self, forKey: .operation)
        targetId = try container.decodeIfPresent(UUID.self, forKey: .targetId)
        status = try container.decode(MvpIntentStatus.self, forKey: .status)
        reservedAt = try container.decode(MvpTimestamp.self, forKey: .reservedAt)
        expiresAt = try container.decode(MvpTimestamp.self, forKey: .expiresAt)
        terminalAt = try container.decode(OfxNullable<MvpTimestamp>.self, forKey: .terminalAt).value
    }
}

nonisolated struct OfxIntentResolution: Decodable, Equatable, Sendable {
    let status: MvpIntentStatus
    let intentKey: UUID
    let receipt: OfxImportReceipt?
    let terminalAt: MvpTimestamp?

    private enum CodingKeys: String, CodingKey {
        case status, intentKey, receipt, terminalAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(MvpIntentStatus.self, forKey: .status)
        intentKey = try container.decode(UUID.self, forKey: .intentKey)
        receipt = try container.decode(OfxNullable<OfxImportReceipt>.self, forKey: .receipt).value
        terminalAt = try container.decode(OfxNullable<MvpTimestamp>.self, forKey: .terminalAt).value
    }
}

nonisolated struct OfxImportReviewSession: Equatable, Sendable {
    let preview: OfxPreview
    let environmentID: String
    let sessionGeneration: Int?

    // The exact source text stays with its preview only in process memory.
    let sourceDocument: String
}

nonisolated struct OfxImportOperation: Equatable, Sendable {
    let idempotencyKey: UUID
    let accountId: UUID
    let environmentID: String
    let sessionGeneration: Int?

    // This body contains the source document. It intentionally has no Codable conformance
    // and is only retained in memory so reserve and confirm can replay identical terms.
    let frozenRequestBody: Data
}

nonisolated struct OfxImportIntent: Equatable, Sendable {
    let idempotencyKey: UUID
    let accountId: UUID
    let status: MvpIntentStatus
    let reservedAt: MvpTimestamp
    let expiresAt: MvpTimestamp
    let terminalAt: MvpTimestamp?
    let environmentID: String
    let sessionGeneration: Int?
}

nonisolated enum OfxImportRecoveryReason: Equatable, Sendable {
    case conflict
    case transportFailure
    case responseFailure
    case receiptUnavailable
    case closeNotTerminal
}

nonisolated enum OfxImportWriteStage: Equatable, Sendable {
    case reservation
    case confirmation
    case receiptLookup
    case close
}

nonisolated enum OfxImportState: Equatable, Sendable {
    case reviewing
    case reserving(idempotencyKey: UUID)
    case reserved(idempotencyKey: UUID)
    case confirming(idempotencyKey: UUID)
    case outcomeUnresolved(
        idempotencyKey: UUID,
        stage: OfxImportWriteStage,
        reason: OfxImportRecoveryReason
    )
    case committed(OfxImportReceipt)
    case closedNoEffect(idempotencyKey: UUID)
    case acknowledged(idempotencyKey: UUID)

    static func afterReservation(_ reservation: OfxIntentReservation) -> Self {
        switch reservation.status {
        case .reserved:
            return .reserved(idempotencyKey: reservation.intentKey)
        case .committed:
            return .outcomeUnresolved(
                idempotencyKey: reservation.intentKey,
                stage: .receiptLookup,
                reason: .receiptUnavailable
            )
        case .closedNoEffect:
            return .closedNoEffect(idempotencyKey: reservation.intentKey)
        }
    }

    static func afterWriteFailure(
        _ error: APIError,
        idempotencyKey: UUID,
        stage: OfxImportWriteStage
    ) -> Self {
        let reason: OfxImportRecoveryReason
        switch error {
        case .mvpConflict, .idempotencyConflict:
            reason = .conflict
        case .transport:
            reason = .transportFailure
        default:
            reason = .responseFailure
        }
        return .outcomeUnresolved(idempotencyKey: idempotencyKey, stage: stage, reason: reason)
    }

    static func afterReceiptLookup(
        _ receipt: OfxImportReceipt?,
        idempotencyKey: UUID
    ) -> Self {
        guard let receipt, receipt.id == idempotencyKey else {
            return .outcomeUnresolved(
                idempotencyKey: idempotencyKey,
                stage: .receiptLookup,
                reason: .receiptUnavailable
            )
        }
        return .committed(receipt)
    }

    static func afterClose(_ resolution: OfxIntentResolution) -> Self {
        switch resolution.status {
        case .closedNoEffect:
            return .closedNoEffect(idempotencyKey: resolution.intentKey)
        case .committed:
            return afterReceiptLookup(resolution.receipt, idempotencyKey: resolution.intentKey)
        case .reserved:
            return .outcomeUnresolved(
                idempotencyKey: resolution.intentKey,
                stage: .close,
                reason: .closeNotTerminal
            )
        }
    }
}

nonisolated enum OfxImportServiceError: Error, Equatable, Sendable {
    case accountMismatch
    case environmentMismatch
    case sessionChanged
    case receiptIdMismatch
    case intentKeyMismatch
    case intentOperationMismatch
    case intentNotReserved
    case acknowledgementRequiresTerminalIntent
    case receiptRequiredForAcknowledgement
}

nonisolated enum OfxImportModelError: Error, Equatable, Sendable {
    case invalidAmount
    case invalidRow
    case invalidPreviewItem
    case invalidPreview
    case invalidReceiptItem
    case invalidReceipt
}

private nonisolated struct OfxNullable<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try container.decodeNil() ? nil : container.decode(Value.self)
    }
}
