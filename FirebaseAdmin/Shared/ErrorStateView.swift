import SwiftUI

/// Shows a `GoogleAPIError` inside the section that failed, with a retry and, when it helps,
/// a link to the Cloud Console or a "Sign in again" button for the active account.
struct ErrorStateView: View {
    let error: GoogleAPIError
    /// What the section reads (e.g. "Analytics"), named in the no-access message.
    let feature: String?
    let retryTitle: String
    let retry: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.openURL) private var openURL
    @State private var isSigningIn = false
    @State private var signInError: String?

    init(error: GoogleAPIError, feature: String? = nil, retryTitle: String = "Try again", retry: @escaping () -> Void) {
        self.error = error
        self.feature = feature
        self.retryTitle = retryTitle
        self.retry = retry
    }

    private var account: GoogleAccount? { services.accounts.activeAccount }
    private var presentation: ErrorPresentation {
        ErrorPresentation(error, accountEmail: account?.email ?? "this account", feature: feature)
    }

    var body: some View {
        let p = presentation
        ContentUnavailableView {
            Label(p.title, systemImage: symbol)
        } description: {
            VStack(spacing: 8) {
                Text(p.message)
                if let detail = p.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(6)
                }
                if let signInError {
                    Text(signInError).font(.footnote).foregroundStyle(.red)
                }
            }
        } actions: {
            if error.needsSignIn, let account {
                Button {
                    Task { await signIn(account.id) }
                } label: {
                    if isSigningIn { ProgressView() } else { Text(p.actionTitle ?? "Sign in again") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSigningIn)
            } else if let title = p.actionTitle, let url = p.actionURL {
                Button(title) { openURL(url) }
                    .buttonStyle(.borderedProminent)
            }
            Button(retryTitle, action: retry)
                .buttonStyle(.bordered)
        }
    }

    private var symbol: String {
        switch error {
        case .serviceDisabled: "power"
        case .permissionDenied, .analyticsPropertyAccess: "lock"
        case .unauthenticated, .missingScope: "person.crop.circle.badge.exclamationmark"
        case .network: "wifi.exclamationmark"
        case .quotaExceeded: "hourglass"
        default: "exclamationmark.triangle"
        }
    }

    private func signIn(_ id: String) async {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await services.accounts.reauthenticate(id)
            signInError = nil
            retry()
        } catch AuthError.cancelled {
        } catch {
            signInError = "Sign-in failed: \(AccountSwitcherMenu.describe(error))"
        }
    }
}

/// Small inline notice for a failed refresh while the previously loaded data stays visible.
struct RefreshErrorBanner: View {
    let error: GoogleAPIError
    let retry: () -> Void

    @Environment(AppServices.self) private var services

    var body: some View {
        let p = ErrorPresentation(error, accountEmail: services.accounts.activeAccount?.email ?? "this account")
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Couldn't refresh").font(.footnote.weight(.semibold))
                Text(p.title).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Retry", action: retry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
