import Foundation
@testable import FirebaseAdmin

/// Replays queued responses in order and records every request it receives.
/// When the queue runs dry it keeps answering 200 with an empty JSON object.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    enum Reply {
        case response(status: Int, body: Data, headers: [String: String] = [:])
        case failure(any Error)
    }

    private let lock = NSLock()
    private var queue: [Reply]
    private var recorded: [URLRequest] = []

    private let delay: Duration?

    init(_ replies: [Reply] = [], delay: Duration? = nil) {
        queue = replies
        self.delay = delay
    }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply = lock.withLock {
            recorded.append(request)
            return queue.isEmpty ? .response(status: 200, body: Data("{}".utf8)) : queue.removeFirst()
        }
        if let delay { try await Task.sleep(for: delay) }
        switch reply {
        case let .response(status, body, headers):
            let http = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            return (body, http)
        case let .failure(error):
            throw error
        }
    }
}
