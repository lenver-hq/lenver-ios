import Foundation
import Synchronization

final class URLProtocolStub: URLProtocol {
    enum Behavior {
        case response(URLResponse, Data)
        case failure(Error)
        case pending
    }

    typealias Handler = @Sendable (URLRequest) throws -> Behavior

    private static let handlers = Mutex<[String: Handler]>([:])

    static func install(
        for baseURL: URL,
        reservationHandler: Handler? = nil,
        handler: @escaping Handler
    ) {
        let reservationPath = baseURL.appendingPathComponent("transactions")
            .appendingPathComponent("reserve").path
        handlers.withLock { handlers in
            handlers[baseURL.host!] = { request in
                guard request.url?.path == reservationPath else {
                    return try handler(request)
                }

                if let reservationHandler {
                    return try reservationHandler(request)
                }

                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                return .response(
                    response,
                    Data(#"{"intent":{"status":"reserved"}}"#.utf8)
                )
            }
        }
    }

    static func reset(for baseURL: URL) {
        handlers.withLock { handlers in
            handlers[baseURL.host!] = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let host = request.url?.host,
              let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(
                self,
                didFailWithError: URLError(.resourceUnavailable)
            )
            return
        }

        do {
            switch try handler(requestWithMaterializedBody()) {
            case let .response(response, data):
                client?.urlProtocol(
                    self,
                    didReceive: response,
                    cacheStoragePolicy: .notAllowed
                )
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            case let .failure(error):
                client?.urlProtocol(self, didFailWithError: error)
            case .pending:
                break
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private func requestWithMaterializedBody() throws -> URLRequest {
        guard request.httpBody == nil, let stream = request.httpBodyStream else {
            return request
        }

        stream.open()
        defer { stream.close() }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)

        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)

            if count < 0 {
                throw stream.streamError ?? URLError(.cannotDecodeRawData)
            }

            if count == 0 {
                break
            }

            data.append(buffer, count: count)
        }

        var materializedRequest = request
        materializedRequest.httpBody = data
        return materializedRequest
    }
}
