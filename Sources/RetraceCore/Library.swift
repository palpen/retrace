import Foundation

public struct LibraryStatus: Sendable {
    public let scopes: [Scope]
    public let keywordsOnly: Bool
    public let bytes: Int?
}

/// Serializes database use. File enumeration and embedding rebuilds yield the actor.
/// No scan job can create its own approval, including jobs finishing after a removal.
public actor Library {
    private let index: SearchIndex
    private let url: URL?
    private let demo: Bool

    public static func open(demo: Bool) async throws -> Library {
        let location = demo ? nil : try Vault.location()
        let key = try location.map(Vault.key) ?? Vault.randomKey()
        let library = try Library(location: location, key: key, demo: demo, model: LocalModel())
        try await library.verify()
        return library
    }

    init(location: URL?, key: Data, demo: Bool, model: (any Embedder)?) throws {
        self.demo = demo
        url = location
        index = try SearchIndex(url: location, key: key, model: model)
        if demo { try index.loadDemo() }
    }

    public func status() throws -> LibraryStatus {
        let scopes = try index.scopes()
        let fallback = index.model == nil || scopes.contains(where: index.needsRebuild)
        let bytes = try? url?.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return LibraryStatus(scopes: scopes, keywordsOnly: fallback, bytes: bytes)
    }

    private func verify() async throws {
        guard !demo else { return }
        for state in try index.scopes() where !state.stale {
            try Task.checkCancellation()
            let ok = await Importer.available(state.grant)
            try Task.checkCancellation()
            guard let current = try? index.scope(state.id), current.grant == state.grant, !current.stale else { continue }
            if ok { index.allowed.insert(state.id) } else { try index.markStale(state.id) }
        }
    }

    public func register(_ grant: Grant, label: String) throws {
        guard !demo else { throw IndexFailure.invalidScope }
        try index.register(grant, label: label)
    }

    public func refresh(_ id: String) async throws {
        guard !demo else { throw IndexFailure.invalidScope }
        let grant = try index.scope(id).grant
        try index.markStale(id)
        try Task.checkCancellation()
        let scan = try await Importer.scan(grant)
        try Task.checkCancellation()
        guard await Importer.available(grant) else { throw IndexFailure.invalidScope }
        try Task.checkCancellation()
        try index.publish(scan, for: grant)
    }

    public func revoke(_ id: String) throws {
        guard !demo else { throw IndexFailure.invalidScope }
        try index.markStale(id)
        try index.revoke(id)
    }

    public func search(_ query: String, sources: Set<SourceKind>, mode: SearchMode) async throws -> SearchResult {
        try await verify()
        try Task.checkCancellation()
        return try index.search(query, sources: sources, mode: mode)
    }

    public func rebuild() async throws {
        for state in try index.scopes() where index.needsRebuild(state) {
            try Task.checkCancellation()
            guard let model = index.model else { return }
            let inputs = try index.rebuildInputs(state.id)
            let vectors = try await Self.encode(inputs, model)
            try Task.checkCancellation()
            try index.install(vectors, for: state)
        }
    }

    private static func encode(_ inputs: [(Int, String)], _ model: any Embedder) async throws -> [(Int, Data)] {
        try inputs.map { id, text in
            try Task.checkCancellation()
            guard let vector = model.embed(text), vector.allSatisfy(\.isFinite) else { throw IndexFailure.model }
            return (id, vector.withUnsafeBytes { Data($0) })
        }
    }
}
