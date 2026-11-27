# FirebaseAdmin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A universal iPhone/iPad SwiftUI app (also runs on Apple Silicon Macs as "Designed for iPad") that signs into several Google accounts and, per Firebase project, shows Analytics, Performance (BigQuery export) and Crashlytics data, sends FCM messages, and tracks the app's own BigQuery/Analytics usage with warnings before anything would cost money.

**Architecture:** A pure-REST client over Google APIs with the user's own OAuth tokens. There is no Firebase SDK and no backend. A small auth layer (PKCE + `ASWebAuthenticationSession`, refresh tokens in synchronizable Keychain) feeds a single `GoogleAPIClient`. Each feature (Analytics, Crashes, Performance, Messaging, Usage) has a stateless service (request building + decoding, unit-tested with fixtures), an `@Observable` loader, and SwiftUI views. Local state lives in SwiftData synced through CloudKit.

**Tech Stack:** Swift 6, SwiftUI, Swift Charts, SwiftData + CloudKit, Security.framework Keychain, AuthenticationServices, CryptoKit, Swift Testing, XcodeGen 2.46 (synced folders), Xcode 26.6.

**Spec:** `docs/superpowers/specs/2026-11-27-firebase-admin-design.md`

## Owner prerequisites (before execution)

The implementer can't do these. Ask the owner for them before Task 1 and before Task 6 respectively:

- **Before Task 1:** Apple Developer **Team ID** and a **bundle ID prefix** (e.g. `com.yourco`). These go into `Config/Local.xcconfig`, which is git-ignored.
- **Before Task 6:** a Google OAuth **iOS client ID**, created by following README "Google setup" (written in Task 1). The consent screen must be published "In production", and these APIs enabled on the OAuth client project: Firebase Management, Google Analytics Data, Firebase Crashlytics, Firebase Cloud Messaging, BigQuery, Cloud Billing.

## Global Constraints

- Deployment target **iOS/iPadOS 26.0**; `TARGETED_DEVICE_FAMILY = 1,2`; `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = YES`; `SUPPORTS_MACCATALYST = NO`.
- Swift 6 language mode with strict concurrency. UI models are `@MainActor @Observable`. Services are `Sendable` structs.
- **No third-party dependencies.** No Firebase iOS SDK. No GoogleSignIn SDK.
- OAuth scopes exactly: `openid email profile https://www.googleapis.com/auth/cloud-platform https://www.googleapis.com/auth/analytics.readonly`.
- `x-goog-user-project` is **not** sent by default. It's set per API only through `GoogleAPIClient`'s quota override.
- Tokens are stored only in the Keychain (`kSecAttrSynchronizable = true`). There's no client secret and no service account in the app.
- SwiftData models follow CloudKit rules: no `@Attribute(.unique)`, every stored property has a default or is optional, and every relationship is optional.
- Unit tests run on simulator **iPhone 16e, iOS 26.2, id `<simulator-id>`**. Manual debug runs use **iPhone 17 Pro `<simulator-id>`** or **iPad Pro 13-inch (M5) `<simulator-id>`**.
- Test command (`<Suite>` = Swift Testing suite type name):
  `xcodebuild test -project FirebaseAdmin.xcodeproj -scheme FirebaseAdmin -destination 'platform=iOS Simulator,name=iPhone 16e' -only-testing:FirebaseAdminTests/<Suite> 2>&1 | xcbeautify`
