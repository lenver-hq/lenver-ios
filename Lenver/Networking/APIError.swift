import Foundation

nonisolated enum APIError: Error, Equatable, Sendable {
    case encoding
    case transport(code: URLError.Code)
    case invalidResponse
    case decoding
    case unauthorized(messages: [String])
    case refreshUnavailable
    case reauthenticationRequired
    case rateLimited(retryAfter: Int?)
    case badRequest(messages: [String])
    case idempotencyConflict(message: String?)
    case mvpConflict(code: String)
    case accountLinkRequired
    case server(statusCode: Int, message: String?)
    case http(statusCode: Int, message: String?)
}

extension APIError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .encoding:
            String(localized: "The request could not be encoded.")
        case .transport:
            String(localized: "The request failed because of a network error.")
        case .invalidResponse:
            String(localized: "The server returned an invalid response.")
        case .decoding:
            String(localized: "The server response could not be decoded.")
        case .unauthorized:
            String(localized: "Authentication is required.")
        case .refreshUnavailable:
            String(localized: "Authentication is temporarily unavailable.")
        case .reauthenticationRequired:
            String(localized: "Please sign in again.")
        case .rateLimited:
            String(localized: "Too many requests. Please wait before trying again.")
        case .badRequest:
            String(localized: "The request was rejected.")
        case .idempotencyConflict:
            String(localized: "This request conflicts with an earlier operation.")
        case .mvpConflict:
            String(localized: "This action conflicts with the current account state.")
        case .accountLinkRequired:
            String(localized: "An existing account requires explicit Apple linking.")
        case .server:
            String(localized: "The server could not complete the request.")
        case .http:
            String(localized: "The request could not be completed.")
        }
    }
}
