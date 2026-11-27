import Foundation
import Observation

/// Runs one load at a time for a key (e.g. account, project, app, range) and guarantees that a
/// result is only stored while its load is still the newest one. Starting a new load cancels the
/// previous in-flight work; a result that arrives afterwards anyway is dropped.
///
/// A failed reload of the same key keeps the loaded value on screen (`state` stays `.loaded`) and
/// reports the failure in `refreshError` instead, so a network blip never wipes good data.
@MainActor @Observable
final class LoadCoordinator<Key: Hashable & Sendable, Value: Sendable> {
    private(set) var state: LoadState<Value> = .idle
    /// The key of the newest load (nil before the first load and after `reset()`).
    private(set) var key: Key?
    /// The newest successfully loaded value for `key` (nil after a key change or `reset()`).
    private(set) var lastValue: Value?
    /// Set when a same-key reload fails while a value is shown; cleared by the next success,
    /// a key change or `reset()`.
    private(set) var refreshError: GoogleAPIError?

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var inFlight: Task<Void, Never>?

    init() {}

    /// Loading a different key shows `.loading` straight away, so the previous key's value is never
    /// shown under the new selection. Reloading the same key keeps the current value visible until
    /// the new one arrives (pull-to-refresh). Cancelling the caller cancels `work`.
    func load(key: Key, _ work: @escaping @Sendable () async throws -> Value) async {
        inFlight?.cancel()
        generation += 1
        let token = generation
        if key != self.key {
            lastValue = nil
            refreshError = nil
        }
        if key != self.key || state.value == nil { state = .loading }
        self.key = key

        let task = Task { @MainActor [weak self] in
            let outcome: Result<Value, any Error>
            do { outcome = .success(try await work()) } catch { outcome = .failure(error) }
            self?.finish(token, outcome, cancelled: Task.isCancelled)
        }
        inFlight = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if generation == token { inFlight = nil }
    }

    /// Drops any in-flight load and returns to `.idle` (e.g. when the account goes away).
    func reset() {
        inFlight?.cancel()
        inFlight = nil
        generation += 1
        key = nil
        lastValue = nil
        refreshError = nil
        state = .idle
    }

    private func finish(_ token: Int, _ outcome: Result<Value, any Error>, cancelled: Bool) {
        guard token == generation else { return } // superseded: never show a stale result
        switch outcome {
        case let .success(value):
            state = .loaded(value)
            lastValue = value
            refreshError = nil
        case let .failure(error):
            // A cancelled load (caller went away or a newer load started) leaves the state alone,
            // whatever error the work produced while unwinding.
            if error is CancellationError || cancelled { return }
            let apiError = error as? GoogleAPIError ?? .network(String(describing: error))
            // Only same-key reloads reach this point with a value (a key change clears it).
            if state.value != nil {
                refreshError = apiError
            } else {
                state = .failed(apiError)
            }
        }
    }
}
