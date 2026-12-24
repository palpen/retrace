import Foundation

public struct Scope: Codable, Sendable, Identifiable {
    public var id: String { grant.id }
    public let grant: Grant
    public let label: String
    public internal(set) var lastSuccess: Date?
    public internal(set) var stale = true
    public internal(set) var gaps = [String]()
    public internal(set) var skipped = 0
    public internal(set) var count = 0
    var policy: Int = 0
    var model: String?
}

/// The synchronous engine is intentionally non-Sendable. The app owns one inside an actor.
/// Scope membership is checked a second time by the caller before displaying any result.
public final class SearchIndex {
    let db: Cipher
    let model: (any Embedder)?
    static let policy = 1
    var allowed = Set<String>()

    public init(url: URL?, key: Data, model: (any Embedder)?) throws {
        self.model = model
        db = try Cipher(url: url, key: key)
        try db.run("CREATE TABLE IF NOT EXISTS scopes(id TEXT PRIMARY KEY, state BLOB NOT NULL)")
        try db.run("""
            CREATE TABLE IF NOT EXISTS documents(
                id INTEGER PRIMARY KEY, scope TEXT NOT NULL REFERENCES scopes ON DELETE CASCADE,
                identity TEXT NOT NULL, body BLOB NOT NULL, UNIQUE(scope, identity))
            """)
        try db.run("""
            CREATE TABLE IF NOT EXISTS parts(
                id INTEGER PRIMARY KEY, doc INTEGER NOT NULL REFERENCES documents ON DELETE CASCADE,
                ordinal INTEGER NOT NULL, vector BLOB, UNIQUE(doc, ordinal))
            """)
        try db.run("CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(title, heading, body, tokenize='unicode61 remove_diacritics 2')")
        // FTS5 otherwise retains superseded terms in its internal segment tables.
        try db.run("INSERT INTO words(words, rank) VALUES('secure-delete', 1)")
        for var scope in try scopes() where scope.policy != Self.policy {
            try db.transaction {
                try removeDocuments(scope.id)
                scope.count = 0
                scope.stale = true
                scope.policy = Self.policy
                scope.model = nil
                try save(scope)
            }
        }
        // Persisted permissions alone never grant search visibility after restart.
    }

    public func loadDemo() throws {
        for kind in SourceKind.allCases {
            let grant = Grant(id: "demo-" + kind.rawValue, source: kind, access: .live, location: "demo")
            try register(grant, label: kind.label)
            try publish(Scan(documents: Demo.documents[kind] ?? []), for: grant)
        }
    }

    func scopes() throws -> [Scope] {
        try db.rows("SELECT state FROM scopes ORDER BY rowid") {
            try JSONDecoder().decode(Scope.self, from: $0.data(0))
        }
    }

    func scope(_ id: String) throws -> Scope {
        guard let item = try db.rows("SELECT state FROM scopes WHERE id=?", [.text(id)], map: {
            try JSONDecoder().decode(Scope.self, from: $0.data(0))
        }).first else { throw IndexFailure.invalidScope }
        return item
    }

    func register(_ grant: Grant, label: String) throws {
        guard !Privacy.excluded(grant.location), !Privacy.excluded(label),
              !grant.id.isEmpty else { throw IndexFailure.invalidScope }
        let existing = try scopes()
        if let scope = existing.first(where: { $0.id == grant.id }) {
            guard grant == scope.grant else { throw IndexFailure.invalidScope }
            return
        }
        guard !existing.contains(where: { $0.grant.source == grant.source && $0.grant.location == grant.location })
        else { throw IndexFailure.invalidScope }
        try save(Scope(grant: grant, label: Privacy.redact(label), policy: Self.policy))
    }

    private func save(_ scope: Scope) throws {
        try db.run("""
            INSERT INTO scopes(id,state) VALUES(?,?)
            ON CONFLICT(id) DO UPDATE SET state=excluded.state
            """, [.text(scope.id), .blob(try JSONEncoder().encode(scope))])
    }

    private func removeDocuments(_ id: String) throws {
        try db.run("""
            DELETE FROM words WHERE rowid IN
            (SELECT parts.id FROM parts JOIN documents ON documents.id = parts.doc WHERE documents.scope=?)
            """, [.text(id)])
        try db.run("DELETE FROM documents WHERE scope=?", [.text(id)])
    }

