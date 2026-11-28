import Foundation
import Observation

/// How the live template moved away from the value an edit was based on.
enum RemoteConfigConflict: Sendable, Equatable {
    /// Someone set the slot to this value.
    case changed(RemoteConfigValue)
    /// The parameter or conditional value no longer exists.
    case removed
}

/// A staged change to one slot. Nothing reaches Google until the review is published.
struct RemoteConfigEdit: Sendable, Equatable {
    let slot: RemoteConfigSlot
    /// The live value this edit was made against.
    var base: RemoteConfigValue?
    var new: RemoteConfigValue
    /// Non-nil when the live template no longer holds `base` for this slot.
    var conflict: RemoteConfigConflict?
}

enum RemoteConfigReview: Sendable, Equatable {
    case closed, validating, ready, invalid(GoogleAPIError), publishing, failed(GoogleAPIError)
}

@MainActor @Observable
final class RemoteConfigModel {
    static let missingETagReason = "Google didn't send a version tag, so publishing is off. Pull to refresh."
    static let publishDeniedText = "Your account can view Remote Config but can't publish it. Publishing needs the Remote Config Admin, Editor or Owner role."
    static let publishOutcomeUnknownText = "The connection dropped while publishing, so it may or may not have gone through. Publishing again is safe: if it already went through, the app will notice and drop the matching changes."
    static let conflictNoticeText = "Someone published since you started. Review the changes again."

    let templates = LoadCoordinator<String, RemoteConfigTemplate>()
    private(set) var edits: [RemoteConfigSlot: RemoteConfigEdit] = [:]
    private(set) var review: RemoteConfigReview = .closed
    private(set) var conflictNotice = false
    private(set) var lastPublishedVersion: String?
    /// True when the last publish attempt ended without a reply from Google, so it may have landed.
    /// Bumped when a refresh leaves no edits because the console already holds every one of them.
    private(set) var alreadyLiveCount = 0
    private(set) var publishOutcomeUnknown = false

    /// Exactly what the last successful validation checked; Publish sends this body and only while
    /// the current edits and template still match it, so nothing unvalidated is ever published.
    private struct Reviewed {
        let etag: String
        let changes: [RemoteConfigSlot: RemoteConfigValue]
        let body: JSONValue
    }
    private var reviewed: Reviewed?
    /// The template version and edits (including their bases and conflicts) the open review was
    /// last computed from.
    private struct ReviewInput: Equatable {
        let etag: String?
        let edits: [RemoteConfigSlot: RemoteConfigEdit]
    }
    @ObservationIgnored private var reviewInput: ReviewInput?
    /// Bumped by every `openReview()` and `closeReview()` so a late validation result is dropped.
    @ObservationIgnored private var reviewGeneration = 0
    /// The automatic re-validation started by a synchronous edit while the review is open.
    @ObservationIgnored private(set) var revalidation: Task<Void, Never>?
    /// True while `revalidation` hasn't started yet, so a burst of edits queues a single run.
    @ObservationIgnored private var revalidationQueued = false

    @ObservationIgnored private let service: RemoteConfigService
    @ObservationIgnored private let projectID: String

    init(service: RemoteConfigService, projectID: String) {
        self.service = service
        self.projectID = projectID
    }

    private var template: RemoteConfigTemplate? { templates.state.value }
    private var changes: [RemoteConfigSlot: RemoteConfigValue] { edits.mapValues(\.new) }

    var pendingCount: Int { edits.count }
    var hasConflicts: Bool { edits.values.contains { $0.conflict != nil } }

    /// Template parameter order, a default before its conditional values; slots the template no
    /// longer has come last.
    var orderedEdits: [RemoteConfigEdit] {
        var rank: [RemoteConfigSlot: Int] = [:]
        for p in template?.parameters ?? [] {
            rank[RemoteConfigSlot(parameterKey: p.key, condition: nil)] = rank.count
            for c in p.conditionalValues {
                rank[RemoteConfigSlot(parameterKey: p.key, condition: c.condition)] = rank.count
            }
        }
        return edits.values.sorted { a, b in
            let ra = rank[a.slot] ?? .max, rb = rank[b.slot] ?? .max
            if ra != rb { return ra < rb }
            if a.slot.parameterKey != b.slot.parameterKey { return a.slot.parameterKey < b.slot.parameterKey }
            return (a.slot.condition ?? "") < (b.slot.condition ?? "")
        }
    }

    var canPublish: Bool {
        guard pendingCount > 0, !hasConflicts, let etag = template?.etag, let reviewed else { return false }
        switch review {
        case .ready, .failed: break
        default: return false
        }
        return reviewed.etag == etag && reviewed.changes == changes
    }

    var publishBlockedReason: String? {
        if let template, template.etag == nil { return Self.missingETagReason }
        return nil
    }

    func edit(for slot: RemoteConfigSlot) -> RemoteConfigEdit? { edits[slot] }

    // MARK: Loading

    func refresh() async {
        if await reload(), reviewIsStale { await openReview() }
    }

    /// Loads the template and rebases edits onto it. False when the load failed, in which case the
    /// edits are left exactly as they were.
    private func reload() async -> Bool {
        let service = service, projectID = projectID
        await templates.load(key: projectID) { try await service.template(projectID: projectID) }
        guard templates.refreshError == nil, let template else { return false }
        let dropped = rebase(onto: template)
        if dropped > 0, edits.isEmpty { alreadyLiveCount += 1 }
        return true
    }

