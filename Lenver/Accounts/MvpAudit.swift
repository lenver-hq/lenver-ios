import Foundation

nonisolated struct MvpAuditInput: Codable, Sendable {
    enum Action: String, Codable, Sendable {
        case correct, invalidate
        case replaceCheck = "replace_check"
        case suspendBase = "suspend_base"
        case correctBase = "correct_base"
        case refineOccurrence = "refine_occurrence"
        case withdrawAttribution = "withdraw_attribution"
        case restoreAttribution = "restore_attribution"

        var needsContextualProof: Bool { self != .refineOccurrence && !concernsAttribution }

        var concernsBase: Bool { self == .suspendBase || self == .correctBase }
        var concernsAttribution: Bool { self == .withdrawAttribution || self == .restoreAttribution }

        var title: String {
            switch self {
            case .correct: String(localized: "Corrigir lançamento")
            case .invalidate: String(localized: "Invalidar lançamento")
            case .replaceCheck: String(localized: "Substituir conferência")
            case .suspendBase: String(localized: "Suspender saldo e conferências")
            case .correctBase: String(localized: "Corrigir base inicial")
            case .refineOccurrence: String(localized: "Informar horário do lançamento")
            case .withdrawAttribution: String(localized: "Retirar atribuição")
            case .restoreAttribution: String(localized: "Restaurar atribuição")
            }
        }
    }

    let accountId: UUID
    let targetId: UUID
    let action: Action
    let reason: String
    var amountMinor: String?
    var description: String?
    var occurredAt: String?
    var observedMinor: String?
    var referenceAt: String?
    var baseMinor: String?
    var coverageStart: String?
    var evidence: String?
}

nonisolated struct MvpAuditPreview: Decodable, Sendable {
    struct Impact: Decodable, Identifiable, Sendable {
        let id: UUID
        let referenceAt: MvpTimestamp
        let originalDifferenceMinor: String
        let beforeMinor: String?
        let afterMinor: String?
    }

    struct CoverageChange: Decodable, Identifiable, Sendable {
        let id: UUID
        let description: String?
        let occurrenceDay: String?
        let occurredAt: MvpTimestamp?
        let before: String
        let after: String
    }

    let accountId: UUID
    let targetId: UUID
    let revision: String
    let balanceMinor: String?
    let projectedBalanceMinor: String?
    let checks: [Impact]
    let previewToken: String?
    let previousBaseMinor: String?
    let previousCoverageStart: MvpTimestamp?
    let proposedBaseMinor: String?
    let proposedCoverageStart: MvpTimestamp?
    let coverageChanges: [CoverageChange]?
}

nonisolated struct MvpAuditConfirmation: Encodable, Sendable {
    let input: MvpAuditInput
    let preview: MvpAuditPreview

    func encode(to encoder: any Encoder) throws {
        try input.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(preview.revision, forKey: .expectedRevision)
        try fields.encodeIfPresent(preview.previewToken, forKey: .previewToken)
        try fields.encode(true, forKey: .confirmed)
    }

    private enum CodingKeys: String, CodingKey {
        case expectedRevision, previewToken, confirmed
    }
}

nonisolated enum MvpAuditCredential: Encodable, Sendable {
    case password(String)
    case apple(AppleAuthorizationResult)

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .password(password):
            try fields.encode(password, forKey: .password)
        case let .apple(proof):
            try fields.encode(
                AppleAuthenticationRequest(identityToken: proof.identityToken,
                                           authorizationCode: proof.authorizationCode, nonce: proof.nonce),
                forKey: .apple
            )
        }
    }

    private enum CodingKeys: String, CodingKey { case password, apple }
}

nonisolated struct MvpAuditAuthorizationRequest: Encodable, Sendable {
    let confirmation: MvpAuditConfirmation
    let credential: MvpAuditCredential

    func encode(to encoder: any Encoder) throws {
        try confirmation.encode(to: encoder)
        try credential.encode(to: encoder)
    }
}

nonisolated struct MvpAuditReceipt: Decodable, Sendable {
    let id: UUID
    let accountId: UUID
    let authorId: UUID
    let action: MvpAuditInput.Action
    let reason: String
    let createdAt: MvpTimestamp
    let revision: String
    let transactionId: UUID?
    let replacesCheckId: UUID?
    let recoveryId: UUID?

    func matches(_ input: MvpAuditInput, expectedRevision: String) -> Bool {
        guard let previous = Int64(expectedRevision), previous < Int64.max else { return false }
        let targetMatches: Bool
        switch input.action {
        case .correct, .invalidate, .refineOccurrence:
            targetMatches = transactionId == input.targetId && replacesCheckId == nil && recoveryId == nil
        case .replaceCheck:
            targetMatches = replacesCheckId == input.targetId && transactionId == nil && recoveryId == nil
        case .withdrawAttribution, .restoreAttribution:
            targetMatches = recoveryId == input.targetId && transactionId == nil && replacesCheckId == nil
        case .suspendBase, .correctBase:
            targetMatches = input.targetId == input.accountId && transactionId == nil
                && replacesCheckId == nil && recoveryId == nil
        }
        return targetMatches && action == input.action && reason == input.reason
            && revision == String(previous + 1)
    }
}

nonisolated struct MvpAuditIntentTerms: Decodable, Sendable {
    let input: MvpAuditInput
    let expectedRevision: String
    let previewToken: String?

    init(from decoder: any Decoder) throws {
        input = try MvpAuditInput(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        expectedRevision = try fields.decode(String.self, forKey: .expectedRevision)
        previewToken = try fields.decodeIfPresent(String.self, forKey: .previewToken)
    }

    private enum CodingKeys: String, CodingKey { case expectedRevision, previewToken }
}

nonisolated struct MvpAuditResumeConfirmation: Encodable, Sendable {
    let input: MvpAuditInput
    let expectedRevision: String
    let previewToken: String

    func encode(to encoder: any Encoder) throws {
        try input.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(expectedRevision, forKey: .expectedRevision)
        try fields.encode(previewToken, forKey: .previewToken)
        try fields.encode(true, forKey: .confirmed)
    }

    private enum CodingKeys: String, CodingKey { case expectedRevision, previewToken, confirmed }
}

nonisolated struct MvpAuditResumeAuthorizationRequest: Encodable, Sendable {
    let confirmation: MvpAuditResumeConfirmation
    let credential: MvpAuditCredential

    func encode(to encoder: any Encoder) throws {
        try confirmation.encode(to: encoder)
        try credential.encode(to: encoder)
    }
}

nonisolated struct MvpMovementVersion: Decodable, Identifiable, Sendable {
    let id: UUID
    let action: String
    let authorId: UUID
    let reason: String?
    let amountMinor: String
    let description: String?
    let occurredAt: MvpTimestamp?
    let occurrenceDay: String?
    let createdAt: MvpTimestamp

    var title: String {
        switch action {
        case "correct": String(localized: "Correção")
        case "refine_occurrence": String(localized: "Hora registrada")
        case "invalidate": String(localized: "Invalidação")
        default: String(localized: "Registro original")
        }
    }
}
