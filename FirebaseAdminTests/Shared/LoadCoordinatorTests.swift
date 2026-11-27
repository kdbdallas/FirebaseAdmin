import Foundation
import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct LoadCoordinatorTests {
    @Test func staleResultIsDropped() async {
        let c = LoadCoordinator<String, Int>()
        let slow = Task { await c.load(key: "A") { try await Task.sleep(for: .milliseconds(200)); return 1 } }
        try? await Task.sleep(for: .milliseconds(20))
        await c.load(key: "B") { 2 }
        await slow.value
        guard case .loaded(2) = c.state else { Issue.record("expected B's value, got \(c.state)"); return }
    }

    @Test func staleResultIsDroppedEvenWhenWorkIgnoresCancellation() async {
        let c = LoadCoordinator<String, Int>()
        let gate = Gate()
        // A's work does not observe cancellation and finishes after B.
        let slow = Task { await c.load(key: "A") { await gate.wait(); return 1 } }
        try? await Task.sleep(for: .milliseconds(20))
        await c.load(key: "B") { 2 }
        await gate.open()
        await slow.value
        guard case .loaded(2) = c.state else { Issue.record("expected B's value, got \(c.state)"); return }
    }

    @Test func previousInFlightWorkIsCancelled() async {
        let c = LoadCoordinator<String, Int>()
        let observed = Flag()
        let slow = Task {
            await c.load(key: "A") {
                do { try await Task.sleep(for: .seconds(5)) } catch { await observed.set() }
                return 1
            }
        }
        try? await Task.sleep(for: .milliseconds(20))
        await c.load(key: "B") { 2 }
        await slow.value
        #expect(await observed.value)
    }

    @Test func errorsMapToGoogleAPIError() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { throw GoogleAPIError.notFound("x") }
        guard case .failed(.notFound("x")) = c.state else { Issue.record("expected notFound, got \(c.state)"); return }
    }

    @Test func otherErrorsAreWrappedAsNetwork() async {
        struct Boom: Error {}
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { throw Boom() }
        guard case .failed(.network(let text)) = c.state else { Issue.record("expected network, got \(c.state)"); return }
        #expect(text == String(describing: Boom()))
    }

    @Test func cancellationDoesNotChangeState() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { 1 }
        await c.load(key: "A") { throw CancellationError() }
        guard case .loaded(1) = c.state else { Issue.record("expected the earlier value, got \(c.state)"); return }
    }

    @Test func newKeyClearsOldValueWhileLoading() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { 1 }
        let gate = Gate()
        let next = Task { await c.load(key: "B") { await gate.wait(); return 2 } }
        try? await Task.sleep(for: .milliseconds(20))
        guard case .loading = c.state else { Issue.record("expected loading for B, got \(c.state)"); return }
        #expect(c.key == "B")
        await gate.open()
        await next.value
        guard case .loaded(2) = c.state else { Issue.record("expected 2, got \(c.state)"); return }
    }

    @Test func sameKeyReloadKeepsValueUntilReplaced() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { 1 }
        let gate = Gate()
        let refresh = Task { await c.load(key: "A") { await gate.wait(); return 3 } }
        try? await Task.sleep(for: .milliseconds(20))
        guard case .loaded(1) = c.state else { Issue.record("expected the old value during refresh, got \(c.state)"); return }
        await gate.open()
        await refresh.value
        guard case .loaded(3) = c.state else { Issue.record("expected 3, got \(c.state)"); return }
    }

    @Test func callerCancellationIsForwardedToWork() async {
        let c = LoadCoordinator<String, Int>()
        let observed = Flag()
        let caller = Task {
            await c.load(key: "A") {
                do { try await Task.sleep(for: .seconds(5)) } catch { await observed.set() }
                throw CancellationError()
            }
        }
        try? await Task.sleep(for: .milliseconds(20))
        caller.cancel()
        await caller.value
        #expect(await observed.value)
        guard case .loading = c.state else { Issue.record("expected loading to remain, got \(c.state)"); return }
    }

    @Test func sameKeyRefreshFailureKeepsValueAndSetsRefreshError() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { 1 }
        await c.load(key: "A") { throw GoogleAPIError.network("offline") }
        guard case .loaded(1) = c.state else { Issue.record("expected the old value, got \(c.state)"); return }
        #expect(c.lastValue == 1)
        #expect(c.refreshError == .network("offline"))
    }

    @Test func differentKeyFailureGoesToFailed() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { 1 }
        await c.load(key: "B") { throw GoogleAPIError.notFound("b") }
        guard case .failed(.notFound("b")) = c.state else { Issue.record("expected failed, got \(c.state)"); return }
        #expect(c.lastValue == nil)
        #expect(c.refreshError == nil)
    }

    @Test func nextSuccessClearsRefreshError() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { 1 }
        await c.load(key: "A") { throw GoogleAPIError.network("offline") }
        await c.load(key: "A") { 2 }
        guard case .loaded(2) = c.state else { Issue.record("expected 2, got \(c.state)"); return }
        #expect(c.refreshError == nil)
    }

    @Test func keyChangeClearsRefreshError() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { 1 }
        await c.load(key: "A") { throw GoogleAPIError.network("offline") }
        let gate = Gate()
        let next = Task { await c.load(key: "B") { await gate.wait(); return 2 } }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(c.refreshError == nil)
        #expect(c.lastValue == nil)
        await gate.open()
        await next.value
    }

    @Test func failureWithoutValueOnSameKeyGoesToFailed() async {
        let c = LoadCoordinator<String, Int>()
        await c.load(key: "A") { throw GoogleAPIError.network("first") }
        await c.load(key: "A") { throw GoogleAPIError.network("second") }
        guard case .failed(.network("second")) = c.state else { Issue.record("expected failed, got \(c.state)"); return }
        #expect(c.refreshError == nil)
    }

    @Test func resetReturnsToIdleAndDropsInFlightResult() async {
        let c = LoadCoordinator<String, Int>()
        let gate = Gate()
        let pending = Task { await c.load(key: "A") { await gate.wait(); return 1 } }
        try? await Task.sleep(for: .milliseconds(20))
        c.reset()
        await gate.open()
        await pending.value
        guard case .idle = c.state else { Issue.record("expected idle, got \(c.state)"); return }
        #expect(c.key == nil)
        #expect(c.refreshError == nil)
    }
}

/// Suspends callers until opened; ignores cancellation on purpose.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

private actor Flag {
    private(set) var value = false
    func set() { value = true }
}
