import Foundation

nonisolated struct MvpTimestamp: Decodable, Equatable, Sendable {
    let rawValue: String
    let date: Date

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        try self.init(container.decode(String.self), codingPath: decoder.codingPath)
    }

    init(_ rawValue: String, codingPath: [any CodingKey] = []) throws {
        guard rawValue.range(
            of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$"#,
            options: .regularExpression
        ) != nil, let date = Self.parse(rawValue) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: codingPath,
                debugDescription: "Expected an RFC 3339 timestamp with at most six fractional digits."
                )
            )
        }
        self.rawValue = rawValue
        self.date = date
    }

    init(date: Date) {
        let totalMicroseconds = Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
        let normalized = Date(timeIntervalSince1970: Double(totalMicroseconds) / 1_000_000)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let timestamp = formatter.string(from: normalized)
        let seconds = Int64(floor(normalized.timeIntervalSince1970))
        let fraction = totalMicroseconds - seconds * 1_000_000
        rawValue = "\(timestamp.dropLast()).\(String(format: "%06lld", fraction))Z"
        self.date = normalized
    }

    private static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let wholeSeconds = ISO8601DateFormatter()
        wholeSeconds.formatOptions = [.withInternetDateTime]
        return wholeSeconds.date(from: value)
    }
}

nonisolated struct MvpAccountSummary: Decodable, Sendable {
    enum Status: String, Decodable, Sendable {
        case noAccount = "no_account"
        case baseRequired = "base_required"
        case unavailable, available
    }

    struct Account: Decodable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let createdAt: MvpTimestamp?
    }

    struct Base: Decodable, Sendable {
        let baseMinor: String
        let coverageStart: MvpTimestamp
        let referenceZone: String
    }

    let principalId: UUID
    let account: Account?
    let legacyAccounts: [Account]
    let status: Status
    let base: Base?
    let balanceMinor: String?
    let baseSuspended: Bool?
    let revision: String?
    let legacyAdoptionAvailable: Bool?
    let asOf: MvpTimestamp
}

nonisolated struct MvpOpening: Codable, Sendable {
    let baseMinor: String
    let coverageStart: Date
    let referenceZone: String
    let accountId: UUID?

    init(baseMinor: String, coverageStart: Date, referenceZone: String, accountId: UUID? = nil) {
        self.baseMinor = baseMinor
        self.coverageStart = coverageStart
        self.referenceZone = referenceZone
        self.accountId = accountId
    }
}

nonisolated struct MvpHistoryPage: Decodable, Sendable {
    let summary: MvpAccountSummary
    let entries: [MvpHistoryEntry]
    let nextCursor: String?
}

nonisolated struct MvpHistoryFilters: Sendable, Equatable {
    let search: String?
    let startDate: String?
    let endDate: String?
    let type: String?

    init(search: String? = nil, startDate: String? = nil, endDate: String? = nil, type: String? = nil) {
        self.search = search
        self.startDate = startDate
        self.endDate = endDate
        self.type = type
    }
}

nonisolated struct MvpHistoryEntry: Decodable, Identifiable, Sendable {
    enum Coverage: String, Decodable, Sendable {
        case covered
        case beforeBase = "before_base"
        case afterCut = "after_cut"
        case noBase = "no_base"
    }

    let id: UUID
    let type: TransactionType
    let amountMinor: String
    let description: String?
    let occurredAt: MvpTimestamp?
    let occurrenceDay: String?
    let occurrenceZone: String?
    let auditAction: String?
    let coverage: Coverage
    let createdAt: MvpTimestamp

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        type = try container.decode(TransactionType.self, forKey: .type)
        amountMinor = try container.decode(String.self, forKey: .amountMinor)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        occurredAt = try container.decodeIfPresent(MvpTimestamp.self, forKey: .occurredAt)
        occurrenceDay = try container.decodeIfPresent(String.self, forKey: .occurrenceDay)
        occurrenceZone = try container.decodeIfPresent(String.self, forKey: .occurrenceZone)
        auditAction = try container.decodeIfPresent(String.self, forKey: .auditAction)
        coverage = try container.decode(Coverage.self, forKey: .coverage)
        createdAt = try container.decode(MvpTimestamp.self, forKey: .createdAt)

        let hasCivilDay = occurrenceDay != nil
        guard hasCivilDay != (occurredAt != nil),
              hasCivilDay == (occurrenceZone != nil),
              !hasCivilDay || occurrenceZone.flatMap({ TimeZone(identifier: $0) }) != nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .occurredAt, in: container,
                debugDescription: "A movement must preserve either its exact instant or its IANA civil-day interval."
            )
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, amountMinor, description, occurredAt, occurrenceDay, occurrenceZone, auditAction, coverage, createdAt
    }
}

