#if LENVER_DEVICE_DEVELOPMENT
import Foundation
import Security

nonisolated final class DeviceDevelopmentTrustDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    private let expectedHost: String
    private let expectedPort: Int
    private let anchorData: Data

    init(baseURL: URL) throws {
        guard let expectedHost = baseURL.host,
              let encodedAnchor = Bundle.main.object(forInfoDictionaryKey: "LENVER_DEVICE_DEVELOPMENT_CA") as? String,
              !encodedAnchor.isEmpty else {
            throw DeviceDevelopmentTrustError.missingTrustAnchor
        }
        let base64 = encodedAnchor.replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "-", with: "+")
        guard let anchorData = Data(base64Encoded: base64),
              SecCertificateCreateWithData(nil, anchorData as CFData) != nil else {
            throw DeviceDevelopmentTrustError.invalidTrustAnchor
        }

        self.expectedHost = expectedHost
        expectedPort = baseURL.port ?? 443
        self.anchorData = anchorData
        super.init()
    }

    func makeSession() -> URLSession {
        URLSession(configuration: .ephemeral, delegate: self, delegateQueue: OperationQueue())
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let protectionSpace = challenge.protectionSpace
        guard protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              protectionSpace.host.caseInsensitiveCompare(expectedHost) == .orderedSame,
              protectionSpace.port == expectedPort,
              let serverTrust = protectionSpace.serverTrust,
              let anchor = SecCertificateCreateWithData(nil, anchorData as CFData) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let sslPolicy = SecPolicyCreateSSL(true, expectedHost as CFString)
        guard SecTrustSetPolicies(serverTrust, sslPolicy) == errSecSuccess,
              SecTrustSetAnchorCertificates(serverTrust, [anchor] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(serverTrust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(serverTrust, false) == errSecSuccess else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        var trustError: CFError?
        guard SecTrustEvaluateWithError(serverTrust, &trustError) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

nonisolated enum DeviceDevelopmentTrustError: Error {
    case missingTrustAnchor
    case invalidTrustAnchor
}
#endif
