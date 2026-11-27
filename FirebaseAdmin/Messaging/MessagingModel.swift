import Foundation
import Observation
import OSLog
import SwiftData

@MainActor @Observable
final class MessagingModel {
    var draft: MessageDraft {
        didSet {
            // Acknowledging one audience never carries over to another.
            if draft.target != oldValue.target { broadcastAcknowledged = false }
        }
    }
    private(set) var isSending = false
    private(set) var lastResult: Result<String, GoogleAPIError>?
    var broadcastAcknowledged = false
    /// Whether `lastResult` came from a validate-only test.
    private(set) var lastWasValidation = false

    @ObservationIgnored private let service: MessagingService
    @ObservationIgnored private let projectID: String
    @ObservationIgnored private let context: ModelContext

    init(service: MessagingService, projectID: String, context: ModelContext) {
        self.service = service
        self.projectID = projectID
        self.context = context
        self.draft = MessageDraft(target: .topic(""))
    }

    var canSend: Bool {
        draft.problems().isEmpty && !isSending && (!draft.target.isBroadcast || broadcastAcknowledged)
    }

    /// Validation only: needs a valid draft but no acknowledgement, since nothing is delivered.
    var canTest: Bool { draft.problems().isEmpty && !isSending }

    /// Label for the error's retry button, which always runs a validate-only test: after a
    /// failed real send it must not read as if it sends again.
    var retryTitle: String { lastWasValidation ? "Try again" : "Test again" }

    /// Opening the send sheet always starts unacknowledged.
    func beginConfirmation() { broadcastAcknowledged = false }
    /// Cancelling or dismissing the send sheet drops any acknowledgement.
    func cancelConfirmation() { broadcastAcknowledged = false }

    func test() async {
        guard canTest else { return }
        isSending = true
        await perform(validateOnly: true)
    }

    func send() async {
        guard canSend else { return }
        isSending = true
        await perform(validateOnly: false)
    }

    /// Callers set `isSending` synchronously after their guard, before any suspension.
    private func perform(validateOnly: Bool) async {
        let snapshot = draft
        defer {
            isSending = false
            if !validateOnly { broadcastAcknowledged = false }
        }
        let outcome: Result<String, GoogleAPIError>
        do {
            outcome = .success(try await service.send(snapshot, projectID: projectID, validateOnly: validateOnly))
        } catch let error as GoogleAPIError {
            outcome = .failure(error)
        } catch is CancellationError {
            // The request may have reached Google before the cancel, so a real send is still logged.
            if !validateOnly { log(snapshot, validateOnly: false, name: nil, error: "Cancelled before a response; it may or may not have been sent.") }
            return
        } catch {
            outcome = .failure(.network(String(describing: error)))
        }
        lastResult = outcome
        lastWasValidation = validateOnly
        switch outcome {
        case .success(let name):
            log(snapshot, validateOnly: validateOnly, name: name, error: nil)
        case .failure(let error):
            let p = ErrorPresentation(error, accountEmail: "this account", feature: ProjectSection.messaging.feature)
            log(snapshot, validateOnly: validateOnly, name: nil, error: "\(p.title): \(p.message)")
        }
    }

    private func log(_ d: MessageDraft, validateOnly: Bool, name: String?, error: String?) {
        context.insert(SentMessage(projectID: projectID, targetKind: d.target.kind, targetValue: d.target.value,
                                   title: d.title, body: d.body, messageName: name, errorText: error,
                                   validateOnly: validateOnly))
        do { try context.save() } catch {
            Logger(subsystem: "FirebaseAdmin", category: "Messaging").error("Saving sent log failed: \(error)")
        }
    }

    /// Saves the current topic for quick reuse; returns false when it's invalid or already saved.
    @discardableResult
    func saveCurrentTopic() -> Bool {
        guard case .topic = draft.target, !draft.problems().contains(.invalidTopicName),
              !draft.problems().contains(.emptyTarget) else { return false }
        let name = draft.target.value
        let id = projectID
        let existing = (try? context.fetchCount(FetchDescriptor<SavedTopic>(
            predicate: #Predicate { $0.projectID == id && $0.name == name }))) ?? 0
        guard existing == 0 else { return false }
        context.insert(SavedTopic(projectID: projectID, name: name))
        do { try context.save() } catch {
            Logger(subsystem: "FirebaseAdmin", category: "Messaging").error("Saving topic failed: \(error)")
        }
        return true
    }
}

/// Keeps the Messaging section's model, and so its draft, while the user switches sections.
/// Another account or project gets a fresh model.
@MainActor
final class MessagingModelCache {
    private var key: AppListKey?
    private var current: MessagingModel?

    init() {}

    func model(accountID: String, projectID: String, make: () -> MessagingModel) -> MessagingModel {
        let key = AppListKey(accountID: accountID, projectID: projectID)
        if let current, self.key == key { return current }
        let model = make()
        self.key = key
        current = model
        return model
    }
}
