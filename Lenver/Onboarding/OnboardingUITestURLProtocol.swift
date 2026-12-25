#if DEBUG
import Foundation

/// Intercepts the entire HTTP transport in the dedicated simulator fixture.
nonisolated final class OnboardingUITestURLProtocol: URLProtocol {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-onboarding-ui-test")
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let args = ProcessInfo.processInfo.arguments
        precondition(!args.contains("-onboarding-expect-offline"), "Unexpected HTTP during guest flow.")

        let status: Int
        let body: String
        switch (request.httpMethod, request.url?.path) {
        case ("POST", "/v1/auth/login"):
            status = 200
            body = """
            {"accessToken":"ui-test-access","refreshToken":"ui-test-refresh","tokenType":"Bearer","expiresIn":900}
            """
        case ("GET", "/v1/auth/session"):
            status = 200
            let authorized = !args.contains("-onboarding-requires-verification")
            body = """
            {"email":"demo@example.test","passwordVerified":\(authorized),"hasPassword":true,
             "hasApple":false,"financialAccess":\(authorized),"authMethod":"password"}
            """
        case ("GET", "/mvp/account"):
            status = 200
            body = """
            {"principalId":"00000000-0000-4000-8000-000000000001",
             "legacyAccounts":[],"status":"no_account","asOf":"2026-05-12T21:00:00Z"}
            """
        case ("GET", "/mvp/intents/pending"):
            status = 200
            body = #"{"intents":[]}"#
        case ("POST", "/v1/auth/logout"), ("POST", "/auth/logout"):
            status = 204
            body = ""
        default:
            preconditionFailure("Missing isolated onboarding HTTP fixture.")
        }

        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ) else { preconditionFailure("Invalid onboarding fixture response.") }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
