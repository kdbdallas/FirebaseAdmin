import Foundation

struct GoogleAPIClient: Sendable {
    private let transport: any HTTPTransport
    private let tokens: any AccessTokenProviding
    private let quotaModes: [GoogleAPI: QuotaMode]

    init(transport: any HTTPTransport, tokens: any AccessTokenProviding, quotaModes: [GoogleAPI: QuotaMode] = [:]) {
        self.transport = transport
        self.tokens = tokens
        self.quotaModes = quotaModes
    }

    func data(_ r: APIRequest) async throws -> Data {
        try await response(r).data
    }

    func response(_ r: APIRequest) async throws -> APIResponse {
        var (data, http) = try await perform(r, forceRefresh: false)
        if http.statusCode == 401 {
            (data, http) = try await perform(r, forceRefresh: true)
            if http.statusCode == 401 {
                await tokens.reportUnauthenticated()
                throw GoogleAPIError.unauthenticated
            }
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GoogleAPIError.from(status: http.statusCode, body: data)
        }
        return APIResponse(data: data, etag: http.value(forHTTPHeaderField: "ETag"))
    }

    func decode<T: Decodable>(_ r: APIRequest, as: T.Type) async throws -> T {
        let data = try await data(r)
        do {
            return try JSONDecoder.google.decode(T.self, from: data)
        } catch {
            throw GoogleAPIError.decoding(String(describing: error))
        }
    }

    private func perform(_ r: APIRequest, forceRefresh: Bool) async throws -> (Data, HTTPURLResponse) {
        let token = try await tokens.accessToken(forceRefresh: forceRefresh)
        var request = URLRequest(url: r.url)
        request.httpMethod = r.method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body = r.body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if quotaModes[r.api] == .targetProject, let project = r.targetProjectID {
            request.setValue(project, forHTTPHeaderField: "x-goog-user-project")
        }
        for (name, value) in r.headers { request.setValue(value, forHTTPHeaderField: name) }
        do {
            let (data, response) = try await transport.send(request)
            return (data, response)
        } catch let error as URLError {
            if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
            throw GoogleAPIError.network(error.localizedDescription)
        }
    }
}
