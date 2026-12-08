import Foundation
import Synchronization
import Testing
@testable import Lenver

@Suite(.serialized)
struct APIClientTests {
    private let baseURL = URL(string: "https://unit.test/api")!
    private let accountId = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let categoryId = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    private let clientMutationId = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let transactionId = UUID(uuidString: "6aef7ec3-58fb-4ac7-8ff2-920e90ce0b4c")!
    private let idempotencyKey = UUID(uuidString: "c58adfa4-c6e0-47d9-9a37-90b07c65fcf8")!

    @Test
    func successfulRequestEncodesAndDecodesVerifiedContract() async throws {
        let capturedRequests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(
            for: baseURL,
            reservationHandler: { request in
                capturedRequests.withLock { $0.append(request) }
                return .response(
                    try httpResponse(for: request, statusCode: 200),
                    Data(#"{"intent":{"status":"reserved"}}"#.utf8)
                )
            }
        ) { request in
            capturedRequests.withLock { $0.append(request) }
            return .response(
                try httpResponse(for: request, statusCode: 201),
                successResponseData(
                    categoryId: categoryId,
                    description: "Salary"
                )
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let response = try await makeService().createTransaction(
            makeRequest(categoryId: categoryId, description: "Salary"),
            idempotencyKey: idempotencyKey
        )

        let requests = capturedRequests.withLock { $0 }
        #expect(requests.count == 2)
        let reservationRequest = requests[0]
        let capturedRequest = requests[1]
        #expect(reservationRequest.url == URL(string: "https://unit.test/api/transactions/reserve"))
        #expect(reservationRequest.value(forHTTPHeaderField: "Idempotency-Key") == idempotencyKey.uuidString)
        #expect(reservationRequest.httpBody == capturedRequest.httpBody)
        let body = try #require(capturedRequest.httpBody)
        let json = try #require(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )

        #expect(capturedRequest.httpMethod == "POST")
        #expect(capturedRequest.url == URL(string: "https://unit.test/api/transactions"))
        #expect(capturedRequest.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(capturedRequest.value(forHTTPHeaderField: "Idempotency-Key") == idempotencyKey.uuidString)
        #expect(
            Set(json.keys) == Set([
                "accountId",
                "categoryId",
                "type",
                "amountMinor",
                "currency",
                "description",
                "occurredAt",
                "clientMutationId",
            ])
        )
        #expect(json["accountId"] as? String == accountId.uuidString)
        #expect(json["categoryId"] as? String == categoryId.uuidString)
        #expect(json["type"] as? String == "income")
        #expect(json["amountMinor"] as? String == "15000")
        #expect(json["currency"] as? String == "BRL")
        #expect(json["description"] as? String == "Salary")
        #expect(json["occurredAt"] as? String == "2026-07-30T18:00:00.000000Z")
        #expect(json["clientMutationId"] as? String == clientMutationId.uuidString)

        #expect(response.id == transactionId)
        #expect(response.accountId == accountId)
        #expect(response.categoryId == categoryId)
        #expect(response.type == .income)
        #expect(response.amountMinor == 15_000)
        #expect(response.currency == "BRL")
        #expect(response.description == "Salary")
        #expect(response.occurredAt.date == date("2026-07-30T18:00:00.000Z"))
        #expect(response.createdAt.date == date("2026-07-30T18:00:01.421Z"))
    }

    @Test
    func expenseRequestEncodesAndDecodesUpdatedContract() async throws {
        let capturedRequests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(for: baseURL) { request in
            capturedRequests.withLock { $0.append(request) }
            return .response(
                try httpResponse(for: request, statusCode: 201),
                successResponseData(type: .expense)
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let response = try await makeService().createTransaction(
            makeRequest(type: .expense),
            idempotencyKey: idempotencyKey
        )

        let request = try #require(capturedRequests.withLock { $0.first })
        let body = try #require(request.httpBody)
        let json = try #require(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )

        #expect(json["type"] as? String == "expense")
        #expect(response.type == .expense)
    }

    @Test
    func callerDirectedReplayKeepsHeaderAndPayloadStable() async throws {
        let capturedRequests = Mutex<[URLRequest]>([])
        URLProtocolStub.install(for: baseURL) { request in
            capturedRequests.withLock { $0.append(request) }
            return .response(
                try httpResponse(for: request, statusCode: 201),
                successResponseData()
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = makeService()
        let request = try makeRequest(categoryId: nil, description: nil)

        let initial = try await service.createTransaction(
            request,
            idempotencyKey: idempotencyKey
        )
        let replay = try await service.createTransaction(
            request,
            idempotencyKey: idempotencyKey
        )

        let requests = capturedRequests.withLock { $0 }
        #expect(requests.count == 2)
        #expect(requests[0].value(forHTTPHeaderField: "Idempotency-Key") == idempotencyKey.uuidString)
        #expect(requests[1].value(forHTTPHeaderField: "Idempotency-Key") == idempotencyKey.uuidString)
        #expect(requests[0].httpBody == requests[1].httpBody)
        #expect(initial.id == replay.id)

        let body = try #require(requests[0].httpBody)
        let json = try #require(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        #expect(json["categoryId"] == nil)
        #expect(json["description"] == nil)
    }

    @Test
    func responseDecodingAcceptsRFC3339WithoutFractionalSeconds() async throws {
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                try httpResponse(for: request, statusCode: 201),
                successResponseData(
                    occurredAt: "2026-07-30T18:00:00Z",
                    createdAt: "2026-07-30T18:00:01Z"
                )
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        let response = try await makeService().createTransaction(
            makeRequest(),
            idempotencyKey: idempotencyKey
        )

        #expect(response.occurredAt.date == date("2026-07-30T18:00:00Z"))
        #expect(response.createdAt.date == date("2026-07-30T18:00:01Z"))
    }

    @Test
    func backendValidationArrayMapsToBadRequest() async throws {
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                try httpResponse(for: request, statusCode: 400),
                Data(
                    """
                    {
                      "statusCode": 400,
                      "message": ["clientMutationId must be a UUID"],
                      "error": "Bad Request"
                    }
                    """.utf8
                )
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(
            .badRequest(messages: ["clientMutationId must be a UUID"])
        ) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func backendValidationStringMapsToBadRequest() async throws {
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                try httpResponse(for: request, statusCode: 400),
                Data(
                    """
                    {
                      "statusCode": 400,
                      "message": "Idempotency key required",
                      "error": "Bad Request"
                    }
                    """.utf8
                )
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(
            .badRequest(messages: ["Idempotency key required"])
        ) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func tooManyRequestsIncludesRetryAfterSeconds() async {
        URLProtocolStub.install(for: baseURL) { request in
            .response(try httpResponse(for: request, statusCode: 429, headers: ["Retry-After": "15"]), Data())
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(.rateLimited(retryAfter: 15)) {
            try await makeService().createTransaction(makeRequest(), idempotencyKey: idempotencyKey)
        }
    }

    @Test
    func retryAfterAcceptsHTTPDateAndRoundsUp() {
        let now = ISO8601DateFormatter().date(from: "2026-11-27T10:00:00Z")!
        #expect(APIClient.retryAfterSeconds("Fri, 27 Nov 2026 10:00:00 GMT", now: now) == 0)
        #expect(APIClient.retryAfterSeconds("Fri, 27 Nov 2026 10:00:01 GMT", now: now) == 1)
        #expect(APIClient.retryAfterSeconds("not a date", now: now) == nil)
    }

    @Test
    func idempotencyConflictMapsToFocusedError() async throws {
        let message = "Idempotency key was already used with a different request"
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                try httpResponse(for: request, statusCode: 409),
                Data(
                    """
                    {
                      "statusCode": 409,
                      "message": "\(message)",
                      "error": "Conflict"
                    }
                    """.utf8
                )
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(.idempotencyConflict(message: message)) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func failedReservationPreventsLegacyWrite() async throws {
        let writeAttempted = Mutex(false)
        URLProtocolStub.install(
            for: baseURL,
            reservationHandler: { request in
                .response(
                    try httpResponse(for: request, statusCode: 503),
                    Data(
                        #"{"statusCode":503,"message":"Service unavailable","error":"Service Unavailable"}"#.utf8
                    )
                )
            }
        ) { _ in
            writeAttempted.withLock { $0 = true }
            return .pending
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(
            .server(statusCode: 503, message: "Service unavailable")
        ) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }

        #expect(writeAttempted.withLock { $0 } == false)
    }

    @Test
    func closedReservationPreventsLegacyWrite() async throws {
        let writeAttempted = Mutex(false)
        URLProtocolStub.install(
            for: baseURL,
            reservationHandler: { request in
                .response(
                    try httpResponse(for: request, statusCode: 200),
                    Data(#"{"intent":{"status":"closed_no_effect"}}"#.utf8)
                )
            }
        ) { request in
            writeAttempted.withLock { $0 = true }
            return .response(
                try httpResponse(for: request, statusCode: 201),
                successResponseData()
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(.mvpConflict(code: "INTENT_CLOSED_NO_EFFECT")) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }

        #expect(writeAttempted.withLock { $0 } == false)
    }

    @Test
    func serverFailureMapsWithoutRawBody() async throws {
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                try httpResponse(for: request, statusCode: 503),
                Data(
                    """
                    {
                      "statusCode": 503,
                      "message": "Service unavailable",
                      "error": "Service Unavailable",
                      "internalDetail": "must not be surfaced"
                    }
                    """.utf8
                )
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(
            .server(statusCode: 503, message: "Service unavailable")
        ) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func unexpectedStatusMapsToHTTPError() async throws {
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                try httpResponse(for: request, statusCode: 418),
                Data(
                    """
                    {"statusCode": 418, "message": "Unexpected", "error": "Teapot"}
                    """.utf8
                )
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(.http(statusCode: 418, message: "Unexpected")) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func malformedSuccessResponseMapsToDecodingError() async throws {
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                try httpResponse(for: request, statusCode: 201),
                Data(#"{"id":"not-a-uuid"}"#.utf8)
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(.decoding) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func nonHTTPResponseMapsToInvalidResponse() async throws {
        URLProtocolStub.install(for: baseURL) { request in
            .response(
                URLResponse(
                    url: try #require(request.url),
                    mimeType: "application/json",
                    expectedContentLength: 0,
                    textEncodingName: nil
                ),
                Data()
            )
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(.invalidResponse) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func URLSessionFailureMapsToTransportError() async throws {
        URLProtocolStub.install(for: baseURL) { _ in
            .failure(URLError(.notConnectedToInternet))
        }
        defer { URLProtocolStub.reset(for: baseURL) }

        await expectAPIError(.transport(code: .notConnectedToInternet)) {
            try await makeService().createTransaction(
                makeRequest(),
                idempotencyKey: idempotencyKey
            )
        }
    }

    @Test
    func stagingSessionRefusesRedirectToProduction() async throws {
        let destination = try LoopbackHTTPServer(response: "204 No Content")
        defer { destination.stop() }
        let destinationURL = try await destination.start().appendingPathComponent("transactions")

        let staging = try LoopbackHTTPServer(
            response: "307 Temporary Redirect",
            headers: "Location: \(destinationURL.absoluteString)\r\n"
        )
        defer { staging.stop() }
        let stagingURL = try await staging.start()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(
            configuration: configuration,
            delegate: StagingURLSessionDelegate(),
            delegateQueue: nil
        )
        defer { session.invalidateAndCancel() }

        let body = ["marker": "synthetic-redirect-body"]
        let authorization = "Bearer synthetic-redirect-token"
        let client = APIClient(baseURL: stagingURL, session: session)
        await #expect(throws: APIError.http(statusCode: 307, message: nil)) {
            try await client.postWithoutResponse(
                path: "transactions",
                body: body,
                headers: ["Authorization": authorization],
                expectedStatusCode: 204
            )
        }

        let origin = staging.snapshot
        try #require(origin.connections == 1)
        try #require(origin.requests.count == 1)
        let request = try #require(origin.requests.first)
        #expect(request.head.hasPrefix("POST /transactions HTTP/1.1\r\n"))
        #expect(request.head.lowercased().contains("\r\nauthorization: \(authorization.lowercased())\r\n"))
        let expectedBody = try APIClient.freeze(body)
        #expect(request.body == expectedBody)

        let refused = destination.snapshot
        try #require(refused.connections == 0)
        #expect(refused.requests.isEmpty)

        // Confirm the same 307 reaches this destination and replays the POST without the staging delegate.
        let control = URLSession(configuration: configuration)
        defer { control.invalidateAndCancel() }
        try await APIClient(baseURL: stagingURL, session: control).postWithoutResponse(
            path: "transactions",
            body: body,
            headers: ["Authorization": authorization],
            expectedStatusCode: 204
        )
        let followed = destination.snapshot
        #expect(followed.connections == 1)
        try #require(followed.requests.count == 1)
        let replay = try #require(followed.requests.first)
        #expect(replay.head.hasPrefix("POST /transactions HTTP/1.1\r\n"))
        #expect(replay.body == expectedBody)
    }

    @Test
    func taskCancellationPropagates() async throws {
        URLProtocolStub.install(for: baseURL) { _ in .pending }
        defer { URLProtocolStub.reset(for: baseURL) }

        let service = makeService()
        let request = try makeRequest()
        let key = idempotencyKey
        let task = Task {
            try await service.createTransaction(request, idempotencyKey: key)
        }

        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected cancellation.")
        } catch is CancellationError {
            // Expected: cancellation remains cancellation rather than becoming APIError.
        } catch {
            Issue.record("Expected CancellationError, received \(error).")
        }
    }

    private func makeService() -> TransactionService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: configuration)
        return TransactionService(
            apiClient: APIClient(baseURL: baseURL, session: session)
        )
    }

    private func makeRequest(
        categoryId: UUID? = nil,
        description: String? = nil,
        type: TransactionType = .income
    ) throws -> TransactionRequest {
        try TransactionRequest(
            accountId: accountId,
            categoryId: categoryId,
            type: type,
            amountMinor: 15_000,
            currency: "BRL",
            description: description,
            occurredAt: date("2026-07-30T18:00:00.000Z"),
            clientMutationId: clientMutationId
        )
    }

    private func successResponseData(
        occurredAt: String = "2026-07-30T18:00:00.000Z",
        createdAt: String = "2026-07-30T18:00:01.421Z",
        categoryId: UUID? = nil,
        description: String? = nil,
        type: TransactionType = .income
    ) -> Data {
        let categoryIdJSON = categoryId.map { "\"\($0.uuidString)\"" } ?? "null"
        let descriptionJSON = description.map { "\"\($0)\"" } ?? "null"

        return Data(
            """
            {
              "id": "\(transactionId.uuidString)",
              "accountId": "\(accountId.uuidString)",
              "categoryId": \(categoryIdJSON),
              "type": "\(type.rawValue)",
              "amountMinor": 15000,
              "currency": "BRL",
              "description": \(descriptionJSON),
              "occurredAt": "\(occurredAt)",
              "createdAt": "\(createdAt)"
            }
            """.utf8
        )
    }

    private func date(_ value: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = value.contains(".")
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter.date(from: value)!
    }

    private func expectAPIError(
        _ expectedError: APIError,
        operation: () async throws -> TransactionResponse
    ) async {
        do {
            _ = try await operation()
            Issue.record("Expected \(expectedError).")
        } catch let error as APIError {
            #expect(error == expectedError)
        } catch {
            Issue.record("Expected APIError, received \(error).")
        }
    }
}

private func httpResponse(
    for request: URLRequest,
    statusCode: Int,
    headers: [String: String] = [:]
) throws -> HTTPURLResponse {
    var responseHeaders = ["Content-Type": "application/json"]
    responseHeaders.merge(headers) { _, replacement in replacement }
    return HTTPURLResponse(
        url: try #require(request.url),
        statusCode: statusCode,
        httpVersion: "HTTP/1.1",
        headerFields: responseHeaders
    )!
}