    /// Drops edits the remote already matches, keeps ones whose slot still holds `base`, and flags
    /// the rest as conflicts.
    /// Returns how many edits were dropped because the template already holds their new value.
    @discardableResult
    private func rebase(onto template: RemoteConfigTemplate) -> Int {
        var dropped = 0
        for (slot, var edit) in edits {
            let fresh = template.value(at: slot)
            if fresh == edit.new {
                edits[slot] = nil
                dropped += 1
                continue
            } else if fresh == edit.base {
                edit.conflict = nil
            } else {
                edit.conflict = fresh.map(RemoteConfigConflict.changed) ?? .removed
            }
            edits[slot] = edit
        }
        return dropped
    }

    // MARK: Editing

    func stage(_ slot: RemoteConfigSlot, _ value: RemoteConfigValue) {
        guard value.isEditable, let current = template?.value(at: slot), current.isEditable else { return }
        if var edit = edits[slot] {
            if value == edit.base {
                edits[slot] = nil
            } else {
                edit.new = value
                edits[slot] = edit
            }
        } else if value != current {
            edits[slot] = RemoteConfigEdit(slot: slot, base: current, new: value, conflict: nil)
        }
        revalidateIfStale()
    }

    func revert(parameterKey: String) {
        edits = edits.filter { $0.key.parameterKey != parameterKey }
        revalidateIfStale()
    }

    func discardAll() {
        edits = [:]
        revalidateIfStale()
    }

    /// Keep mine re-bases the edit on the remote value; take theirs drops it. An edit whose slot
    /// vanished or became managed can't be kept, so it is dropped either way.
    func resolve(_ slot: RemoteConfigSlot, keepMine: Bool) async {
        guard var edit = edits[slot], let conflict = edit.conflict else { return }
        if keepMine, case .changed(let remote) = conflict, remote.isEditable {
            edit.base = remote
            edit.conflict = nil
            edits[slot] = edit
        } else {
            edits[slot] = nil
        }
        // Re-runs the review (validating once the last conflict is gone) before Publish enables.
        if reviewIsStale { await openReview() }
    }

    // MARK: Review and publish

    private var isReviewOpen: Bool { review != .closed && review != .publishing }

    /// The open review no longer reflects the current template version or edits.
    private var reviewIsStale: Bool {
        isReviewOpen && reviewInput != ReviewInput(etag: template?.etag, edits: edits)
    }

    /// Edits made while the review is open re-run it, so Publish never silently stays off. A burst
    /// of edits runs it once; a superseded run's result is dropped by `reviewGeneration`.
    private func revalidateIfStale() {
        guard reviewIsStale, !revalidationQueued else { return }
        revalidationQueued = true
        revalidation = Task { [weak self] in
            guard let self else { return }
            self.revalidationQueued = false
            guard self.reviewIsStale else { return }
            await self.openReview()
        }
    }

    func openReview() async {
        guard review != .publishing else { return }
        reviewGeneration += 1
        let generation = reviewGeneration
        publishOutcomeUnknown = false
        reviewed = nil
        reviewInput = ReviewInput(etag: template?.etag, edits: edits)
        // Publish stays off through `canPublish` in each of these cases; there's nothing to validate.
        guard let template, let etag = template.etag, !hasConflicts, pendingCount > 0 else {
            review = .ready
            return
        }
        review = .validating
        let changes = changes
        let body = template.applying(changes)
        do {
            try await service.validate(body, etag: etag, projectID: projectID)
            guard generation == reviewGeneration else { return }
            reviewed = Reviewed(etag: etag, changes: changes, body: body)
            review = .ready
        } catch is CancellationError {
            if generation == reviewGeneration { close() }
        } catch {
            guard generation == reviewGeneration else { return }
            review = .invalid(error as? GoogleAPIError ?? .network(String(describing: error)))
        }
    }

    func closeReview() {
        guard review != .publishing else { return }
        reviewGeneration += 1
        close()
    }

    private func close() {
        reviewed = nil
        reviewInput = nil
        publishOutcomeUnknown = false
        review = .closed
        conflictNotice = false
    }

    /// Sends the validated body once. Never retries on its own: after a conflict the user reviews
    /// the rebased changes and taps Publish again.
    func publish() async {
        guard canPublish, let reviewed else { return }
        review = .publishing
        publishOutcomeUnknown = false
        do {
            let published = try await service.publish(reviewed.body, etag: reviewed.etag, projectID: projectID)
            await templates.load(key: projectID) { published }
            // Drop exactly what was published. Anything staged meanwhile stays, now based on the
            // published value, so the user's own publish never reads as someone else's change.
            edits = edits.filter { reviewed.changes[$0.key] != $0.value.new }
            for (slot, var edit) in edits {
                guard let value = published.value(at: slot), value.isEditable else { continue }
                edit.base = value
                edits[slot] = edit
            }
            rebase(onto: published)
            lastPublishedVersion = published.version?.number
            close()
        } catch GoogleAPIError.conflict(let message) {
            self.reviewed = nil
            let reloaded = await reload()
            conflictNotice = true
            review = .ready // leave `.publishing` so the review can reopen
            if reloaded {
                await openReview()
            } else {
                review = .failed(templates.refreshError ?? .conflict(message))
            }
        } catch is CancellationError {
            publishOutcomeUnknown = true
            review = .failed(.network("Cancelled before Google replied. It may or may not have been published; refresh to check."))
        } catch {
            let failure = error as? GoogleAPIError ?? .network(String(describing: error))
            if case .network = failure { publishOutcomeUnknown = true }
            review = .failed(failure)
        }
    }
}

/// Keeps one model per signed-in account and project, so staged edits survive navigating away.
@MainActor
final class RemoteConfigModelCache {
    private var key: AppListKey?
    private var current: RemoteConfigModel?

    init() {}

    func model(accountID: String, projectID: String, make: () -> RemoteConfigModel) -> RemoteConfigModel {
        let key = AppListKey(accountID: accountID, projectID: projectID)
        if let current, self.key == key { return current }
        let model = make()
        self.key = key
        current = model
        return model
    }
}