    func revoke(_ id: String) throws {
        allowed.remove(id)
        try db.transaction {
            try removeDocuments(id)
            try db.run("DELETE FROM scopes WHERE id=?", [.text(id)])
        }
    }

    func markStale(_ id: String) throws {
        allowed.remove(id)
        var current = try scope(id)
        current.stale = true
        try save(current)
    }

    // Store a complete generation or none of it. A failed model drops the whole
    // vector generation and still permits a complete keyword-only refresh.
    func publish(_ scan: Scan, for grant: Grant) throws {
        var current = try scope(grant.id)
        guard current.grant == grant else { throw IndexFailure.invalidScope }
        var vectorModel = model
        do {
            try db.transaction {
                try removeDocuments(grant.id)
                for document in scan.documents {
                    try Task.checkCancellation()
                    try validate(document)
                    try db.run("INSERT INTO documents(scope,identity,body) VALUES(?,?,?)",
                               [.text(grant.id), .text(document.id), .blob(try JSONEncoder().encode(document))])
                    let docID = db.lastID
                    for (ordinal, part) in document.passages.enumerated() {
                        try Task.checkCancellation()
                        var vector: Value = .null
                        if let active = vectorModel {
                            if let floats = active.embed(part.text), floats.allSatisfy(\.isFinite) {
                                vector = .blob(floats.withUnsafeBytes { Data($0) })
                            } else {
                                vectorModel = nil
                                try clearVectors(grant.id)
                            }
                        }
                        try db.run("INSERT INTO parts(doc,ordinal,vector) VALUES(?,?,?)",
                                   [.int(docID), .int(ordinal), vector])
                        try db.run("INSERT INTO words(rowid,title,heading,body) VALUES(?,?,?,?)",
                                   [.int(db.lastID), .text(document.title), .text(part.heading ?? ""), .text(part.text)])
                    }
                }
                current.count = scan.documents.count
                current.stale = false
                current.lastSuccess = Date()
                current.gaps = scan.gaps
                current.skipped = scan.skipped
                current.policy = Self.policy
                current.model = vectorModel?.version
                try save(current)
            }
            allowed.insert(grant.id)
        } catch {
            try? markStale(grant.id)
            throw error
        }
    }

    private func validate(_ document: Document) throws {
        // Reject unexpected unfiltered input even if a new adapter forgets to sanitize it.
        let fields = [document.title, document.id, document.revision] + document.passages.flatMap {
            [$0.text, $0.heading ?? "", $0.location, $0.speaker ?? ""]
        }
        guard fields.allSatisfy({ !Privacy.excluded($0) && !$0.contains("\0") && Privacy.redact($0) == $0 }) else {
            throw IndexFailure.policy
        }
    }

    private func clearVectors(_ id: String) throws {
        try db.run("UPDATE parts SET vector=NULL WHERE doc IN (SELECT id FROM documents WHERE scope=?)", [.text(id)])
    }

    func needsRebuild(_ scope: Scope) -> Bool {
        model != nil && scope.model != model?.version && !scope.stale && allowed.contains(scope.id)
    }

    func rebuildInputs(_ id: String) throws -> [(Int, String)] {
        try db.rows("""
            SELECT p.id,w.body FROM parts p JOIN words w ON w.rowid=p.id
            JOIN documents d ON p.doc=d.id WHERE d.scope=?
            """, [.text(id)]) { ($0.int(0), $0.text(1)) }
    }

    func install(_ vectors: [(Int, Data)], for previous: Scope) throws {
        var state = try scope(previous.id)
        guard state.grant == previous.grant, state.lastSuccess == previous.lastSuccess,
              needsRebuild(state) else { return }
        try db.transaction {
            for (part, data) in vectors {
                try Task.checkCancellation()
                try db.run("UPDATE parts SET vector=? WHERE id=? AND doc IN (SELECT id FROM documents WHERE scope=?)",
                           [.blob(data), .int(part), .text(state.id)])
            }
            state.model = model?.version
            try save(state)
        }
    }
}
