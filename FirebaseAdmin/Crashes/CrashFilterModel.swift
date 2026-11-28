import Foundation
import Observation

/// What the Crashes list shows: one account, project, app and range, under the selected filters.
struct CrashesQuery: Hashable, Sendable {
    let key: CrashesKey
    let filters: CrashFilters
}

/// The Crashes filter selections and the values each filter row offers. A row's values are counted
/// with the other rows' selections applied, not its own.
@MainActor @Observable
final class CrashFilterModel {
    static let chipLimit = 5

    private(set) var filters = CrashFilters()
    /// Each row's latest values, shown without counts while the row reloads.
    private var lastOptions: [CrashFilterRow: [CrashFilterOption]] = [:]
    private var key: CrashesKey?
    private let loaders = Dictionary(uniqueKeysWithValues: CrashFilterRow.allCases.map {
        ($0, LoadCoordinator<CrashesQuery, [CrashFilterOption]>())
    })

    /// Selects `value` in its row, or clears the row if it is already selected.
    func toggle(_ value: CrashFilterValue, in row: CrashFilterRow) {
        filters[row] = filters[row]?.label == value.label ? nil : value
    }

    func clear() {
        filters = CrashFilters()
    }

    func state(_ row: CrashFilterRow) -> LoadState<[CrashFilterOption]> {
        loaders[row]?.state ?? .idle
    }

    /// Loads every row whose values aren't already loaded for the current selections.
    func loadOptions(client: GoogleAPIClient, key: CrashesKey, projectNumber: String, app: ProjectApp,
                     force: Bool = false) async {
        self.key = key
        let service = CrashlyticsService(client: client)
        await withTaskGroup(of: Void.self) { group in
            for row in CrashFilterRow.allCases {
                group.addTask { [self] in
                    await load(row, service: service, key: key, projectNumber: projectNumber, app: app, force: force)
                }
            }
        }
    }

    func allOptions(_ row: CrashFilterRow) -> [CrashFilterOption] {
        guard let key, let loader = loaders[row] else { return [] }
        if loader.state.error != nil { return [] }
        if loader.key == query(row, key: key), let options = loader.state.value { return options }
        return (lastOptions[row] ?? []).map { CrashFilterOption(value: $0.value, count: nil) }
    }

    /// The first few values, plus the selected one when it isn't among them.
    func chips(_ row: CrashFilterRow) -> [CrashFilterOption] {
        let all = allOptions(row)
        var chips = Array(all.prefix(Self.chipLimit))
        if let selected = filters[row], !chips.contains(where: { $0.id == selected.label }) {
            chips.append(CrashFilterOption(value: selected, count: all.first { $0.id == selected.label }?.count))
        }
        return chips
    }

    private func query(_ row: CrashFilterRow, key: CrashesKey) -> CrashesQuery {
        CrashesQuery(key: key, filters: filters.removing(row))
    }

    private func load(_ row: CrashFilterRow, service: CrashlyticsService, key: CrashesKey, projectNumber: String,
                      app: ProjectApp, force: Bool) async {
        guard let loader = loaders[row] else { return }
        let query = query(row, key: key)
        if !force, loader.key == query, loader.state.value != nil { return }
        await loader.load(key: query) {
            try await service.filterOptions(row, projectNumber: projectNumber, app: app, range: key.range,
                                            filters: query.filters)
        }
        guard loader.key == query, loader.refreshError == nil, let options = loader.state.value else { return }
        lastOptions[row] = options
        // A device name can gain models once another filter is lifted; the selection must cover
        // them all, or crashes would silently be left out.
        guard query == self.query(row, key: key), let selected = filters[row],
              let current = options.first(where: { $0.id == selected.label }), current.value != selected else { return }
        filters[row] = current.value
    }
}
