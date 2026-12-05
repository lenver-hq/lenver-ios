import Foundation

nonisolated protocol TransactionCreating: Sendable {
    func createTransaction(
        _ request: TransactionRequest,
        idempotencyKey: UUID
    ) async throws -> TransactionResponse
}

nonisolated struct TransactionService: Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func createTransaction(
        _ request: TransactionRequest,
        idempotencyKey: UUID
    ) async throws -> TransactionResponse {
        let frozenBody = try APIClient.freeze(request)
        let headers = ["Idempotency-Key": idempotencyKey.uuidString]
        let expectedGeneration = await apiClient.currentGeneration()

        let reservation: LegacyTransactionReservationResponse = try await apiClient.post(
            path: "/transactions/reserve",
            frozenBody: frozenBody,
            headers: headers,
            expectedStatusCode: 200,
            expectedGeneration: expectedGeneration
        )

        guard reservation.intent.status != .closedNoEffect else {
            throw APIError.mvpConflict(code: "INTENT_CLOSED_NO_EFFECT")
        }

        return try await apiClient.post(
            path: "/transactions",
            frozenBody: frozenBody,
            headers: headers,
            expectedStatusCode: 201,
            expectedGeneration: expectedGeneration
        )
    }
}

extension TransactionService: TransactionCreating {}

private nonisolated struct LegacyTransactionReservationResponse: Decodable, Sendable {
    let intent: Intent

    struct Intent: Decodable, Sendable {
        let status: MvpIntentStatus
    }
}
