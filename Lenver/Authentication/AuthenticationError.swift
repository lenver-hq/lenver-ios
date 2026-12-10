import Foundation

nonisolated enum AuthenticationError: Error, Equatable, Sendable {
    case unauthenticated
    case invalidTokenResponse
    case credentialsUnavailable
    case refreshFailed
    case refreshUnavailable
    case reauthenticationRequired
    case operationInProgress
    case accountLinkRequired
    case appleAuthorizationUnavailable
    case request(APIError)
}

extension AuthenticationError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unauthenticated:
            String(localized: "Authentication is required.")
        case .invalidTokenResponse:
            String(localized: "The authentication response was invalid.")
        case .credentialsUnavailable:
            String(localized: "Saved credentials are temporarily unavailable.")
        case .refreshFailed:
            String(localized: "Your session expired. Sign in again.")
        case .refreshUnavailable:
            String(localized: "Authentication is temporarily unavailable.")
        case .reauthenticationRequired:
            String(localized: "Please sign in again.")
        case .operationInProgress:
            String(localized: "Authentication is already in progress.")
        case .accountLinkRequired:
            String(localized: "An existing account can be linked explicitly after signing in.")
        case .appleAuthorizationUnavailable:
            String(localized: "Sign in with Apple requires a build for this environment.")
        case let .request(error):
            error.errorDescription
        }
    }
}

nonisolated enum KeychainError: Error, Equatable, Sendable {
    case itemNotFound
    case interactionNotAllowed
    case invalidData
    case unexpectedStatus(Int32)
}
