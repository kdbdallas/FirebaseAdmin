import Foundation
import Observation

@MainActor @Observable
final class AppServices {
    let accounts: AccountStore
    /// Non-nil when the Google client ID is missing from the build configuration.
    let configurationError: String?
    var quotaModes: [GoogleAPI: QuotaMode]
    /// Performance reports loaded this session (in memory only), so revisiting the section
    /// doesn't re-run billed BigQuery queries.
    let performanceReports = PerformanceReportCache()
    /// Latest Analytics quota per property, shown on the Usage screen.
    let quotaBoard = QuotaBoard()
    /// Billing status of projects looked up this session (in memory only, never a cancelled lookup).
    var billingByProject: [String: BillingStatus] = [:]

    @ObservationIgnored private let transport: any HTTPTransport

    static let quotaModesKey = "quotaModes"

    init(accounts: AccountStore, configurationError: String? = nil,
         transport: any HTTPTransport = URLSessionTransport(),
         defaults: UserDefaults = .standard) {
        self.accounts = accounts
        self.configurationError = configurationError
        self.transport = transport
        self.quotaModes = Self.loadQuotaModes(defaults)
    }

    /// Production wiring. A missing client ID leaves sign-in unavailable but the app still launches.
    static func live() -> AppServices {
        let config: OAuthConfig?
        var error: String?
        do {
            config = try OAuthConfig.fromBundle()
        } catch {
            config = nil
        }
        if config == nil {
            error = "Google client ID isn't configured. Set GOOGLE_CLIENT_ID and GOOGLE_REVERSED_CLIENT_ID in Config/Local.xcconfig, then rebuild."
        }
        let store = AccountStore(store: KeychainStore(), endpoint: TokenEndpoint(),
                                 authenticator: WebAuthenticator(), config: config, defaults: .standard)
        return AppServices(accounts: store, configurationError: error)
    }

    /// Looks up a project's billing status once per session so the Usage screen can list it.
    /// A cached known status is kept; a cancelled lookup (reported as `.unknown`) is never stored.
    func loadBilling(projectID: String, accountID: String) async {
        if let cached = billingByProject[projectID], cached != .unknown { return }
        let status = await BillingService(client: client(for: accountID)).status(projectID: projectID)
        guard !Task.isCancelled else { return }
        billingByProject[projectID] = status
    }

    /// Signs the account out and drops usage data that may belong to it (it refills on the next load).
    func removeAccount(_ id: String) async {
        clearUsageCaches()
        await accounts.remove(id)
    }

    func clearUsageCaches() {
        billingByProject = [:]
        quotaBoard.clear()
    }

    /// `overrides` are layered over the configured quota modes.
    func client(for accountID: String, overrides: [GoogleAPI: QuotaMode] = [:]) -> GoogleAPIClient {
        GoogleAPIClient(transport: transport, tokens: accounts.tokenProvider(for: accountID),
                        quotaModes: quotaModes.merging(overrides) { _, new in new })
    }

    /// Snapshot factory that is safe to call off the main actor (captures only Sendable values).
    func clientFactory(for accountID: String) -> @Sendable ([GoogleAPI: QuotaMode]) -> GoogleAPIClient {
        let transport = transport
        let tokens = accounts.tokenProvider(for: accountID)
        let base = quotaModes
        return { overrides in
            GoogleAPIClient(transport: transport, tokens: tokens,
                            quotaModes: base.merging(overrides) { _, new in new })
        }
    }

    var management: FirebaseManagementService? {
        accounts.activeAccountID.map { FirebaseManagementService(client: client(for: $0)) }
    }

    var billing: BillingService? {
        accounts.activeAccountID.map { BillingService(client: client(for: $0)) }
    }

    /// Reads `[String: String]` (GoogleAPI raw value to mode name); unknown entries are ignored.
    static func loadQuotaModes(_ defaults: UserDefaults) -> [GoogleAPI: QuotaMode] {
        guard let data = defaults.data(forKey: quotaModesKey) ?? defaults.string(forKey: quotaModesKey)?.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var modes: [GoogleAPI: QuotaMode] = [:]
        for (key, value) in raw {
            guard let api = GoogleAPI(rawValue: key) else { continue }
            switch value {
            case "targetProject": modes[api] = .targetProject
            case "oauthClientProject": modes[api] = .oauthClientProject
            default: break
            }
        }
        return modes
    }
}
