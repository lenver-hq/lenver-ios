import Foundation

nonisolated struct TransactionRequest: Encodable, Equatable, Sendable {
    enum ValidationError: Error, Equatable, Sendable {
        case nonPositiveAmount
        case invalidCurrency
    }

    let accountId: UUID
    let categoryId: UUID?
    let type: TransactionType
    let amountMinor: Int
    let currency: String
    let description: String?
    let occurredAt: Date
    let clientMutationId: UUID

    init(
        accountId: UUID,
        categoryId: UUID?,
        type: TransactionType,
        amountMinor: Int,
        currency: String,
        description: String?,
        occurredAt: Date,
        clientMutationId: UUID
    ) throws {
        guard amountMinor > 0 else {
            throw ValidationError.nonPositiveAmount
        }

        guard currency.utf8.count == 3,
              currency.utf8.allSatisfy({ (65...90).contains($0) }) else {
            throw ValidationError.invalidCurrency
        }

        self.accountId = accountId
        self.categoryId = categoryId
        self.type = type
        self.amountMinor = amountMinor
        self.currency = currency
        self.description = description
        self.occurredAt = occurredAt
        self.clientMutationId = clientMutationId
    }

    private enum CodingKeys: String, CodingKey {
        case accountId
        case categoryId
        case type
        case amountMinor
        case currency
        case description
        case occurredAt
        case clientMutationId
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accountId, forKey: .accountId)
        try container.encodeIfPresent(categoryId, forKey: .categoryId)
        try container.encode(type, forKey: .type)
        try container.encode(String(amountMinor), forKey: .amountMinor)
        try container.encode(currency, forKey: .currency)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encode(occurredAt, forKey: .occurredAt)
        try container.encode(clientMutationId, forKey: .clientMutationId)
    }
}
