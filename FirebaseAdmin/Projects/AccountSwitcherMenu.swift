import SwiftUI

/// Avatar menu in the sidebar toolbar: switch, add, re-authenticate and sign out of Google accounts.
struct AccountSwitcherMenu: View {
    @Environment(AppServices.self) private var services
    @State private var confirmSignOut: GoogleAccount?
    @State private var errorMessage: String?

    private var store: AccountStore { services.accounts }

    var body: some View {
        Menu {
            if !store.accounts.isEmpty {
                Section("Accounts") {
                    ForEach(store.accounts) { account in
                        Button {
                            store.setActive(account.id)
                        } label: {
                            Text(account.email)
                            if store.needsSignIn.contains(account.id) {
                                Text("Needs sign-in")
                            }
                            if account.id == store.activeAccountID {
                                Image(systemName: "checkmark")
                            }
                        }
                        .accessibilityAddTraits(account.id == store.activeAccountID ? .isSelected : [])
                    }
                }
            }
            if let active = store.activeAccount, store.needsSignIn.contains(active.id) {
                Button("Sign in again as \(active.email)", systemImage: "person.crop.circle.badge.exclamationmark") {
                    Task { await run { try await store.reauthenticate(active.id) } }
                }
            }
            Section {
                Button("Add account…", systemImage: "person.badge.plus") {
                    Task { await run { _ = try await store.addAccount() } }
                }
                if let active = store.activeAccount {
                    Button("Sign out of \(active.email)", systemImage: "rectangle.portrait.and.arrow.right",
                           role: .destructive) {
                        confirmSignOut = active
                    }
                }
            }
        } label: {
            AccountAvatar(account: store.activeAccount, needsAttention: !store.needsSignIn.isEmpty)
        }
        .accessibilityLabel(store.activeAccount.map { "Account: \($0.email)" } ?? "Accounts")
        .confirmationDialog(
            "Sign out of \(confirmSignOut?.email ?? "")?",
            isPresented: Binding(get: { confirmSignOut != nil }, set: { if !$0 { confirmSignOut = nil } }),
            titleVisibility: .visible,
            presenting: confirmSignOut
        ) { account in
            Button("Sign Out", role: .destructive) {
                Task { await services.removeAccount(account.id) }
            }
        } message: { _ in
            Text("The saved sign-in is removed from this device and from your other devices using iCloud Keychain.")
        }
        .alert("Couldn't sign in", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func run(_ action: () async throws -> Void) async {
        do { try await action() } catch AuthError.cancelled {} catch { errorMessage = Self.describe(error) }
    }

    /// Short user-facing text for sign-in failures.
    static func describe(_ error: any Error) -> String {
        switch error {
        case AuthError.missingClientID: "The Google client ID isn't configured."
        case AuthError.denied(let reason): "Google denied access (\(reason))."
        case AuthError.stateMismatch, AuthError.missingCode: "Google's response didn't match the sign-in request. Try again."
        case AuthError.invalidIDToken: "Google returned a different or invalid account. Choose the same account to sign in again."
        case AuthError.invalidGrant: "Google didn't return a refresh token. Remove the app's access in your Google account and try again."
        case let api as GoogleAPIError: ErrorPresentation(api, accountEmail: "this account").message
        default: error.localizedDescription
        }
    }
}

/// Circular avatar from the Google profile picture, with a red dot when an account needs sign-in.
struct AccountAvatar: View {
    let account: GoogleAccount?
    var needsAttention = false
    var size: CGFloat = 28

    var body: some View {
        AsyncImage(url: account?.pictureURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .foregroundStyle(.secondary)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(alignment: .topTrailing) {
            if needsAttention {
                Circle().fill(.red).frame(width: size / 3, height: size / 3)
                    .accessibilityLabel("Needs sign-in")
            }
        }
    }
}
