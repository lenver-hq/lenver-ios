import Foundation

nonisolated struct TransactionResponse: Decodable, Equatable, Identifiable, Sendable {
    let id: UUID
    let accountId: UUID
    let categoryId: UUID?
    let type: TransactionType
    let amountMinor: Int
    let currency: String
    let description: String?
    let occurredAt: MvpTimestamp
    let createdAt: MvpTimestamp

    init(
        id: UUID, accountId: UUID, categoryId: UUID?, type: TransactionType,
        amountMinor: Int, currency: String, description: String?,
        occurredAt: MvpTimestamp, createdAt: MvpTimestamp
    ) {
        self.id = id
        self.accountId = accountId
        self.categoryId = categoryId
        self.type = type
        self.amountMinor = amountMinor
        self.currency = currency
        self.description = description
        self.occurredAt = occurredAt
        self.createdAt = createdAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        accountId = try container.decode(UUID.self, forKey: .accountId)
        categoryId = try container.decodeIfPresent(UUID.self, forKey: .categoryId)
        type = try container.decode(TransactionType.self, forKey: .type)
        currency = try container.decode(String.self, forKey: .currency)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        occurredAt = try container.decode(MvpTimestamp.self, forKey: .occurredAt)
        createdAt = try container.decode(MvpTimestamp.self, forKey: .createdAt)

        if let minor = try? container.decode(String.self, forKey: .amountMinor) {
            guard minor.range(of: #"^[1-9]\d*$"#, options: .regularExpression) != nil,
                  let exact = Int(minor), exact <= 2_147_483_647 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .amountMinor, in: container,
                    debugDescription: "Expected a positive amount within the transaction range."
                )
            }
            amountMinor = exact
        } else {
            let legacy = try container.decode(Int.self, forKey: .amountMinor)
            guard legacy > 0, legacy <= 2_147_483_647 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .amountMinor, in: container,
                    debugDescription: "Legacy numeric amounts must remain exactly representable."
                )
            }
            amountMinor = legacy
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, accountId, categoryId, type, amountMinor, currency, description, occurredAt, createdAt
    }
}
