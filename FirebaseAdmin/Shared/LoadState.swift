import Foundation

enum LoadState<Value: Sendable>: Sendable {
    case idle
    case loading
    case loaded(Value)
    case failed(GoogleAPIError)

    var value: Value? {
        if case let .loaded(value) = self { value } else { nil }
    }

    var error: GoogleAPIError? {
        if case let .failed(error) = self { error } else { nil }
    }

    var isLoading: Bool {
        if case .loading = self { true } else { false }
    }
}

extension LoadState: Equatable where Value: Equatable {}
