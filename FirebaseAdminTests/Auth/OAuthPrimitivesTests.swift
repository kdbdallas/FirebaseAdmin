import Testing
import Foundation
@testable import FirebaseAdmin

@Suite struct OAuthPrimitivesTests {
    @Test func reversedClientID() {
        let c = OAuthConfig(clientID: "123-abc.apps.googleusercontent.com")
        #expect(c.redirectScheme == "com.googleusercontent.apps.123-abc")
        #expect(c.redirectURI == "com.googleusercontent.apps.123-abc:/oauth2redirect")
    }
    @Test func pkceMatchesRFC7636Vector() {
        let p = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(p.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }
    @Test func randomVerifierShape() {
        let v = PKCE.random().verifier
        #expect(v.count == 64)
        #expect(v.allSatisfy { $0.isLetter || $0.isNumber || "-._~".contains($0) })
    }
    @Test func authorizationURLQuery() throws {
        let r = AuthorizationRequest.make(config: .init(clientID: "123-abc.apps.googleusercontent.com"),
                                          pkce: PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), state: "S")
        let q = Dictionary(uniqueKeysWithValues: URLComponents(url: r.url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        #expect(r.url.absoluteString.hasPrefix("https://accounts.google.com/o/oauth2/v2/auth?"))
        #expect(q["response_type"] == "code")
        #expect(q["code_challenge_method"] == "S256")
        #expect(q["code_challenge"] == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(q["prompt"] == "select_account consent")
        #expect(q["scope"] == "openid email profile https://www.googleapis.com/auth/cloud-platform https://www.googleapis.com/auth/analytics.readonly")
        #expect(q["state"] == "S")
        #expect(q["redirect_uri"] == "com.googleusercontent.apps.123-abc:/oauth2redirect")
    }
    @Test func callbackParsing() throws {
        let r = AuthorizationRequest.make(config: .init(clientID: "1-a.apps.googleusercontent.com"), state: "S")
        #expect(try r.authorizationCode(from: URL(string: "x:/oauth2redirect?state=S&code=C1")!) == "C1")
        #expect(throws: AuthError.stateMismatch) { try r.authorizationCode(from: URL(string: "x:/cb?state=Z&code=C1")!) }
        #expect(throws: AuthError.denied("access_denied")) { try r.authorizationCode(from: URL(string: "x:/cb?state=S&error=access_denied")!) }
        #expect(throws: AuthError.missingCode) { try r.authorizationCode(from: URL(string: "x:/cb?state=S")!) }
    }
    @Test func idTokenDecodesUnpaddedPayload() throws {
        let payload = Data(#"{"sub":"42","email":"a@b.co","name":"A","picture":"https://p/x.png"}"#.utf8)
            .base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        let c = try IDTokenClaims(jwt: "h.\(payload).s")
        #expect(c.sub == "42"); #expect(c.email == "a@b.co"); #expect(c.picture?.absoluteString == "https://p/x.png")
        #expect(throws: AuthError.invalidIDToken) { try IDTokenClaims(jwt: "garbage") }
    }
    @Test func configFromInfoDictionary() throws {
        let c = try OAuthConfig.from(infoDictionary: ["GoogleClientID": "1-a.apps.googleusercontent.com"])
        #expect(c.clientID == "1-a.apps.googleusercontent.com")
    }
    @Test func configMissingOrEmptyClientIDThrows() {
        #expect(throws: AuthError.missingClientID) { try OAuthConfig.from(infoDictionary: ["GoogleClientID": ""]) }
        #expect(throws: AuthError.missingClientID) { try OAuthConfig.from(infoDictionary: [:]) }
    }
}
