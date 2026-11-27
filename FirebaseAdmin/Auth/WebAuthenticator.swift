import AuthenticationServices
import UIKit

@MainActor
protocol WebAuthenticating {
    func authenticate(url: URL, callbackScheme: String) async throws -> URL
}

@MainActor
final class WebAuthenticator: NSObject, WebAuthenticating, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var anchor: ASPresentationAnchor?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            anchor = window
        } else if let scene = scenes.first {
            anchor = ASPresentationAnchor(windowScene: scene)
        } else {
            throw AuthError.cancelled
        }
        defer { session = nil; anchor = nil }

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            var resumed = false
            let resume: @MainActor (Result<URL, Error>) -> Void = { result in
                guard !resumed else { return }
                resumed = true
                cont.resume(with: result)
            }
            let s = ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme)) { callback, error in
                let result: Result<URL, Error>
                if let callback {
                    result = .success(callback)
                } else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    result = .failure(AuthError.cancelled)
                } else {
                    result = .failure(error ?? AuthError.cancelled)
                }
                Task { @MainActor in resume(result) }
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = true
            session = s
            if !s.start() { resume(.failure(AuthError.cancelled)) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { anchor! }
    }
}
