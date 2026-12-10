import Foundation

nonisolated struct MvpCheckInput: Encodable, Sendable {
    let accountId: UUID
    let observedMinor: String
    let referenceAt: Date
}

nonisolated struct MvpCheckPreview: Decodable, Sendable {
    let accountId: UUID
    let observedMinor: String
    let referenceAt: String
    let revision: String
    let calculatedMinor: String
    let differenceMinor: String
}

nonisolated struct MvpCheckConfirmation: Encodable, Sendable {
    let accountId: UUID
    let observedMinor: String
    let referenceAt: String
    let expectedRevision: String

    init(preview: MvpCheckPreview) {
        accountId = preview.accountId
        observedMinor = preview.observedMinor
        referenceAt = preview.referenceAt
        expectedRevision = preview.revision
    }
}

nonisolated struct MvpCheckReceipt: Decodable, Sendable {
    let id: UUID
    let accountId: UUID
    let observedMinor: String
    let referenceAt: MvpTimestamp
    let referenceInstant: String
    let authorId: UUID?
    let createdAt: MvpTimestamp?
    let originalCalculatedMinor: String
    let originalDifferenceMinor: String

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        accountId = try fields.decode(UUID.self, forKey: .accountId)
        observedMinor = try fields.decode(String.self, forKey: .observedMinor)
        let exactReferenceAt = try fields.decode(MvpTimestamp.self, forKey: .referenceAt)
        referenceAt = exactReferenceAt
        referenceInstant = exactReferenceAt.rawValue
        authorId = try fields.decodeIfPresent(UUID.self, forKey: .authorId)
        createdAt = try fields.decodeIfPresent(MvpTimestamp.self, forKey: .createdAt)
        originalCalculatedMinor = try fields.decode(String.self, forKey: .originalCalculatedMinor)
        originalDifferenceMinor = try fields.decode(String.self, forKey: .originalDifferenceMinor)
    }

    private enum CodingKeys: String, CodingKey {
        case id, accountId, observedMinor, referenceAt, authorId, createdAt, originalCalculatedMinor, originalDifferenceMinor
    }
}

nonisolated struct MvpCheckEntry: Decodable, Identifiable, Sendable {
    enum Status: String, Decodable, Sendable {
        case open, coincident, resolved, unavailable, reopened
        case partiallyExplained = "partially_explained"
        case afterNumericalMatch = "after_numerical_match"

        var title: String {
            switch self {
            case .unavailable: String(localized: "Recálculo indisponível")
            case .open: String(localized: "Divergência em aberto")
            case .coincident: String(localized: "Valores coincidentes no corte")
            case .partiallyExplained: String(localized: "Divergência parcialmente explicada")
            case .resolved: String(localized: "Resolvida por lançamentos identificados")
            case .reopened: String(localized: "Divergência reaberta")
            case .afterNumericalMatch: String(localized: "Divergência após coincidência numérica")
            }
        }

    }

    let receipt: MvpCheckReceipt
    let calculatedAtReferenceMinor: String?
    let remainingDifferenceMinor: String?
    let status: Status
    let supersededBy: UUID?
    let replacesCheckId: UUID?
    let replacesReason: String?
    let supersededReason: String?
    let hasAttributions: Bool
    var id: UUID { receipt.id }
    var isInverted: Bool {
        guard let remainingDifferenceMinor, remainingDifferenceMinor != "0",
              receipt.originalDifferenceMinor != "0" else { return false }
        return remainingDifferenceMinor.hasPrefix("-") != receipt.originalDifferenceMinor.hasPrefix("-")
    }

    var canRecover: Bool {
        supersededBy == nil && (status == .open || status == .partiallyExplained
            || status == .reopened || status == .afterNumericalMatch
            || (status == .coincident && receipt.originalDifferenceMinor != "0"))
    }

    init(from decoder: any Decoder) throws {
        receipt = try MvpCheckReceipt(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        calculatedAtReferenceMinor = try fields.decodeIfPresent(String.self, forKey: .calculatedAtReferenceMinor)
        remainingDifferenceMinor = try fields.decodeIfPresent(String.self, forKey: .remainingDifferenceMinor)
        supersededBy = try fields.decodeIfPresent(UUID.self, forKey: .supersededBy)
        replacesCheckId = try fields.decodeIfPresent(UUID.self, forKey: .replacesCheckId)
        let legacyReason = try fields.decodeIfPresent(String.self, forKey: .replacementReason)
        replacesReason = try fields.decodeIfPresent(String.self, forKey: .replacesReason)
            ?? (replacesCheckId != nil && supersededBy == nil ? legacyReason : nil)
        supersededReason = try fields.decodeIfPresent(String.self, forKey: .supersededReason)
            ?? (supersededBy != nil ? legacyReason : nil)
        hasAttributions = try fields.decodeIfPresent(Bool.self, forKey: .hasAttributions) ?? false
        status = try fields.decodeIfPresent(Status.self, forKey: .resolutionStatus)
            ?? fields.decode(Status.self, forKey: .status)
    }

    private enum CodingKeys: String, CodingKey {
        case calculatedAtReferenceMinor, remainingDifferenceMinor, status, resolutionStatus
        case supersededBy, replacesCheckId, replacementReason, replacesReason, supersededReason, hasAttributions
    }
}

nonisolated struct MvpAttributionRecord: Decodable, Identifiable, Sendable {
    struct Decision: Decodable, Identifiable, Sendable {
        enum Action: String, Decodable, Sendable {
            case withdraw = "withdraw_attribution"
            case restore = "restore_attribution"
        }

        let id: UUID
        let action: Action
        let authorId: UUID
        let reason: String
        let evidence: String?
        let createdAt: MvpTimestamp
    }

    let id: UUID
    let transactionId: UUID
    let evidence: String
    let authorId: UUID
    let createdAt: MvpTimestamp
    let decisions: [Decision]
}

nonisolated struct MvpChecksPage: Decodable, Sendable {
    let summary: MvpAccountSummary
    let entries: [MvpCheckEntry]
    let nextAfter: UUID?
}

nonisolated struct MvpCheckRecord: Decodable, Sendable {
    let summary: MvpAccountSummary
    let entry: MvpCheckEntry
}