nonisolated struct MvpTransactionReceipt: Decodable, Sendable {
    let id: UUID
    let accountId: UUID
    let type: TransactionType
    let amountMinor: String
    let currency: String
    let description: String?
    let occurredAt: MvpTimestamp
    let createdAt: MvpTimestamp

    var transaction: TransactionResponse? {
        guard let amount = Int(amountMinor), amount > 0 else { return nil }
        return TransactionResponse(
            id: id, accountId: accountId, categoryId: nil, type: type,
            amountMinor: amount, currency: currency, description: description,
            occurredAt: occurredAt, createdAt: createdAt
        )
    }
}

nonisolated struct MvpTransactionPayload: Encodable, Sendable {
    let request: TransactionRequest
    let expectedRevision: String

    func encode(to encoder: any Encoder) throws {
        try request.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(expectedRevision, forKey: .expectedRevision)
    }

    private enum CodingKeys: String, CodingKey {
        case expectedRevision
    }
}

nonisolated struct MvpAuditAuthorizationResponse: Decodable, Sendable {
    let proofId: UUID
}

nonisolated struct MvpAccountService: Sendable {
    let apiClient: APIClient
    var environmentID: String { apiClient.environmentID }

    func pendingIntents(generation: Int) async throws -> [MvpServerIntent] {
        let result: MvpPendingIntents = try await apiClient.get(
            path: "/mvp/intents/pending", expectedGeneration: generation
        )
        return result.intents
    }

    func reserve(_ intent: MvpIntent, generation: Int,
                 canSend: @escaping @MainActor @Sendable () -> Bool) async throws -> MvpIntentStatus {
        let result: MvpIntentReservationResponse = try await apiClient.post(
            path: intent.operation.rawValue + "/reserve", frozenBody: intent.body,
            headers: ["Idempotency-Key": intent.key.uuidString], expectedStatusCode: 200,
            expectedGeneration: generation, canSend: canSend
        )
        return result.intent.status
    }

    func close(_ intent: MvpIntent, generation: Int,
               canSend: @escaping @MainActor @Sendable () -> Bool) async throws -> MvpIntentResolution {
        try await apiClient.post(
            path: "/mvp/intents/close", frozenBody: try APIClient.freeze(MvpIntentConfirmation()),
            headers: ["Idempotency-Key": intent.key.uuidString], expectedStatusCode: 200,
            expectedGeneration: generation, canSend: canSend
        )
    }

    func acknowledge(_ intent: MvpIntent, generation: Int,
                     canSend: @escaping @MainActor @Sendable () -> Bool) async throws {
        let _: MvpIntentAcknowledgement = try await apiClient.post(
            path: "/mvp/intents/acknowledge", frozenBody: try APIClient.freeze(MvpIntentConfirmation()),
            headers: ["Idempotency-Key": intent.key.uuidString], expectedStatusCode: 200,
            expectedGeneration: generation, canSend: canSend
        )
    }

    func read(generation: Int, accountID: UUID? = nil) async throws -> MvpAccountSummary {
        let path = accountID.map { "/mvp/account/\($0.uuidString)" } ?? "/mvp/account"
        return try await apiClient.get(path: path, expectedGeneration: generation)
    }

    func preview(_ opening: MvpOpening, generation: Int) async throws -> MvpOpening {
        try await apiClient.post(
            path: "/mvp/account-previews", body: opening, headers: [:],
            expectedStatusCode: 200, expectedGeneration: generation
        )
    }

    func history(
        accountID: UUID,
        cursor: String? = nil,
        filters: MvpHistoryFilters = MvpHistoryFilters(),
        generation: Int
    ) async throws -> MvpHistoryPage {
        var queryItems: [URLQueryItem] = []
        if let cursor { queryItems.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let search = filters.search { queryItems.append(URLQueryItem(name: "search", value: search)) }
        if let startDate = filters.startDate { queryItems.append(URLQueryItem(name: "startDate", value: startDate)) }
        if let endDate = filters.endDate { queryItems.append(URLQueryItem(name: "endDate", value: endDate)) }
        if let type = filters.type { queryItems.append(URLQueryItem(name: "type", value: type)) }
        return try await apiClient.get(
            path: "/mvp/account/\(accountID.uuidString)/history",
            expectedGeneration: generation,
            queryItems: queryItems
        )
    }

    func previewCheck(_ input: MvpCheckInput, generation: Int) async throws -> MvpCheckPreview {
        try await apiClient.post(
            path: "/mvp/check-previews", body: input, headers: [:],
            expectedStatusCode: 200, expectedGeneration: generation
        )
    }

    func checks(accountID: UUID, pendingOnly: Bool, after: UUID?, revision: String?, generation: Int) async throws -> MvpChecksPage {
        var query = [URLQueryItem(name: "view", value: pendingOnly ? "pending" : "all")]
        if let after, let revision {
            query.append(URLQueryItem(name: "after", value: after.uuidString))
            query.append(URLQueryItem(name: "revision", value: revision))
        }
        return try await apiClient.get(
            path: "/mvp/account/\(accountID.uuidString)/checks", expectedGeneration: generation, queryItems: query
        )
    }

    func check(accountID: UUID, checkID: UUID, revision: String, generation: Int) async throws -> MvpCheckRecord {
        try await apiClient.get(
            path: "/mvp/account/\(accountID.uuidString)/checks/\(checkID.uuidString)",
            expectedGeneration: generation,
            queryItems: [URLQueryItem(name: "revision", value: revision)]
        )
    }

    func previewRecovery(_ request: MvpRecoveryPreviewRequest, generation: Int) async throws -> MvpRecoveryPreview {
        try await apiClient.post(
            path: "/mvp/recovery-previews", body: request, headers: [:],
            expectedStatusCode: 200, expectedGeneration: generation
        )
    }

    func attributions(accountID: UUID, checkID: UUID, generation: Int) async throws -> [MvpAttributionRecord] {
        try await apiClient.get(
            path: "/mvp/account/\(accountID.uuidString)/checks/\(checkID.uuidString)/attributions",
            expectedGeneration: generation
        )
    }

    func previewAudit(_ input: MvpAuditInput, generation: Int) async throws -> MvpAuditPreview {
        try await apiClient.post(path: "/mvp/audit-previews", body: input, headers: [:],
                                 expectedStatusCode: 200, expectedGeneration: generation)
    }

    func baseVersions(accountID: UUID, generation: Int) async throws -> [MvpBaseVersion] {
        try await apiClient.get(path: "/mvp/account/\(accountID.uuidString)/base-versions",
                                expectedGeneration: generation)
    }

    func movementVersions(accountID: UUID, movementID: UUID, generation: Int) async throws -> [MvpMovementVersion] {
        try await apiClient.get(path: "/mvp/account/\(accountID.uuidString)/history/\(movementID.uuidString)/versions",
                                expectedGeneration: generation)
    }

    func issueAuditProof<Request: Encodable & Sendable>(
        _ request: Request, key: UUID, generation: Int,
        canSend: @escaping @MainActor @Sendable () -> Bool
    ) async throws -> UUID {
        let result: MvpAuditAuthorizationResponse = try await apiClient.post(
            path: "/mvp/audit-authorizations", frozenBody: APIClient.freeze(request),
            headers: ["Idempotency-Key": key.uuidString], expectedStatusCode: 200,
            expectedGeneration: generation, canSend: canSend
        )
        return result.proofId
    }

    func lookupReceipt<Response: Decodable & Sendable>(
        _ intent: MvpIntent, generation: Int, canSend: @escaping @MainActor @Sendable () -> Bool
    ) async throws -> Response? {
        let result: MvpReceiptOutcome<Response> = try await apiClient.post(
            path: intent.operation.rawValue + "/receipt", frozenBody: intent.body,
            headers: ["Idempotency-Key": intent.key.uuidString], expectedStatusCode: 200,
            expectedGeneration: generation, canSend: canSend
        )
        return result.receipt
    }

    func send<Response: Decodable & Sendable>(
        _ intent: MvpIntent, generation: Int, proofID: UUID? = nil,
        canSend: @escaping @MainActor @Sendable () -> Bool
    ) async throws -> Response {
        switch try await reserve(intent, generation: generation, canSend: canSend) {
        case .committed:
            guard let receipt: Response = try await lookupReceipt(
                intent, generation: generation, canSend: canSend
            ) else { throw APIError.invalidResponse }
            return receipt
        case .closedNoEffect:
            throw APIError.mvpConflict(code: "INTENT_CLOSED_NO_EFFECT")
        case .reserved:
            break
        }
        var headers = ["Idempotency-Key": intent.key.uuidString]
        if let proofID { headers["Contextual-Proof"] = proofID.uuidString }
        return try await apiClient.post(
            path: intent.operation.rawValue, frozenBody: intent.body,
            headers: headers,
            expectedStatusCode: 201, expectedGeneration: generation, canSend: canSend, retryAfterUnauthorized: false
        )
    }
}

private nonisolated struct MvpPendingIntents: Decodable, Sendable {
    let intents: [MvpServerIntent]
}

private nonisolated struct MvpIntentReservationResponse: Decodable, Sendable {
    let intent: Intent

    struct Intent: Decodable, Sendable {
        let status: MvpIntentStatus
    }
}

nonisolated struct MvpIntentResolution: Decodable, Sendable {
    let status: MvpIntentStatus
}

private nonisolated struct MvpIntentConfirmation: Encodable, Sendable {
    let confirmed = true
}

private nonisolated struct MvpIntentAcknowledgement: Decodable, Sendable {
    let acknowledged: Bool
}

private nonisolated struct MvpReceiptOutcome<Response: Decodable & Sendable>: Decodable, Sendable {
    let receipt: Response?
}
