import SwiftUI

struct DiagnosticsView: View {
    let project: FirebaseProject
    @Environment(AppServices.self) private var services
    @State private var checks: [DiagnosticCheck] = []
    @State private var isRunning = false

    var body: some View {
        List {
            Section {
                Button {
                    Task { await run() }
                } label: {
                    HStack {
                        Text("Run diagnostics")
                        if isRunning { Spacer(); ProgressView() }
                    }
                }
                .disabled(isRunning || services.accounts.activeAccountID == nil)
            } footer: {
                Text("Checks \(project.id). Raw responses are saved under Documents/diagnostics/\(project.id).")
            }
            if !checks.isEmpty {
                Section("Results") {
                    ForEach(checks) { check in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(symbol(check.outcome)) \(check.title)").font(.headline)
                            Text(summary(check.outcome)).font(.footnote).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .navigationTitle("Diagnostics")
    }

    private func run() async {
        guard let accountID = services.accounts.activeAccountID else { return }
        isRunning = true
        defer { isRunning = false }
        let directory = URL.documentsDirectory.appending(path: "diagnostics")
        let runner = DiagnosticsRunner(
            makeClient: services.clientFactory(for: accountID),
            outputDirectory: directory)
        checks = await runner.run(project: project)
    }

    private func symbol(_ outcome: DiagnosticCheck.Outcome) -> String {
        switch outcome {
        case .pending: "…"
        case .passed: "✅"
        case .failed: "❌"
        }
    }

    private func summary(_ outcome: DiagnosticCheck.Outcome) -> String {
        switch outcome {
        case .pending: "Pending"
        case let .passed(text), let .failed(text): text
        }
    }
}
