import Foundation
import Network
import Synchronization

final class LoopbackHTTPServer: Sendable {
    struct Request: Sendable {
        let head: String
        let body: Data
    }

    struct Snapshot: Sendable {
        var connections = 0
        var requests: [Request] = []
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LenverTests.LoopbackHTTPServer")
    private let response: Data
    private let observed = Mutex(Snapshot())

    var snapshot: Snapshot { observed.withLock { $0 } }

    init(response status: String, headers: String = "") throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        response = Data("HTTP/1.1 \(status)\r\n\(headers)Content-Length: 0\r\nConnection: close\r\n\r\n".utf8)
    }

    func start() async throws -> URL {
        let (ready, completion) = AsyncThrowingStream<NWEndpoint.Port, Error>.makeStream()
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                if let port = listener?.port {
                    completion.yield(port)
                    completion.finish()
                } else {
                    completion.finish(throwing: URLError(.cannotConnectToHost))
                }
            case let .failed(error):
                completion.finish(throwing: error)
            case .cancelled:
                completion.finish(throwing: CancellationError())
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            observed.withLock { $0.connections += 1 }
            connection.start(queue: queue)
            readRequest(on: connection)
        }
        listener.start(queue: queue)
        queue.asyncAfter(deadline: .now() + .seconds(5)) {
            completion.finish(throwing: URLError(.timedOut))
        }

        var iterator = ready.makeAsyncIterator()
        guard let port = try await iterator.next() else { throw CancellationError() }
        return URL(string: "http://127.0.0.1:\(port.rawValue)")!
    }

    func stop() {
        listener.cancel()
    }

    // The fixture handles one small Content-Length request per connection.
    private func readRequest(on connection: NWConnection, buffered: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { data, _, ended, error in
            let bytes = buffered + (data ?? Data())
            if let separator = bytes.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: bytes[..<separator.upperBound], as: UTF8.self)
                let lengthLine = head.components(separatedBy: "\r\n").first {
                    $0.lowercased().hasPrefix("content-length:")
                }
                let length = lengthLine.flatMap {
                    Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
                } ?? 0
                let body = bytes[separator.upperBound...]
                if length >= 0, body.count == length {
                    self.observed.withLock { $0.requests.append(Request(head: head, body: body)) }
                    connection.send(content: self.response, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                }
            }
            if ended || error != nil || bytes.count >= 16_384 {
                connection.cancel()
            } else {
                self.readRequest(on: connection, buffered: bytes)
            }
        }
    }
}
