import Foundation
import Observation

/// The property, date range and stream a row was tapped under.
struct DrillContext: Hashable, Sendable {
    let propertyID: String
    let projectID: String
    let projectName: String
    let range: DateRangeOption
    let streamID: String?
    let streamLabel: String
}

/// One tapped row and its breakdowns. Only a breakdown the user looks at is requested, and a
/// loaded one is kept for as long as the screen is open.
@MainActor @Observable
final class BreakdownModel {
    let context: DrillContext
    let subject: DrillSubject
    private(set) var options: [BreakdownDimension]
    var selected: BreakdownDimension
    /// Set when the latest answer showed the property's quota running low.
    private(set) var quotaWarning: String?

    private var loaders: [BreakdownDimension: LoadCoordinator<BreakdownDimension, BreakdownResult>] = [:]
    @ObservationIgnored private var hasCustomDimensions = false
    @ObservationIgnored private let service: AnalyticsService
    @ObservationIgnored private let quotaBoard: QuotaBoard?

    init(service: AnalyticsService, context: DrillContext, subject: DrillSubject, quotaBoard: QuotaBoard? = nil) {
        self.service = service
        self.context = context
        self.subject = subject
        self.quotaBoard = quotaBoard
        let options = BreakdownDimension.options(for: subject, custom: [])
        self.options = options
        // Every kind of row has standard breakdowns, so there is always a first one.
        selected = options[0]
    }

    func state(for dimension: BreakdownDimension) -> LoadState<BreakdownResult> {
        loaders[dimension]?.state ?? .idle
    }

    func refreshError(for dimension: BreakdownDimension) -> GoogleAPIError? {
        loaders[dimension]?.refreshError
    }

    /// Requests a breakdown unless it is already loaded.
    func load(_ dimension: BreakdownDimension) async {
        guard state(for: dimension).value == nil else { return }
        await fetch(dimension)
    }

    func refresh() async {
        await fetch(selected)
    }

    /// Adds the property's custom event dimensions. A failure leaves the standard breakdowns and
    /// can be tried again.
    func loadCustomDimensions() async {
        guard subject.kind == .event, !hasCustomDimensions,
              let custom = try? await service.customDimensions(propertyID: context.propertyID,
                                                               projectID: context.projectID),
              !hasCustomDimensions else { return }
        hasCustomDimensions = true
        options = BreakdownDimension.options(for: subject, custom: custom)
    }

    private func fetch(_ dimension: BreakdownDimension) async {
        let loader = loaders[dimension] ?? LoadCoordinator()
        loaders[dimension] = loader
        let service = service, subject = subject, context = context
        await loader.load(key: dimension) {
            try await service.breakdown(subject, by: dimension, propertyID: context.propertyID, range: context.range,
                                        streamID: context.streamID, projectID: context.projectID)
        }
        guard loader.refreshError == nil, case let .loaded(result) = loader.state else { return }
        quotaWarning = result.quota?.warningMessage
        if let quota = result.quota {
            quotaBoard?.update(propertyID: context.propertyID, projectName: context.projectName, quota: quota)
        }
    }
}
