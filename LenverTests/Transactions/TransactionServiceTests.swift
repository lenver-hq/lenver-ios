import Foundation
import Testing
@testable import Lenver

struct TransactionServiceTests {
    private let accountId = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let clientMutationId = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    @Test(arguments: [0, -1])
    func requestRejectsNonPositiveMinorUnits(amountMinor: Int) {
        #expect(throws: TransactionRequest.ValidationError.nonPositiveAmount) {
            try makeRequest(amountMinor: amountMinor)
        }
    }

    @Test(arguments: ["brl", "BR", "BRL1", "ÉUR"])
    func requestRejectsInvalidCurrency(currency: String) {
        #expect(throws: TransactionRequest.ValidationError.invalidCurrency) {
            try makeRequest(currency: currency)
        }
    }

    @Test
    func requestAcceptsPositiveMinorUnitsAndUppercaseASCIICurrency() throws {
        let request = try makeRequest(amountMinor: 1, currency: "BRL")

        #expect(request.amountMinor == 1)
        #expect(request.currency == "BRL")
    }

    @Test
    func requestEncodesExactMinorStringAndMicrosecondTimestamp() throws {
        let request = try TransactionRequest(
            accountId: accountId, categoryId: nil, type: .expense, amountMinor: 922,
            currency: "BRL", description: nil,
            occurredAt: Date(timeIntervalSince1970: 0.123456), clientMutationId: clientMutationId
        )
        let data = try APIClient.freeze(request)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(body["amountMinor"] as? String == "922")
        #expect(body["occurredAt"] as? String == "1970-01-01T00:00:00.123456Z")
    }

    @Test
    func timestampDecoderRetainsTheOriginalMicroseconds() throws {
        let raw = "2026-12-02T15:04:05.123456Z"
        let timestamp = try JSONDecoder().decode(MvpTimestamp.self, from: JSONEncoder().encode(raw))

        #expect(timestamp.rawValue == raw)
    }

    @Test
    func transactionResponseAcceptsCanonicalStringsAndSafeLegacyNumbers() throws {
        let fields = #""id":"00000000-0000-4000-8000-000000000001","accountId":"00000000-0000-4000-8000-000000000002","categoryId":null,"type":"expense","currency":"BRL","description":null,"occurredAt":"2026-12-02T15:04:05.123456Z","createdAt":"2026-12-02T15:04:05.654321Z""#
        let stringAmount = try JSONDecoder().decode(
            TransactionResponse.self,
            from: Data("{\(fields),\"amountMinor\":\"2147483647\"}".utf8)
        )
        let legacyNumber = try JSONDecoder().decode(
            TransactionResponse.self,
            from: Data("{\(fields),\"amountMinor\":1250}".utf8)
        )

        #expect(stringAmount.amountMinor == 2_147_483_647)
        #expect(stringAmount.occurredAt.rawValue == "2026-12-02T15:04:05.123456Z")
        #expect(stringAmount.createdAt.rawValue == "2026-12-02T15:04:05.654321Z")
        #expect(legacyNumber.amountMinor == 1250)
    }

    @Test
    func transactionTypesExposeOnlyExpenseAndIncomeWireValues() {
        #expect(
            Set(TransactionType.allCases.map(\.rawValue))
                == Set(["expense", "income"])
        )
    }

    private func makeRequest(
        amountMinor: Int = 1,
        currency: String = "BRL"
    ) throws -> TransactionRequest {
        try TransactionRequest(
            accountId: accountId,
            categoryId: nil,
            type: .expense,
            amountMinor: amountMinor,
            currency: currency,
            description: nil,
            occurredAt: Date(timeIntervalSince1970: 0),
            clientMutationId: clientMutationId
        )
    }
}