- After adding or removing **targets or settings** in `project.yml`, run `xcodegen generate`. New source files don't need it, because the folders are synced.
- **Commit messages must not mention AI, Claude, or include Co-Authored-By trailers** (owner's global rule). Use conventional prefixes (`feat:`, `test:`, `chore:`).
- No sending FCM messages for real during development. Only `validate_only: true`, unless the owner sends them personally.
- User-visible copy for cost tracking includes, verbatim: "Totals count only this app's queries."

## Review Focus

1. **Switching project, app, range or account while a load is in flight** → the old request's results must never appear under the new selection. Tested in Task 8 (`LoadCoordinator`).
2. **Double-tapping Send** → exactly one FCM request. Tested in Task 12.
3. **A revoked or expired refresh token (`invalid_grant`) on one account** → that account shows "Needs sign-in", the other account keeps working, and the app doesn't crash or show a blank screen. Tested in Task 3.
4. **Adding the same Google account twice** (same `sub`) → one entry, with the refresh token replaced. Tested in Task 3.
5. **Project display names with leading/trailing spaces** (real examples: `" Contoso Notification Token"`, `" Fabrikam Notification Token"`) → trimmed for display, search and sorting. Tested in Task 5.

---

## File Structure

```
project.yml                         XcodeGen spec (two targets, synced folders)
Config/App.xcconfig                 Defaults + `#include? "Local.xcconfig"`
Config/Local.sample.xcconfig        Template for owner values (committed)
Config/Info.plist                   Kept outside the synced folder
Config/FirebaseAdmin.entitlements   iCloud/CloudKit, aps-environment, keychain group
README.md                           Owner setup (Apple + Google), build/test commands
FirebaseAdmin/
  App/            FirebaseAdminApp.swift, AppServices.swift (dependency container), RootView.swift
  Auth/           OAuthConfig, PKCE, AuthorizationRequest, IDTokenClaims, TokenEndpoint,
                  SecureStore (+KeychainStore), WebAuthenticator, GoogleAccount, AccountStore
  Networking/     GoogleAPI, GoogleAPIError, HTTPTransport, GoogleAPIClient
  Projects/       FirebaseModels, FirebaseManagementService, BillingService, ProjectSearch,
                  ProjectListView, AccountSwitcherMenu, ProjectDetailView, AppPicker
  Shared/         DateRangeOption, LoadState, LoadCoordinator, ErrorPresentation, ErrorStateView
  Persistence/    Models.swift (SwiftData), PersistenceController, Deduplicator
  Diagnostics/    DiagnosticsRunner, DiagnosticsView
  Analytics/      AnalyticsModels, AnalyticsService, AnalyticsLoader, AnalyticsView
  Crashes/        CrashlyticsModels, CrashlyticsService, CrashesLoader, CrashesView, IssueDetailView
  Performance/    BigQueryService, PerformanceQueries, PerformanceModels, PerformanceLoader, PerformanceView
  Usage/          CostPolicy, CostGuard, UsageLedger, UsageView, UsageSettings
  Messaging/      MessageDraft, MessagingService, MessagingModel, ComposeMessageView,
                  SendConfirmationView, SentLogView, SavedTopicsView
FirebaseAdminTests/
  Support/        Fixture.swift, StubTransport.swift, FakeTokenProvider.swift, InMemorySecureStore.swift
  Fixtures/       *.json (API responses)
  <Feature>/      <Type>Tests.swift mirroring the app folders
```

---

### Task 1: Project scaffold, repo, README

**Files:**
- Create: `.gitignore`, `project.yml`, `Config/App.xcconfig`, `Config/Local.sample.xcconfig`, `Config/Local.xcconfig` (git-ignored, owner values), `Config/Info.plist`, `Config/FirebaseAdmin.entitlements`, `README.md`
- Create: `FirebaseAdmin/App/FirebaseAdminApp.swift`, `FirebaseAdmin/App/RootView.swift` (placeholder `Text("Firebase Admin")`)
- Test: `FirebaseAdminTests/SmokeTests.swift`

**Interfaces:**
- Produces: buildable scheme `FirebaseAdmin` with test target `FirebaseAdminTests`; Info.plist keys `GoogleClientID = $(GOOGLE_CLIENT_ID)` and URL type scheme `$(GOOGLE_REVERSED_CLIENT_ID)`.

- [ ] **Step 1: `git init`**, add `.gitignore` (Xcode user data, `DerivedData/`, `build/`, `Config/Local.xcconfig`, `.DS_Store`). The generated `FirebaseAdmin.xcodeproj` **is committed**, so the project opens without XcodeGen.
- [ ] **Step 2: Write `project.yml`.** Targets: `FirebaseAdmin` (application, iOS, `sources: [{path: FirebaseAdmin, type: syncedFolder}]`) and `FirebaseAdminTests` (`bundle.unit-test`, synced folder `FirebaseAdminTests`, depends on app, `TEST_HOST` the app). `configFiles` Debug/Release → `Config/App.xcconfig`. Settings: the values from Global Constraints, `PRODUCT_BUNDLE_IDENTIFIER: $(BUNDLE_ID_PREFIX).FirebaseAdmin`, `DEVELOPMENT_TEAM: $(DEVELOPMENT_TEAM)`, `CODE_SIGN_STYLE: Automatic`, `SWIFT_VERSION: 6.0`, `INFOPLIST_FILE: Config/Info.plist`, `CODE_SIGN_ENTITLEMENTS: Config/FirebaseAdmin.entitlements`. Scheme `FirebaseAdmin` builds the app and tests `FirebaseAdminTests`.
- [ ] **Step 3: Write the xcconfigs.** `App.xcconfig` defines `BUNDLE_ID_PREFIX = com.example`, `DEVELOPMENT_TEAM =`, `GOOGLE_CLIENT_ID =`, `GOOGLE_REVERSED_CLIENT_ID =`, then `#include? "Local.xcconfig"` **last**. `Local.sample.xcconfig` documents the same four keys. Create `Local.xcconfig` with the owner's Team ID and prefix (Google values blank until Task 6).
- [ ] **Step 4: Write `Config/Info.plist`:** `CFBundleDisplayName = Firebase Admin`, `GoogleClientID`, `CFBundleURLTypes` (one scheme `$(GOOGLE_REVERSED_CLIENT_ID)`), `UILaunchScreen` (empty dict), `UIBackgroundModes = [remote-notification]`, all four iPad orientations, and the standard `$(…)` bundle keys. Then the entitlements: `com.apple.developer.icloud-services = [CloudKit]`, `com.apple.developer.icloud-container-identifiers = [iCloud.$(PRODUCT_BUNDLE_IDENTIFIER)]`, `aps-environment = development`, `keychain-access-groups = [$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)]`.
- [ ] **Step 5: Write `README.md`**, covering: what the app is; **Apple setup** (Team ID / prefix into `Local.xcconfig`, CloudKit container `iCloud.<bundle id>`); **Google setup**, copying the spec's "Owner setup steps" 1–5 including "Publish app" (In production, not verified); how to derive `GOOGLE_REVERSED_CLIENT_ID` (`123-abc.apps.googleusercontent.com` → `com.googleusercontent.apps.123-abc`); the IAM roles paragraph from the spec; and the build/test commands.
- [ ] **Step 6: Write the smoke test**

```swift
import Testing
@testable import FirebaseAdmin

@Suite struct SmokeTests {
    @Test func appModuleLoads() { #expect(Bundle.main.bundleIdentifier?.hasSuffix(".FirebaseAdmin") == true) }
}
```

- [ ] **Step 7: Run `xcodegen generate`, then the test command with `<Suite>` = `SmokeTests`.** Expected: `Test run with 1 test passed`. If signing fails, stop and ask the owner. Don't remove entitlements to get past it.
- [ ] **Step 8: Commit** the spec, plan, scaffold and README: `chore: scaffold FirebaseAdmin project`.

---

### Task 2: OAuth primitives

**Files:**
- Create: `FirebaseAdmin/Auth/OAuthConfig.swift`, `PKCE.swift`, `AuthorizationRequest.swift`, `IDTokenClaims.swift`
- Test: `FirebaseAdminTests/Auth/OAuthPrimitivesTests.swift`

**Interfaces:**
- Produces:
  - `struct OAuthConfig: Sendable { let clientID: String; var redirectScheme: String { get }; var redirectURI: String { get }; static let scopes: [String]; init(clientID: String); static func fromBundle(_ bundle: Bundle = .main) throws -> OAuthConfig }`. `redirectURI` = `"\(redirectScheme):/oauth2redirect"`. Throws `AuthError.missingClientID` if empty.
  - `struct PKCE: Sendable { let verifier: String; let challenge: String; init(verifier: String); static func random() -> PKCE }`. A random verifier is 64 chars from `[A-Za-z0-9-._~]`; the challenge is base64url(SHA256(verifier)) without padding.
  - `struct AuthorizationRequest: Sendable { let url: URL; let state: String; let pkce: PKCE; static func make(config: OAuthConfig, pkce: PKCE = .random(), state: String = UUID().uuidString) -> AuthorizationRequest; func authorizationCode(from callback: URL) throws -> String }`
  - `enum AuthError: Error, Equatable { case missingClientID, cancelled, denied(String), stateMismatch, missingCode, invalidIDToken, invalidGrant }`
  - `struct IDTokenClaims: Decodable, Sendable { let sub: String; let email: String; let name: String?; let picture: URL?; init(jwt: String) throws }`

- [ ] **Step 1: Write the failing tests**

```swift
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
        // payload {"sub":"42","email":"a@b.co","name":"A","picture":"https://p/x.png"} base64url, no padding
        let payload = Data(#"{"sub":"42","email":"a@b.co","name":"A","picture":"https://p/x.png"}"#.utf8)
            .base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        let c = try IDTokenClaims(jwt: "h.\(payload).s")
        #expect(c.sub == "42"); #expect(c.email == "a@b.co"); #expect(c.picture?.absoluteString == "https://p/x.png")
        #expect(throws: AuthError.invalidIDToken) { try IDTokenClaims(jwt: "garbage") }
    }
}
```

- [ ] **Step 2: Run** `<Suite>` = `OAuthPrimitivesTests`. Expected: build FAIL (types undefined).
- [ ] **Step 3: Implement** the four files per Interfaces. Also add the query items `client_id` and `access_type=offline`. Use CryptoKit `SHA256`.
- [ ] **Step 4: Run again.** Expected: 6 tests pass.
- [ ] **Step 5: Commit** `feat: add OAuth PKCE and authorization request`.

---

### Task 3: Accounts — Keychain, token endpoint, AccountStore

**Files:**
- Create: `FirebaseAdmin/Auth/GoogleAccount.swift`, `SecureStore.swift` (protocol + `KeychainStore`), `TokenEndpoint.swift`, `WebAuthenticator.swift`, `AccountStore.swift`
- Create (tests): `FirebaseAdminTests/Support/InMemorySecureStore.swift`, `FirebaseAdminTests/Auth/AccountStoreTests.swift`

**Interfaces:**
- Consumes: Task 2 types.
- Produces:
  - `struct GoogleAccount: Codable, Identifiable, Hashable, Sendable { let id: String /* sub */; var email: String; var name: String?; var pictureURL: URL? }`
  - `struct StoredAccount: Codable, Sendable, Equatable { var account: GoogleAccount; var refreshToken: String }`
  - `protocol SecureStore: Sendable { func loadAll() throws -> [StoredAccount]; func save(_ a: StoredAccount) throws; func delete(id: String) throws }`. `KeychainStore(service: "FirebaseAdmin.googleAccounts")` uses generic password items, `kSecAttrAccount = id`, `kSecAttrSynchronizable = true` (queries use `kSecAttrSynchronizableAny`), and `kSecAttrAccessibleAfterFirstUnlock`. The value is the JSON of `StoredAccount`.
  - `struct TokenResponse: Decodable, Sendable { let accessToken: String; let expiresIn: Int; let refreshToken: String?; let idToken: String? }` (snake_case keys)
  - `protocol TokenEndpointing: Sendable { func exchange(code: String, verifier: String, config: OAuthConfig) async throws -> TokenResponse; func refresh(refreshToken: String, config: OAuthConfig) async throws -> TokenResponse; func revoke(token: String) async }`. `TokenEndpoint` POSTs form-encoded data to `https://oauth2.googleapis.com/token` and maps a body `{"error":"invalid_grant"}` to `AuthError.invalidGrant`. Revoke uses `https://oauth2.googleapis.com/revoke?token=`.
  - `@MainActor protocol WebAuthenticating { func authenticate(url: URL, callbackScheme: String) async throws -> URL }`. `WebAuthenticator` wraps `ASWebAuthenticationSession` (`callback: .customScheme`, `prefersEphemeralWebBrowserSession = true` so each add shows a fresh chooser), mapping `canceledLogin` to `AuthError.cancelled`.
  - `protocol AccessTokenProviding: Sendable { func accessToken(forceRefresh: Bool) async throws -> String }`
  - `@MainActor @Observable final class AccountStore { private(set) var accounts: [GoogleAccount]; private(set) var activeAccountID: String?; private(set) var needsSignIn: Set<String>; var activeAccount: GoogleAccount? { get }; init(store: any SecureStore, endpoint: any TokenEndpointing, authenticator: any WebAuthenticating, config: OAuthConfig?, defaults: UserDefaults, now: @escaping @Sendable () -> Date = Date.init); func addAccount() async throws -> GoogleAccount; func reauthenticate(_ id: String) async throws; func remove(_ id: String) async; func setActive(_ id: String); func reloadFromStore(); func accessToken(for id: String, forceRefresh: Bool) async throws -> String; func tokenProvider(for id: String) -> any AccessTokenProviding }`
  - Behavior: `accounts` are sorted by email. The access token is cached in memory until `expiresIn − 60s`. Concurrent `accessToken` calls for the same account share one in-flight refresh. `invalidGrant` → insert into `needsSignIn` and throw `GoogleAPIError.unauthenticated` (defined in Task 4; to avoid an ordering problem, create `Networking/GoogleAPIError.swift` here with at least `case unauthenticated`, and Task 4 adds the rest). `activeAccountID` is persisted in `defaults` under `"activeAccountID"`. If it's missing or stale, it falls back to the first account. `addAccount` with an existing `sub` replaces the stored refresh token and doesn't duplicate.

- [ ] **Step 1: Write the failing tests** (with a `FakeEndpoint` actor counting `refresh` calls, and a `FakeAuthenticator` returning a fixed callback URL built from the request's `state`, read from the URL it's given):

```swift
@MainActor @Suite struct AccountStoreTests {
    @Test func addAccountStoresRefreshTokenAndActivates() async throws { /* endpoint.exchange returns refresh "R1", idToken sub "42" email "a@b.co" */
        #expect(store.accounts.map(\.email) == ["a@b.co"]); #expect(store.activeAccountID == "42")
        #expect(try secure.loadAll() == [StoredAccount(account: .init(id: "42", email: "a@b.co", name: "A", pictureURL: nil), refreshToken: "R1")])
    }
    @Test func addingSameAccountTwiceReplacesToken() async throws { /* second exchange refresh "R2" same sub */
        #expect(store.accounts.count == 1); #expect(try secure.loadAll().first?.refreshToken == "R2")
    }
    @Test func accessTokenIsCachedUntilNearExpiry() async throws { /* refresh returns expiresIn 3600 */
        _ = try await store.accessToken(for: "42", forceRefresh: false); _ = try await store.accessToken(for: "42", forceRefresh: false)
        #expect(await endpoint.refreshCount == 1)
        clock.advance(3541) // past expiresIn - 60
        _ = try await store.accessToken(for: "42", forceRefresh: false); #expect(await endpoint.refreshCount == 2)
    }
    @Test func concurrentCallsShareOneRefresh() async throws {
        async let a = store.accessToken(for: "42", forceRefresh: false); async let b = store.accessToken(for: "42", forceRefresh: false)
        _ = try await (a, b); #expect(await endpoint.refreshCount == 1)
    }
    @Test func invalidGrantMarksOnlyThatAccount() async throws { /* two accounts "42","43"; refresh for "42" throws invalidGrant */
        await #expect(throws: GoogleAPIError.unauthenticated) { try await store.accessToken(for: "42", forceRefresh: false) }
        #expect(store.needsSignIn == ["42"]); _ = try await store.accessToken(for: "43", forceRefresh: false)
    }
    @Test func activeAccountRestoredFromDefaults() throws { /* defaults["activeAccountID"]="43", store has 42 & 43 */ #expect(store.activeAccountID == "43") }
    @Test func staleActiveFallsBackToFirst() throws { /* defaults "99" */ #expect(store.activeAccountID == "42") }
    @Test func removeDeletesAndRevokes() async throws { await store.remove("42"); #expect(try secure.loadAll().isEmpty); #expect(await endpoint.revoked == ["R1"]) }
    @Test func cancelledSignInLeavesStateUnchanged() async { /* authenticator throws .cancelled */
        await #expect(throws: AuthError.cancelled) { try await store.addAccount() }; #expect(store.accounts.isEmpty)
    }
}
```

- [ ] **Step 2: Run** `<Suite>` = `AccountStoreTests`. Expected: build FAIL.
- [ ] **Step 3: Implement** the files per Interfaces. The `now` closure is injected for the clock test; the test uses a small `TestClock` with `advance(_:)`.
- [ ] **Step 4: Run again.** Expected: 9 tests pass.
- [ ] **Step 5: Commit** `feat: add multi-account Google sign-in store`.

---

### Task 4: GoogleAPIClient and error mapping

**Files:**
- Create: `FirebaseAdmin/Networking/GoogleAPI.swift`, `HTTPTransport.swift`, `GoogleAPIClient.swift`. Modify: `GoogleAPIError.swift`
- Create (tests): `FirebaseAdminTests/Support/StubTransport.swift`, `FakeTokenProvider.swift`, `Fixture.swift`; `FirebaseAdminTests/Fixtures/error_service_disabled.json`, `error_permission_denied.json`; `FirebaseAdminTests/Networking/GoogleAPIClientTests.swift`

**Interfaces:**
- Consumes: `AccessTokenProviding` (Task 3).
- Produces:
  - `enum GoogleAPI: String, Sendable, CaseIterable { case firebaseManagement, analyticsData, crashlytics, fcm, bigQuery, cloudBilling }`
  - `enum QuotaMode: Sendable { case oauthClientProject, targetProject }`
  - `struct APIRequest: Sendable { var api: GoogleAPI; var method: String = "GET"; var url: URL; var body: Data? = nil; var targetProjectID: String? = nil }`
  - `protocol HTTPTransport: Sendable { func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) }`. `URLSessionTransport` is the live version.
  - `struct GoogleAPIClient: Sendable { init(transport: any HTTPTransport, tokens: any AccessTokenProviding, quotaModes: [GoogleAPI: QuotaMode] = [:]); func data(_ r: APIRequest) async throws -> Data; func decode<T: Decodable>(_ r: APIRequest, as: T.Type) async throws -> T }`
  - `enum GoogleAPIError: Error, Equatable, Sendable { case serviceDisabled(service: String, activationURL: URL?), permissionDenied(String), unauthenticated, notFound(String), quotaExceeded(String), invalidArgument(String), server(status: Int, message: String), network(String), decoding(String) }`
  - Shared `JSONDecoder.google` (default keys, no conversion) and `JSONEncoder.google`.
- Behavior: headers `Authorization: Bearer <token>` and `Content-Type: application/json` when there's a body. `x-goog-user-project: <targetProjectID>` only when `quotaModes[api] == .targetProject` and `targetProjectID != nil`. On a 401: call `accessToken(forceRefresh: true)` and retry once; a second 401 → `.unauthenticated`. Error body `{"error":{"code","message","status","details":[{"reason","metadata":{"service","activationUrl"}}]}}`: reason `SERVICE_DISABLED` → `.serviceDisabled`, status `PERMISSION_DENIED` → `.permissionDenied(message)`, 404 → `.notFound`, 429/`RESOURCE_EXHAUSTED` → `.quotaExceeded`, 400/`INVALID_ARGUMENT` → `.invalidArgument`, other → `.server`. `URLError` → `.network(localizedDescription)`.

- [ ] **Step 1: Write the fixtures.** `error_service_disabled.json` is a 403 body with `"status":"PERMISSION_DENIED"` and details reason `SERVICE_DISABLED`, `metadata.service = "analyticsdata.googleapis.com"`, `metadata.activationUrl = "https://console.developers.google.com/apis/api/analyticsdata.googleapis.com/overview?project=123"`. Then write the failing tests:

```swift
@Suite struct GoogleAPIClientTests {
    @Test func addsBearerAndNoQuotaHeaderByDefault() async throws {
        _ = try await client().data(.init(api: .crashlytics, url: URL(string: "https://x/y")!, targetProjectID: "p1"))
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer T1")
        #expect(transport.requests[0].value(forHTTPHeaderField: "x-goog-user-project") == nil)
    }
    @Test func quotaOverrideSendsTargetProject() async throws {
        _ = try await client(quota: [.crashlytics: .targetProject]).data(.init(api: .crashlytics, url: URL(string: "https://x/y")!, targetProjectID: "p1"))
        #expect(transport.requests[0].value(forHTTPHeaderField: "x-goog-user-project") == "p1")
    }
    @Test func retriesOnceAfter401WithForcedRefresh() async throws { /* stub: 401 then 200 */
        _ = try await client().data(req); #expect(tokens.forcedRefreshes == 1); #expect(transport.requests.count == 2)
    }
    @Test func second401IsUnauthenticated() async { /* 401, 401 */ await #expect(throws: GoogleAPIError.unauthenticated) { try await client().data(req) } }
    @Test func serviceDisabledParsed() async {
        await #expect(throws: GoogleAPIError.serviceDisabled(service: "analyticsdata.googleapis.com",
            activationURL: URL(string: "https://console.developers.google.com/apis/api/analyticsdata.googleapis.com/overview?project=123"))) { try await client(stub: 403, "error_service_disabled").data(req) }
    }
    @Test func permissionDeniedParsed() async { /* error_permission_denied.json message "The caller does not have permission" */ }
    @Test func notFoundAndQuota() async { /* 404 → .notFound, 429 → .quotaExceeded */ }
    @Test func offlineIsNetworkError() async { /* transport throws URLError(.notConnectedToInternet) → .network */ }
}
```

- [ ] **Step 2: Run** `<Suite>` = `GoogleAPIClientTests`. Expected: build FAIL.
- [ ] **Step 3: Implement** per Interfaces. `Fixture.data(_ name: String) -> Data` loads `<name>.json` from the test bundle using a `BundleToken` class. `StubTransport` is an actor-backed queue of `(status, Data)` responses that records requests.
- [ ] **Step 4: Run again.** Expected: all pass.
- [ ] **Step 5: Commit** `feat: add Google API client with error mapping`.

---

### Task 5: Firebase Management + Cloud Billing services, project search

**Files:**
- Create: `FirebaseAdmin/Projects/FirebaseModels.swift`, `FirebaseManagementService.swift`, `BillingService.swift`, `ProjectSearch.swift`
- Create (tests): fixtures `projects_page1.json` (2 projects incl. displayName `" Contoso Notification Token"`, `nextPageToken: "N"`), `projects_page2.json` (1 project, no token), `ios_apps.json`, `android_apps.json`, `analytics_details.json`, `billing_enabled.json`, `billing_disabled.json`; `FirebaseAdminTests/Projects/ManagementServiceTests.swift`, `ProjectSearchTests.swift`

**Interfaces:**
- Consumes: `GoogleAPIClient`, `APIRequest`, `GoogleAPIError` (Task 4).
- Produces:
  - `struct FirebaseProject: Identifiable, Hashable, Codable, Sendable { let id: String /* projectId */; let number: String; let displayName: String /* trimmed */ }`
  - `enum AppPlatform: String, Codable, Sendable { case ios, android }`
  - `struct ProjectApp: Identifiable, Hashable, Sendable { let id: String /* appId e.g. 1:123:ios:abc */; let displayName: String; let identifier: String /* bundleId/packageName */; let platform: AppPlatform }`
  - `struct AnalyticsLink: Hashable, Sendable { let propertyID: String /* numeric, "properties/" stripped */; let streams: [AnalyticsStream] }`, `struct AnalyticsStream: Hashable, Sendable { let streamID: String; let appID: String? }`
  - `enum BillingStatus: Hashable, Sendable { case noBilling, billed(accountID: String), unknown; func ledgerKey(projectID: String) -> String; var canCharge: Bool { get } }`. Ledger key: `billed` → `"billingAccounts/<id>"`, `noBilling` → `"sandbox:<projectID>"`, `unknown` → `"unknown:<projectID>"`. `canCharge` is false only for `noBilling`.
  - `struct FirebaseManagementService: Sendable { let client: GoogleAPIClient; func listProjects() async throws -> [FirebaseProject]; func listApps(projectID: String) async throws -> [ProjectApp]; func analyticsLink(projectID: String) async throws -> AnalyticsLink? }`. Base `https://firebase.googleapis.com/v1beta1`. `listProjects` uses `pageSize=100` and follows `nextPageToken`. `listApps` merges `/iosApps` + `/androidApps`, sorted by platform (ios first) then displayName. `analyticsLink` returns nil on `.notFound`.
  - `struct BillingService: Sendable { let client: GoogleAPIClient; func status(projectID: String) async -> BillingStatus }` (`https://cloudbilling.googleapis.com/v1/projects/{id}/billingInfo`). Any error → `.unknown`. `billingAccountName "billingAccounts/0X-Y"` → `.billed(accountID: "0X-Y")`.
  - `enum ProjectSearch { static func filter(_ p: [FirebaseProject], query: String) -> [FirebaseProject] }`: case- and diacritic-insensitive match on displayName or id, sorted with `localizedStandardCompare` on displayName.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ManagementServiceTests {
    @Test func listProjectsFollowsPagesAndTrimsNames() async throws {
        let p = try await service(stubs: ["projects_page1", "projects_page2"]).listProjects()
        #expect(p.count == 3); #expect(p.contains { $0.displayName == "Contoso Notification Token" })
        #expect(transport.requests[1].url!.query!.contains("pageToken=N"))
    }
    @Test func listAppsMergesAndSorts() async throws { /* ios_apps + android_apps */ #expect(apps.map(\.platform) == [.ios, .android]) }
    @Test func analyticsLinkStripsPropertyPrefix() async throws { #expect(link?.propertyID == "123456789") }
    @Test func analyticsLinkNilWhenNotLinked() async throws { /* 404 */ #expect(link == nil) }
    @Test func billingStatusMapping() async { /* enabled → .billed("01AB23-CDEF45-678901"); disabled → .noBilling; 403 → .unknown */ }
    @Test func ledgerKeys() {
        #expect(BillingStatus.billed(accountID: "X").ledgerKey(projectID: "p") == "billingAccounts/X")
        #expect(BillingStatus.noBilling.ledgerKey(projectID: "p") == "sandbox:p")
        #expect(BillingStatus.unknown.ledgerKey(projectID: "p") == "unknown:p")
    }
}
@Suite struct ProjectSearchTests {
    @Test func matchesNameOrIDCaseInsensitive() {
        let all = [FirebaseProject(id: "northwind-notification-token", number: "1", displayName: "Northwind Notification Token"),
                   FirebaseProject(id: "contoso-notification-token", number: "2", displayName: "Contoso Notification Token")]
        #expect(ProjectSearch.filter(all, query: "northwind").map(\.id) == ["northwind-notification-token"])
        #expect(ProjectSearch.filter(all, query: "CONTOSO-NOTIF").count == 1)
        #expect(ProjectSearch.filter(all, query: "  ").map(\.displayName) == ["Contoso Notification Token", "Northwind Notification Token"])
    }
}
```

- [ ] **Step 2: Run** both suites. Expected: build FAIL.
- [ ] **Step 3: Implement** per Interfaces. Trim display names with `.trimmingCharacters(in: .whitespacesAndNewlines)`. If a display name is empty, fall back to the project ID.
- [ ] **Step 4: Run.** Expected: all pass.
- [ ] **Step 5: Commit** `feat: add Firebase Management and Cloud Billing services`.

---

### Task 6: Diagnostics spike (CHECKPOINT: needs the owner)

Prove the spec's risk list with real tokens before building UI. This screen stays in the app (opened from the Usage screen in Task 13) as a troubleshooting tool.

**Files:**
- Create: `FirebaseAdmin/App/AppServices.swift`, `FirebaseAdmin/Diagnostics/DiagnosticsRunner.swift`, `DiagnosticsView.swift`. Modify: `RootView.swift` (temporary: account list + "Add account" + `DiagnosticsView`)
- Test: `FirebaseAdminTests/Diagnostics/DiagnosticsRunnerTests.swift`

**Interfaces:**
- Consumes: Tasks 3–5.
- Produces:
  - `@MainActor @Observable final class AppServices { let accounts: AccountStore; var quotaModes: [GoogleAPI: QuotaMode]; func client(for accountID: String) -> GoogleAPIClient; var management: FirebaseManagementService { get } /* active account */; var billing: BillingService { get } }`. This is injected through `.environment(appServices)`. `quotaModes` is loaded from `UserDefaults` key `"quotaModes"` (JSON) so the spike's outcome can be applied without code changes. The default is empty (all `.oauthClientProject`).
  - `struct DiagnosticCheck: Identifiable, Sendable { let id: String; let title: String; var outcome: Outcome; enum Outcome: Sendable, Equatable { case pending, passed(String), failed(String) } }`
  - `struct DiagnosticsRunner: Sendable { func run(projectID: String, services: …) async -> [DiagnosticCheck] }`. Checks, in order:
    1. `management`: list apps.
    2. `analytics`: `analyticsLink`, then a minimal `runReport` (`activeUsers`, `7daysAgo`–`yesterday`).
    3. `crashlytics-default` and `crashlytics-targetProject`: `GET …/v1alpha/projects/{number}/apps/{firstAppId}/reports/topIssues?page_size=1` with each quota mode.
    4. `fcm`: `messages:send` with `validate_only: true`, topic `diagnostics`, title "Diagnostics".
    5. `billing`.
    6. `bigquery`: list `firebase_performance` tables; for the first table, `GET …/tables/{t}` and report `timePartitioning` and top-level schema field names.

    Each passed outcome includes a short summary. **Raw response bodies are written to `Documents/diagnostics/<check>.json`** for fixture capture.

- [ ] **Step 1: Write a failing test** with stubbed transport: all endpoints 200 → six `.passed` outcomes (plus both crashlytics variants), and a `serviceDisabled` on analytics → that check is `.failed` containing `"analyticsdata.googleapis.com"` while the rest still run.
- [ ] **Step 2: Run** `<Suite>` = `DiagnosticsRunnerTests`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: STOP. Owner run.** Ask the owner for the OAuth client ID, put it into `Config/Local.xcconfig` (`GOOGLE_CLIENT_ID`, `GOOGLE_REVERSED_CLIENT_ID`), build and run on iPhone 17 Pro (`<simulator-id>`), and ask the owner to add an account and run Diagnostics on one `*-notification-token` project (and one project with Performance export if one exists). Collect the results.
- [ ] **Step 6: Act on the results:**
  - Crashlytics passes only with `targetProject` → set the default `quotaModes[.crashlytics] = .targetProject` in `AppServices`.
  - Crashlytics fails both ways → **stop and tell the owner**. The spec's fallback (Crashes via BigQuery) changes Task 10, so re-plan that task with them.
  - FCM or Analytics fails while the API is enabled → the same rule as Crashlytics (try `targetProject`, otherwise stop).
  - Copy sanitized response bodies into `FirebaseAdminTests/Fixtures/live_*.json`: replace project IDs with `demo-project`, numbers with `123`, and trim arrays to ≤3 items. Note the BigQuery partition field and schema names in the commit message body. Tasks 10 and 11 use these.
- [ ] **Step 7: Commit** `feat: add diagnostics checks for Google APIs`.

---

### Task 7: Persistence (SwiftData + CloudKit) and usage ledger

**Files:**
- Create: `FirebaseAdmin/Persistence/Models.swift`, `PersistenceController.swift`, `Deduplicator.swift`; `FirebaseAdmin/Usage/UsageLedger.swift`
- Test: `FirebaseAdminTests/Persistence/DeduplicatorTests.swift`, `FirebaseAdminTests/Usage/UsageLedgerTests.swift`

**Interfaces:**
- Produces (`@Model` classes, every property defaulted):
  - `FavoriteProject { accountEmail: String = ""; projectID: String = ""; displayName: String = ""; createdAt: Date = .now }`
  - `RecentProject { accountEmail = ""; projectID = ""; displayName = ""; lastOpened: Date = .now; lastSection: String = "analytics" }`
  - `SavedTopic { projectID = ""; name = ""; createdAt: Date = .now }`
  - `SentMessage { projectID = ""; sentAt: Date = .now; targetKind = ""; targetValue = ""; title = ""; body = ""; messageName: String? = nil; errorText: String? = nil; validateOnly = false }`
  - `UsageEntry { ledgerKey = ""; monthKey = ""; bytesBilled: Int64 = 0; projectID = ""; date: Date = .now }`
  - `enum PersistenceController { static func makeContainer(inMemory: Bool) throws -> ModelContainer }`. When not in memory, it uses `ModelConfiguration(cloudKitDatabase: .automatic)`; in memory uses `.none`. `FirebaseAdminApp` uses `inMemory: true` when `ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil`.
  - `enum Deduplicator { static func run(in context: ModelContext) throws }`. Favorites keep the earliest `createdAt` per (accountEmail, projectID). Recents keep the latest `lastOpened` per (accountEmail, projectID). SavedTopics keep the earliest per (projectID, name). Called on launch and on `scenePhase == .active`.
  - `enum UsageLedger { static func monthKey(for date: Date) -> String /* "yyyy-MM" in America/Los_Angeles */; static func monthToDate(ledgerKey: String, at date: Date, in context: ModelContext) throws -> Int64; static func record(ledgerKey: String, projectID: String, bytes: Int64, at date: Date, in context: ModelContext) throws }`

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct UsageLedgerTests {
    @Test func monthKeyUsesPacificTime() {
        #expect(UsageLedger.monthKey(for: iso("2026-12-01T07:59:00Z")) == "2026-11")
        #expect(UsageLedger.monthKey(for: iso("2026-12-01T08:00:00Z")) == "2026-12")
        #expect(UsageLedger.monthKey(for: iso("2026-07-01T06:59:00Z")) == "2026-06") // PDT, UTC-7
    }
    @MainActor @Test func monthToDateSumsOnlyMatchingKeyAndMonth() throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p1", bytes: 100, at: iso("2026-11-02T12:00:00Z"), in: ctx)
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p2", bytes: 50, at: iso("2026-11-20T12:00:00Z"), in: ctx)
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p1", bytes: 999, at: iso("2026-10-31T12:00:00Z"), in: ctx)
        try UsageLedger.record(ledgerKey: "sandbox:p3", projectID: "p3", bytes: 7, at: iso("2026-11-02T12:00:00Z"), in: ctx)
        #expect(try UsageLedger.monthToDate(ledgerKey: "billingAccounts/A", at: iso("2026-11-27T12:00:00Z"), in: ctx) == 150)
    }
}
@MainActor @Suite struct DeduplicatorTests {
    @Test func keepsEarliestFavoriteAndLatestRecent() throws { /* insert 2 favorites same key (createdAt t1<t2), 2 recents (lastOpened t1<t2), 2 topics same name */
        #expect(favorites.count == 1 && favorites[0].createdAt == t1); #expect(recents.count == 1 && recents[0].lastOpened == t2); #expect(topics.count == 1)
    }
    @Test func differentAccountsAreNotDuplicates() throws { /* same projectID, emails a/b */ #expect(favorites.count == 2) }
}
```

- [ ] **Step 2: Run** both suites. Expected: build FAIL. **Step 3: Implement** per Interfaces, and wire `.modelContainer(...)` into `FirebaseAdminApp`. **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** `feat: add synced SwiftData models and usage ledger`.

---

### Task 8: App shell — accounts, project list, project detail frame

**Files:**
- Create: `FirebaseAdmin/Shared/DateRangeOption.swift`, `LoadState.swift`, `LoadCoordinator.swift`, `ErrorPresentation.swift`, `ErrorStateView.swift`; `FirebaseAdmin/Projects/ProjectListView.swift`, `ProjectListModel.swift`, `AccountSwitcherMenu.swift`, `ProjectDetailView.swift`, `AppPicker.swift`. Modify: `RootView.swift` (replace the temporary UI; Diagnostics is reachable later from Usage)
- Test: `FirebaseAdminTests/Shared/LoadCoordinatorTests.swift`, `ErrorPresentationTests.swift`, `DateRangeOptionTests.swift`

**Interfaces:**
- Consumes: Tasks 3–7.
- Produces:
  - `enum DateRangeOption: Int, CaseIterable, Sendable { case last7 = 7, last28 = 28, last90 = 90; var analyticsCurrent: (start: String, end: String); var analyticsPrevious: (start: String, end: String); func interval(now: Date) -> (start: Date, end: Date) }`. Analytics: current `"\(n)daysAgo"`–`"yesterday"`, previous `"\(2n)daysAgo"`–`"\(n+1)daysAgo"`. `interval(now:)` returns `now − n days + 5 minutes` … `now`. The 5-minute margin keeps a 90-day Crashlytics start strictly inside the API's 90-day limit.
  - `enum LoadState<Value: Sendable>: Sendable { case idle, loading, loaded(Value), failed(GoogleAPIError) }`
  - `@MainActor final class LoadCoordinator<Key: Hashable & Sendable, Value: Sendable> { private(set) var state: LoadState<Value>; func load(key: Key, _ work: @Sendable () async throws -> Value) async }`. If `key` changes before `work` finishes, the stale result is dropped and the previous in-flight task is cancelled. Non-`GoogleAPIError` errors are wrapped as `.network(String(describing:))`. `CancellationError` doesn't change state. Every loader in Tasks 9–12 uses this.
  - `struct ErrorPresentation: Equatable { let title: String; let message: String; let actionTitle: String?; let actionURL: URL?; init(_ e: GoogleAPIError, accountEmail: String) }`. Service names map from hosts: `analyticsdata` → "Google Analytics Data API", `firebasecrashlytics` → "Firebase Crashlytics API", `fcm` → "Firebase Cloud Messaging API", `bigquery` → "BigQuery API", `firebase` → "Firebase Management API", `cloudbilling` → "Cloud Billing API".
  - `ErrorStateView(error: GoogleAPIError, retry: () -> Void)` uses `ErrorPresentation` plus `openURL`. `.unauthenticated` shows "Sign in again", which calls `AccountStore.reauthenticate`.
  - `@MainActor @Observable final class ProjectListModel { var searchText: String; private(set) var projects: LoadState<[FirebaseProject]>; func load(using: FirebaseManagementService, accountID: String) async; func visible() -> [FirebaseProject] }`. It uses `LoadCoordinator` keyed by accountID and `ProjectSearch.filter`.
  - `enum ProjectSection: String, CaseIterable { case analytics, performance, crashes, messaging }`
- Layout (per spec):
  - `NavigationSplitView`. The sidebar toolbar has the `AccountSwitcherMenu` (avatar via `AsyncImage`, accounts with a checkmark, "Needs sign-in" badge, "Add account…", "Sign out of <email>"), and a gauge button for Usage (destination stubbed until Task 13). Sidebar sections Favorites / Recent (10 most recent) / All projects (n), with `.searchable`; swipe and context menu toggle the favorite.
  - Detail: `ProjectDetailView(project:)` has a segmented `Picker` over `ProjectSection`, restored from and saved to `RecentProject.lastSection`; it upserts `RecentProject` on appear. It also has a shared `DateRangeOption` picker in the toolbar and `AppPicker` (shown only when there's more than one app). Section bodies are placeholders until Tasks 9–12.
  - An empty account state shows a centered "Add a Google account" button. Switching accounts clears the selection.
  - `.refreshable` on the project list and on every section body (Tasks 9–12 hook their loader's reload into it).
  - On `scenePhase == .active`: `AccountStore.reloadFromStore()` (picks up accounts that arrived through iCloud Keychain) and `Deduplicator.run`.

- [ ] **Step 1: Write the failing tests**

```swift
@MainActor @Suite struct LoadCoordinatorTests {
    @Test func staleResultIsDropped() async {
        let c = LoadCoordinator<String, Int>()
        let slow = Task { await c.load(key: "A") { try await Task.sleep(for: .milliseconds(200)); return 1 } }
        try? await Task.sleep(for: .milliseconds(20))
        await c.load(key: "B") { 2 }
        await slow.value
        guard case .loaded(2) = c.state else { Issue.record("expected B's value, got \(c.state)"); return }
    }
    @Test func errorsMapToGoogleAPIError() async { await c.load(key: "A") { throw GoogleAPIError.notFound("x") }; /* state == .failed(.notFound("x")) */ }
}
@Suite struct ErrorPresentationTests {
    @Test func serviceDisabled() {
        let p = ErrorPresentation(.serviceDisabled(service: "bigquery.googleapis.com", activationURL: URL(string: "https://e")), accountEmail: "a@b.co")
        #expect(p.title == "BigQuery API isn't turned on"); #expect(p.actionTitle == "Turn on in Cloud Console"); #expect(p.actionURL == URL(string: "https://e"))
    }
    @Test func permissionDenied() {
        #expect(ErrorPresentation(.permissionDenied("x"), accountEmail: "a@b.co").message == "Your account a@b.co doesn't have access to this on this project.")
    }
    @Test func unauthenticated() { #expect(ErrorPresentation(.unauthenticated, accountEmail: "a@b.co").actionTitle == "Sign in again") }
}
@Suite struct DateRangeOptionTests {
    @Test func analyticsStrings() {
        #expect(DateRangeOption.last28.analyticsCurrent == ("28daysAgo", "yesterday"))
        #expect(DateRangeOption.last28.analyticsPrevious == ("56daysAgo", "29daysAgo"))
    }
    @Test func ninetyDayIntervalIsInsideLimit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000); let i = DateRangeOption.last90.interval(now: now)
        #expect(now.timeIntervalSince(i.start) == 90*86400 - 300)
    }
}
```

- [ ] **Step 2: Run** the three suites. Expected: build FAIL. **Step 3: Implement** per Interfaces and Layout. **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Manual check on iPad Pro 13-inch (M5) and iPhone 17 Pro:** sign in, search "northwind", favorite a project, switch accounts, relaunch, and confirm the last section is restored. Take screenshots.
- [ ] **Step 6: Commit** `feat: add account switcher, project list and detail shell`.

---

### Task 9: Analytics section (with quota)

**Files:**
- Create: `FirebaseAdmin/Analytics/AnalyticsModels.swift`, `AnalyticsService.swift`, `AnalyticsLoader.swift`, `AnalyticsView.swift`
- Test: `FirebaseAdminTests/Analytics/AnalyticsServiceTests.swift`; fixtures `ga_kpis.json` (two date-range rows), `ga_daily.json`, `ga_events.json` (each with `propertyQuota`)

**Interfaces:**
- Consumes: `AnalyticsLink`, `DateRangeOption`, `GoogleAPIClient`, `LoadCoordinator`.
- Produces:
  - `struct RunReportRequest: Encodable` (dateRanges, dimensions, metrics, dimensionFilter?, orderBys?, limit?, `returnPropertyQuota: true`)
  - `struct PropertyQuota: Decodable, Sendable, Equatable { struct Status: Decodable, Sendable, Equatable { let consumed: Int; let remaining: Int }; let tokensPerDay: Status?; let tokensPerHour: Status?; var lowestRemainingFraction: Double? { get }; var isLow: Bool { get } /* < 0.20 */ }`
  - `struct KPI: Identifiable, Sendable, Equatable { let id: String; let title: String; let value: Double; let previous: Double?; var change: Double? { get } /* (value-previous)/previous, nil if previous is 0 or nil */ }`
  - `struct AnalyticsOverview: Sendable { let kpis: [KPI]; let dailyActiveUsers: [DailyPoint]; let topEvents: [NamedCount]; let platforms: [NamedCount]; let appVersions: [NamedCount]; let countries: [NamedCount]; let quota: PropertyQuota? }`, `struct DailyPoint { let date: Date; let value: Int }`, `struct NamedCount { let name: String; let count: Int }`
  - `struct AnalyticsService: Sendable { func overview(propertyID: String, range: DateRangeOption, streamID: String?) async throws -> AnalyticsOverview }`. Six `runReport` calls run concurrently: KPIs (two date ranges, metrics `activeUsers,newUsers,sessions,userEngagementDuration,eventCount`); daily (`date` × `activeUsers`, ordered by date); events (`eventName` × `eventCount`, desc, limit 10); `platform`; `appVersion` (limit 10); `country` (limit 10). The stream filter is `dimensionFilter.filter{fieldName:"streamId", stringFilter{value}}`. The KPI "Avg. engagement time" = `userEngagementDuration / activeUsers` in seconds. The quota comes from the response with the lowest remaining. The URL is `https://analyticsdata.googleapis.com/v1beta/properties/{id}:runReport`.
  - `static func parseKPIs(_ data: Data) throws -> [KPI]`: rows with dimension value `date_range_0` are current and `date_range_1` previous.
- View: KPI tiles with a colored ▲/▼ change; a Swift Charts line for daily active users; lists for events, platforms, versions and countries; a stream `Picker` ("All streams" + streams mapped to app names); a banner when `quota.isLow` ("Analytics quota for this property is running low: N% of today's tokens left."); a "Analytics isn't linked for this project" empty state when `analyticsLink == nil`.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct AnalyticsServiceTests {
    @Test func kpiRequestBody() throws {
        let body = try JSONSerialization.jsonObject(with: AnalyticsService.kpiRequest(range: .last28, streamID: "s1").encoded()) as! [String: Any]
        let ranges = body["dateRanges"] as! [[String: String]]
        #expect(ranges == [["startDate": "28daysAgo", "endDate": "yesterday"], ["startDate": "56daysAgo", "endDate": "29daysAgo"]])
        #expect((body["metrics"] as! [[String: String]]).map { $0["name"]! } == ["activeUsers", "newUsers", "sessions", "userEngagementDuration", "eventCount"])
        #expect(body["returnPropertyQuota"] as? Bool == true)
        #expect(((body["dimensionFilter"] as! [String: Any])["filter"] as! [String: Any])["fieldName"] as? String == "streamId")
    }
    @Test func parseKPIsSplitsDateRanges() throws {
        let k = try AnalyticsService.parseKPIs(Fixture.data("ga_kpis"))  // fixture: activeUsers 200 vs 100, userEngagementDuration 6000
        #expect(k.first { $0.id == "activeUsers" }?.change == 1.0)
        #expect(k.first { $0.id == "avgEngagement" }?.value == 30)
    }
    @Test func kpiChangeNilWhenPreviousZero() { #expect(KPI(id: "x", title: "x", value: 5, previous: 0).change == nil) }
    @Test func quotaLowThreshold() {
        #expect(PropertyQuota(tokensPerDay: .init(consumed: 170_000, remaining: 30_000), tokensPerHour: nil).isLow)   // 15% left
        #expect(!PropertyQuota(tokensPerDay: .init(consumed: 100_000, remaining: 100_000), tokensPerHour: nil).isLow)
    }
    @Test func overviewIssuesSixRequestsToRunReport() async throws { /* stub 6 responses */
        #expect(transport.requests.count == 6); #expect(transport.requests.allSatisfy { $0.url!.absoluteString == "https://analyticsdata.googleapis.com/v1beta/properties/123:runReport" })
    }
}
```

- [ ] **Step 2: Run** `AnalyticsServiceTests`. Expected: FAIL. **Step 3: Implement** the service, loader (`LoadCoordinator` keyed by `(propertyID, range, streamID)`) and view. **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Manual check** on iPhone 17 Pro with a real project: the numbers roughly match the Firebase console for the same range.
- [ ] **Step 6: Commit** `feat: add Analytics section with quota warning`.

---

### Task 10: Crashes section (Crashlytics v1alpha)

**Files:**
- Create: `FirebaseAdmin/Crashes/CrashlyticsModels.swift`, `CrashlyticsService.swift`, `CrashesLoader.swift`, `CrashesView.swift`, `IssueDetailView.swift`
- Test: `FirebaseAdminTests/Crashes/CrashlyticsServiceTests.swift`, using the `live_crashlytics_*.json` fixtures from Task 6 (topIssues, topVersions, issue, events)

**Interfaces:**
- Consumes: `ProjectApp`, `FirebaseProject.number`, `DateRangeOption`, `GoogleAPIClient`.
- Produces:
  - `enum CrashReport: String { case topIssues, topVersions, topOperatingSystems, topAppleDevices, topAndroidDevices }`
  - `struct CrashIssue: Identifiable, Sendable, Hashable { let id: String; let title: String; let subtitle: String?; let errorType: ErrorType; let eventsCount: Int; let impactedUsers: Int; let firstSeenVersion: String?; let lastSeenVersion: String?; enum ErrorType: String { case fatal = "FATAL", nonFatal = "NON_FATAL", anr = "ANR", unknown } }`
  - `struct CrashEvent: Sendable { let eventTime: Date?; let appVersion: String?; let device: String?; let osVersion: String?; let stackTrace: String }`
  - `struct CrashlyticsService: Sendable { static func reportURL(projectNumber: String, appID: String, report: CrashReport, range: DateRangeOption, now: Date, pageSize: Int = 25) -> URL; func topIssues(...) async throws -> [CrashIssue]; func breakdown(_ report: CrashReport, ...) async throws -> [NamedCount]; func issue(projectNumber:appID:issueID:) async throws -> CrashIssue; func latestEvent(projectNumber:appID:issueID:range:now:) async throws -> CrashEvent? }`. Base `https://firebasecrashlytics.googleapis.com/v1alpha`. The query params are exactly `filter.interval.start_time` / `filter.interval.end_time` (RFC 3339 with `Z`), `page_size`, and `filter.issue.id` for events. Device breakdown uses `topAppleDevices` for iOS apps and `topAndroidDevices` for Android apps.
  - Decoding is lenient: every field is optional in the DTOs and mapped to the domain types above. **Field names must match the Task 6 live fixtures**; where the fixture disagrees with any name assumed here, the fixture wins.
  - `stackTrace` is built from the event's thread/exception frames as `"<symbol> — <file>:<line>"` lines, with the crashed thread first. Check the exact structure against the fixture.
- View: issues list (title, subtitle, events, users, colored badge for Fatal / Non-fatal / ANR, version span); a top versions and devices strip; a "No crashes in this period 🎉" empty state. Issue detail shows counts, versions, and the latest event's stack trace in a horizontally scrollable `Text` with `.monospaced()`, `.textSelection(.enabled)` and a Copy button.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct CrashlyticsServiceTests {
    @Test func reportURLHasExactParams() {
        let now = ISO8601DateFormatter().date(from: "2026-11-27T12:00:00Z")!
        let u = CrashlyticsService.reportURL(projectNumber: "123", appID: "1:123:ios:abc", report: .topIssues, range: .last7, now: now)
        let c = URLComponents(url: u, resolvingAgainstBaseURL: false)!
        #expect(c.path == "/v1alpha/projects/123/apps/1:123:ios:abc/reports/topIssues")
        #expect(c.queryItems?.first { $0.name == "filter.interval.start_time" }?.value == "2026-11-20T12:05:00Z")
        #expect(c.queryItems?.first { $0.name == "filter.interval.end_time" }?.value == "2026-11-27T12:00:00Z")
        #expect(c.queryItems?.first { $0.name == "page_size" }?.value == "25")
    }
    @Test func decodesTopIssuesFixture() throws { let i = try CrashlyticsService.parseIssues(Fixture.data("live_crashlytics_topIssues")); #expect(!i.isEmpty); #expect(i[0].eventsCount > 0) }
    @Test func unknownErrorTypeIsTolerated() throws { /* inline JSON with errorType "SOMETHING_NEW" → .unknown */ }
    @Test func deviceReportFollowsPlatform() { /* android app → topAndroidDevices in path */ }
    @Test func stackTraceFromEventFixture() throws { #expect(try CrashlyticsService.parseEvents(Fixture.data("live_crashlytics_events")).first?.stackTrace.isEmpty == false) }
}
```

- [ ] **Step 2: Run** `CrashlyticsServiceTests`. Expected: FAIL. **Step 3: Implement.** The loader is keyed by `(appID, range)`. **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Manual check** against the Firebase console for one app: the top issue's title and event count match.
- [ ] **Step 6: Commit** `feat: add Crashlytics section`.

---

### Task 11: Performance section with cost guard

**Files:**
- Create: `FirebaseAdmin/Usage/CostPolicy.swift`, `CostGuard.swift`, `UsageSettings.swift`; `FirebaseAdmin/Performance/BigQueryService.swift`, `PerformanceQueries.swift`, `PerformanceModels.swift`, `PerformanceLoader.swift`, `PerformanceView.swift`
- Test: `FirebaseAdminTests/Usage/CostGuardTests.swift`, `FirebaseAdminTests/Performance/BigQueryServiceTests.swift`, `PerformanceQueriesTests.swift`; fixtures `bq_tables.json`, `bq_table_meta.json` (from the Task 6 live capture), `bq_dryrun.json`, `bq_query_complete.json`, `bq_query_pending.json`, `bq_get_results.json`

**Interfaces:**
- Consumes: `BillingStatus`, `UsageLedger`, `ProjectApp`, `DateRangeOption`, `GoogleAPIClient`, `LoadCoordinator`.
- Produces:
  - `struct CostPolicy: Sendable, Equatable { var freeTierBytes: Int64 = 1_099_511_627_776; var pricePerTiB: Decimal = 6.25; var maxBytesBilledPerQuery: Int64 = 10_000_000_000; var warnFraction: Double = 0.8 }`. `UsageSettings` stores `pricePerTiB` and `maxBytesBilledPerQuery` in `UserDefaults` (keys `"pricePerTiB"`, `"maxBytesBilledPerQuery"`) and exposes `var policy: CostPolicy`.
  - `enum CostDecision: Equatable, Sendable { case proceed, proceedWithWarning(usedFractionAfter: Double), needsConfirmation(estimatedCostUSD: Decimal, usedFractionAfter: Double), blockedOverPerQueryLimit(estimatedBytes: Int64, limit: Int64), sandboxLimitReached }`
  - `enum CostGuard { static func billableBytes(_ processed: Int64) -> Int64; static func evaluate(queryEstimates: [Int64], monthToDate: Int64, billing: BillingStatus, policy: CostPolicy) -> CostDecision; static func costUSD(bytes: Int64, pricePerTiB: Decimal) -> Decimal }`
    - `billableBytes` = `max(processed, 10 MiB)` rounded **up** to a whole MiB (1 MiB = 1,048,576).
    - Rules, in order: any single estimate > `maxBytesBilledPerQuery` → `blockedOverPerQueryLimit`. `after = monthToDate + Σ billableBytes`. With `.noBilling`: `after > free` → `sandboxLimitReached`; `after ≥ warnFraction·free` → warning; else proceed. With `billed` / `unknown`: `after > free` → `needsConfirmation(cost of (after − max(monthToDate, free)))`; `after ≥ warnFraction·free` → warning; else proceed.
  - `struct BigQueryService: Sendable { func performanceTables(projectID: String) async throws -> [String]? /* nil when dataset firebase_performance is missing (404) */; func partitionColumn(projectID: String, table: String) async throws -> String /* timePartitioning.field ?? "_PARTITIONTIME" */; func dryRun(projectID: String, sql: String) async throws -> Int64; func run(projectID: String, sql: String, maxBytesBilled: Int64) async throws -> QueryResult }`. Endpoints: `GET https://bigquery.googleapis.com/bigquery/v2/projects/{p}/datasets/firebase_performance/tables`, `GET …/tables/{t}`, `POST …/projects/{p}/queries` with `{"query", "useLegacySql": false, "dryRun"?, "maximumBytesBilled": "<string>", "timeoutMs": 20000}`. If `jobComplete == false`, poll `GET …/projects/{p}/queries/{jobId}?location={loc}&timeoutMs=20000` up to 5 times. Every BigQuery `APIRequest` sets `targetProjectID: projectID`; jobs run in the client project per the spec.
  - `struct QueryResult: Sendable { let rows: [[String?]]; let bytesBilled: Int64 }`. `bytesBilled` = `totalBytesBilled` if present, else the dry-run estimate passed in by the loader.
  - `enum PerformanceQueries { static func tableName(for app: ProjectApp) -> String; static func appStart(table: String, partitionColumn: String, days: Int) -> String; static func network(...) -> String; static func screens(...) -> String; static func customTraces(...) -> String }`. `tableName`: identifier with `.` → `_`, then `_IOS` or `_ANDROID`. Every query references `` `firebase_performance.<table>` `` and includes a partition predicate on `partitionColumn` covering the last `days` days. Column names come from the Task 6 schema capture (expected: `event_type`, `event_name`, `trace_info.duration_us`, `trace_info.screen_info.slow_frame_ratio`, `trace_info.screen_info.frozen_frame_ratio`, `network_info.response_code`, `network_info.time_to_response_completed_us`). App start = `event_type='DURATION_TRACE' AND event_name='_app_start'`, p50/p90 per day via `APPROX_QUANTILES(x, 100)[OFFSET(50|90)]`. Network = `NETWORK_REQUEST` grouped by `event_name`, top 25 by count, with p50/p90 and success rate (`response_code` 200–399). Screens = `SCREEN_TRACE` grouped by name, top 25, average slow and frozen ratio. Custom traces = `DURATION_TRACE` with `event_name NOT LIKE '\\_%'`, top 25.
  - `@MainActor @Observable final class PerformanceLoader { enum Phase { case checking, exportMissing, noTableForApp, needsConfirmation(CostDecision, run: () -> Void), blocked(CostDecision), loaded(PerformanceReport, warning: CostDecision?), failed(GoogleAPIError) } }`. Flow: tables → table for app → partition column → **dry-run all 4** → `BillingService.status` → `UsageLedger.monthToDate(ledgerKey:)` → `CostGuard.evaluate` → (confirm if needed) → run 4 → `UsageLedger.record` once per query with its `bytesBilled`. It's keyed by `(appID, range)` through `LoadCoordinator`.
- View: setup card (verbatim headline "Performance data needs BigQuery export", body from the spec, button linking to `https://console.firebase.google.com/project/<id>/settings/integrations/bigquery`); a cost banner on warning ("This month: X of 1 TiB free BigQuery usage (Y%). Totals count only this app's queries."); a confirmation sheet showing the estimated cost formatted as USD with "Run anyway" / "Cancel"; a blocked card explaining the per-query limit with a link to Usage settings; charts and lists for the 4 reports; a footnote showing bytes scanned for this load.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct CostGuardTests {
    let tib: Int64 = 1_099_511_627_776, mib: Int64 = 1_048_576
    @Test func billableBytesMinimumAndRounding() {
        #expect(CostGuard.billableBytes(0) == 10 * mib); #expect(CostGuard.billableBytes(10 * mib + 1) == 11 * mib)
    }
    @Test func proceedUnderWarning() { #expect(CostGuard.evaluate(queryEstimates: [100 * mib], monthToDate: 0, billing: .billed(accountID: "A"), policy: .init()) == .proceed) }
    @Test func warnAtEightyPercent() {
        guard case .proceedWithWarning = CostGuard.evaluate(queryEstimates: [10 * mib], monthToDate: Int64(Double(tib) * 0.8), billing: .billed(accountID: "A"), policy: .init()) else { Issue.record(); return }
    }
    @Test func confirmationCostsOnlyTheOverage() {
        // mtd = free - 512 GiB, query 1 TiB → overage 512 GiB = 0.5 TiB → $3.125
        let d = CostGuard.evaluate(queryEstimates: [tib], monthToDate: tib - tib / 2, billing: .unknown, policy: .init(maxBytesBilledPerQuery: 2 * tib))
        guard case .needsConfirmation(let usd, _) = d else { Issue.record(); return }; #expect(usd == Decimal(string: "3.125"))
    }
    @Test func sandboxNeverAsksToPay() { #expect(CostGuard.evaluate(queryEstimates: [tib], monthToDate: tib / 2, billing: .noBilling, policy: .init(maxBytesBilledPerQuery: 2 * tib)) == .sandboxLimitReached) }
    @Test func perQueryLimitWinsFirst() { #expect(CostGuard.evaluate(queryEstimates: [11_000_000_000], monthToDate: 0, billing: .noBilling, policy: .init()) == .blockedOverPerQueryLimit(estimatedBytes: 11_000_000_000, limit: 10_000_000_000)) }
}
@Suite struct PerformanceQueriesTests {
    @Test func tableName() { #expect(PerformanceQueries.tableName(for: .init(id: "1:1:ios:a", displayName: "A", identifier: "com.example.app", platform: .ios)) == "com_port_app_IOS") }
    @Test func everyQueryHasPartitionPredicate() {
        for sql in [PerformanceQueries.appStart(table: "t", partitionColumn: "_PARTITIONTIME", days: 7), /* network, screens, customTraces */] {
            #expect(sql.contains("`firebase_performance.t`")); #expect(sql.contains("_PARTITIONTIME >="))
        }
    }
}
@Suite struct BigQueryServiceTests {
    @Test func missingDatasetIsNil() async throws { /* 404 */ #expect(try await svc.performanceTables(projectID: "p") == nil) }
    @Test func dryRunBodyAndParse() async throws { /* bq_dryrun totalBytesProcessed "123456" */ #expect(bytes == 123456); #expect(body["dryRun"] as? Bool == true) }
    @Test func runSendsMaximumBytesBilledAsString() async throws { #expect(body["maximumBytesBilled"] as? String == "10000000000") }
    @Test func runPollsUntilComplete() async throws { /* bq_query_pending then bq_get_results */ #expect(transport.requests[1].httpMethod == "GET"); #expect(result.rows.count > 0) }
}
```

Also add a `@MainActor` test `PerformanceLoaderTests.recordsUsageAfterRun`: stubbed dry runs 4×1 MiB under `.billed`, then after the load `UsageLedger.monthToDate` == 4 × 10 MiB (the minimum billing applies), with zero entries recorded when the user cancels the confirmation.

- [ ] **Step 2: Run** the four suites. Expected: FAIL. **Step 3: Implement.** **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Manual check** on a project with export enabled (if the owner has one) and one without (setup card shows).
- [ ] **Step 6: Commit** `feat: add Performance section with BigQuery cost guard`.

---

### Task 12: Messaging section

**Files:**
- Create: `FirebaseAdmin/Messaging/MessageDraft.swift`, `MessagingService.swift`, `MessagingModel.swift`, `ComposeMessageView.swift`, `SendConfirmationView.swift`, `SentLogView.swift`, `SavedTopicsView.swift`
- Test: `FirebaseAdminTests/Messaging/MessageDraftTests.swift`, `MessagingModelTests.swift`

**Interfaces:**
- Consumes: `GoogleAPIClient`, `SavedTopic`, `SentMessage`.
- Produces:
  - `enum MessageTarget: Equatable, Sendable { case topic(String), token(String), condition(String); var kind: String /* "topic"|"token"|"condition" */; var value: String; var isBroadcast: Bool /* topic or condition */ }`
  - `struct MessageDraft: Equatable, Sendable { var target: MessageTarget; var title = ""; var body = ""; var imageURL = ""; var data: [DataPair] = []; var iosSound = true; var iosBadge: Int? = nil; var iosContentAvailable = false; var androidHighPriority = true; var androidChannelID = ""; func problems() -> [DraftProblem]; func requestBody(validateOnly: Bool) throws -> Data }`
  - `struct DataPair: Identifiable, Equatable, Sendable { let id = UUID(); var key = ""; var value = "" }`
  - `enum DraftProblem: Equatable { case emptyTarget, invalidTopicName, emptyContent /* no title, body or data */, invalidImageURL, duplicateDataKey(String), reservedDataKey(String) /* "from", "notification", "message_type", or prefixes "google." / "gcm." */ }`. Topic names: strip a leading `/topics/`, then they must match `^[a-zA-Z0-9-_.~%]{1,900}$`.
  - `struct MessagingService: Sendable { func send(_ d: MessageDraft, projectID: String, validateOnly: Bool) async throws -> String /* response "name" */ }` → `POST https://fcm.googleapis.com/v1/projects/{p}/messages:send`
  - `@MainActor @Observable final class MessagingModel { var draft: MessageDraft; private(set) var isSending: Bool; private(set) var lastResult: Result<String, GoogleAPIError>?; var broadcastAcknowledged: Bool; var canSend: Bool { get }; func test() async; func send() async }`. `canSend` requires `problems().isEmpty`, `!isSending`, and for broadcast targets `broadcastAcknowledged`. `send`/`test` return immediately if `isSending`. Each attempt (success or error, test or real) inserts a `SentMessage` with `validateOnly` set.
- Request JSON shape (only non-empty parts included):

```json
{"validate_only": true,
 "message": {"topic": "news",
   "notification": {"title": "T", "body": "B", "image": "https://i/x.png"},
   "data": {"k": "v"},
   "apns": {"payload": {"aps": {"sound": "default", "badge": 3, "content-available": 1}}},
   "android": {"priority": "HIGH", "notification": {"channel_id": "c"}}}}
```

- View: target segmented picker (Topic / Device token / Condition). The topic field has a menu of saved topics plus "Save topic". Then title, body, image URL, a data key/value editor, and "iOS options" / "Android options" disclosure groups. Buttons: "Test (validate only)" and "Send…". "Send…" opens `SendConfirmationView` with project name, target, and a preview. For broadcasts it shows a toggle whose label is exactly "I understand this goes to everyone subscribed to <topic>" (for a condition: "…everyone matching this condition"), and the confirm button stays disabled until it's on. Results show inline (green "Sent: projects/…/messages/…" or `ErrorStateView`). Then a "Sent log" list (newest first) and "Saved topics" management.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct MessageDraftTests {
    @Test func topicBodyShape() throws {
        var d = MessageDraft(target: .topic("/topics/news")); d.title = "T"; d.body = "B"; d.iosBadge = 3; d.iosContentAvailable = true; d.androidChannelID = "c"
        d.data = [.init(key: "k", value: "v")]
        let j = try JSONSerialization.jsonObject(with: d.requestBody(validateOnly: true)) as! [String: Any]
        let m = j["message"] as! [String: Any]
        #expect(j["validate_only"] as? Bool == true); #expect(m["topic"] as? String == "news")
        #expect(((m["apns"] as! [String: Any])["payload"] as! [String: Any])["aps"] as? NSDictionary == ["sound": "default", "badge": 3, "content-available": 1])
        #expect((m["android"] as! [String: Any])["priority"] as? String == "HIGH"); #expect(m["data"] as? [String: String] == ["k": "v"])
    }
    @Test func emptyPartsOmitted() throws { /* token target, title only → no "data", no "image", no android.notification */ }
    @Test func problems() {
        #expect(MessageDraft(target: .topic("bad topic!")).problems().contains(.invalidTopicName))
        #expect(MessageDraft(target: .token("")).problems().contains(.emptyTarget))
        var d = MessageDraft(target: .token("t")); #expect(d.problems() == [.emptyContent])
        d.title = "x"; d.data = [.init(key: "google.x", value: "1"), .init(key: "a", value: "1"), .init(key: "a", value: "2")]
        #expect(d.problems() == [.reservedDataKey("google.x"), .duplicateDataKey("a")])
    }
}
@MainActor @Suite struct MessagingModelTests {
    @Test func broadcastNeedsAcknowledgement() { /* topic draft valid */ #expect(!m.canSend); m.broadcastAcknowledged = true; #expect(m.canSend) }
    @Test func doubleSendSendsOnce() async { /* stub transport with 100ms delay */
        async let a: Void = m.send(); async let b: Void = m.send(); _ = await (a, b); #expect(transport.requests.count == 1)
    }
    @Test func everyAttemptIsLogged() async throws { /* test() success + send() 403 */ #expect(log.count == 2); #expect(log.contains { $0.validateOnly && $0.messageName != nil }); #expect(log.contains { !$0.validateOnly && $0.errorText != nil }) }
}
```

- [ ] **Step 2: Run** both suites. Expected: FAIL. **Step 3: Implement.** **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Manual check:** "Test (validate only)" on a real project succeeds. **Don't** press a real Send; the owner does that themselves if they want to.
- [ ] **Step 6: Commit** `feat: add Cloud Messaging composer with send safeguards`.

---

### Task 13: Usage screen

**Files:**
- Create: `FirebaseAdmin/Usage/UsageView.swift`, `UsageSummary.swift`. Modify: `ProjectListView.swift` (gauge button destination), `AnalyticsLoader.swift` (publish the latest quota into a shared `QuotaBoard`), `AppServices.swift` (hold `QuotaBoard` and a session cache `billingByProject: [String: BillingStatus]`, filled by `PerformanceLoader` and when a project is opened)
- Test: `FirebaseAdminTests/Usage/UsageSummaryTests.swift`

**Interfaces:**
- Consumes: `UsageEntry`, `UsageLedger`, `CostPolicy`, `BillingStatus`, `PropertyQuota`.
- Produces:
  - `@MainActor @Observable final class QuotaBoard { private(set) var byProperty: [String: (projectName: String, quota: PropertyQuota)]; func update(propertyID: String, projectName: String, quota: PropertyQuota) }`
  - `struct UsageSummary: Equatable { struct Row: Equatable, Identifiable { let id: String /* ledgerKey */; let label: String; let bytes: Int64; let fractionOfFree: Double; let estimatedCostUSD: Decimal /* only the portion over free; 0 for sandbox */; let isSandbox: Bool }; let rows: [Row]; static func make(entries: [UsageEntry], monthKey: String, policy: CostPolicy) -> UsageSummary }`. Rows are sorted by bytes desc. The label is `"Billing account 01AB23-…"` (the first 6 characters of the ID + `…`), `"<projectID> (sandbox)"`, or `"<projectID> (billing unknown)"`.
- View sections:
  - "This month (Pacific time)": one row per ledger key with `Gauge`, bytes formatted with `ByteCountFormatter` (binary), %, and cost; plus the verbatim footnote "Totals count only this app's queries."
  - "Projects": billing status for projects opened this session.
  - "Analytics quota": per property, daily/hourly remaining %.
  - "Settings": price per TiB (`TextField` decimal), per-query limit (picker: 1 GB / 10 GB / 100 GB).
  - "Diagnostics": `NavigationLink` to `DiagnosticsView`.

- [ ] **Step 1: Write the failing test**

```swift
@Suite struct UsageSummaryTests {
    @Test func aggregatesPerKeyForMonthOnly() {
        let tib: Int64 = 1_099_511_627_776
        let s = UsageSummary.make(entries: [entry("billingAccounts/01AB23-CDEF", "2026-11", tib), entry("billingAccounts/01AB23-CDEF", "2026-11", tib / 2),
                                            entry("billingAccounts/01AB23-CDEF", "2026-10", tib), entry("sandbox:p3", "2026-11", tib * 2)],
                                  monthKey: "2026-11", policy: .init())
        #expect(s.rows.map(\.id) == ["sandbox:p3", "billingAccounts/01AB23-CDEF"])
        #expect(s.rows[1].estimatedCostUSD == Decimal(string: "3.125")); #expect(s.rows[1].label == "Billing account 01AB23…")
        #expect(s.rows[0].estimatedCostUSD == 0); #expect(s.rows[0].isSandbox)
    }
}
```

- [ ] **Step 2: Run** `UsageSummaryTests`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** `feat: add Usage screen with BigQuery ledger and Analytics quota`.

---

### Task 14: Platform verification and finish

**Files:**
- Modify: `README.md` (final screenshots section, "How cost tracking works" summary), any layout fixes found below

- [ ] **Step 1: Run the full suite:** the test command without `-only-testing`. Expected: all tests pass, 0 failures.
- [ ] **Step 2: iPhone 17 Pro run:** sign in with both accounts, switch, open one project in each section. Check that sidebar → detail navigation works with the stack, and that the segmented control fits (use `.pickerStyle(.segmented)` with short labels; switch to a menu if it truncates). Take screenshots.
- [ ] **Step 3: iPad Pro 13-inch (M5) run:** split view in landscape and portrait, and Stage Manager resize to a narrow width. Take screenshots.
- [ ] **Step 4: Mac (Designed for iPad):** `xcodebuild -project FirebaseAdmin.xcodeproj -scheme FirebaseAdmin -destination 'platform=macOS,variant=Designed for iPad' build`. Expected: `BUILD SUCCEEDED`. Ask the owner to launch it from Xcode ("My Mac (Designed for iPad)") and confirm that sign-in works and the iCloud Keychain account shows up without signing in again.
- [ ] **Step 5: Sync check (owner):** favorite a project on the iPhone; it appears on the iPad/Mac within about a minute.
- [ ] **Step 6: Commit** `docs: finalize README and platform fixes`.
