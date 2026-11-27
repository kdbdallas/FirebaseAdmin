import Foundation
@testable import FirebaseAdmin

/// Replays queued responses in order and records every request it receives.
/// When the queue runs dry it keeps answering 200 with an empty JSON object.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    enum Reply {
        case response(status: Int, body: Data)
        case failure(any Error)
    }

    private let lock = NSLock()
    private var queue: [Reply]
    private var recorded: [URLRequest] = []

    init(_ replies: [Reply] = []) { queue = replies }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply = lock.withLock {
            recorded.append(request)
            return queue.isEmpty ? .response(status: 200, body: Data("{}".utf8)) : queue.removeFirst()
        }
        switch reply {
        case let .response(status, body):
            let http = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (body, http)
        case let .failure(error):
            throw error
        }
    }
}
