import Foundation

@testable import WorkStore

/// Every mutation test runs against both implementations so their semantics
/// are pinned to be identical.
enum StoreKind: String, CaseIterable {
    case memory, sqlite
}

func makeStore(_ kind: StoreKind) throws -> any WorkStoreProtocol {
    switch kind {
    case .memory:
        return InMemoryWorkStore()
    case .sqlite:
        return try SQLiteWorkStore(path: "", inMemory: true)
    }
}
