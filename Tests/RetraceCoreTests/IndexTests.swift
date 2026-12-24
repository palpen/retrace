import Foundation
import Testing
@testable import RetraceCore

private struct TestModel: Embedder {
    var version = "one"
    var minimumSimilarity: Float = 0.9
    var fail = false

    func embed(_ text: String) -> [Float]? {
        if fail { return nil }
        return text.contains("garden") || text.contains("flowers") ? [1, 0] : [0, 1]
    }
}

struct IndexTests {
    private let key = Data(repeating: 12, count: 32)
    private let grant = Grant(source: .obsidian, access: .live, location: "/fictional")

    private func temp() throws -> URL {
        let manager = FileManager.default
        let root = try #require(realpath(manager.temporaryDirectory.path, nil))
        defer { free(root) }
        let url = URL(fileURLWithPath: String(cString: root)).appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func scan(_ text: String = "garden canary898xyz") -> Scan {
        Scan(documents: [Document(id: "1", title: "A note", revision: "1",
                                  passages: [Passage(text: text, location: "Section 1")])])
    }

    @Test func encryptionRefreshAndRevocation() throws {
        let directory = try temp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("data.db")
        do {
            let index = try SearchIndex(url: url, key: key, model: TestModel())
            try index.register(grant, label: "Sample")
            for _ in 0..<2 { try index.publish(scan(), for: grant) }
            #expect(try index.search("canary898xyz", mode: .keyword).hits.count == 1)
            #expect(try index.search("flowers", mode: .semantic).hits.count == 1)
            let data = try Data(contentsOf: url)
            #expect(data.count > 4096)
            #expect(data.range(of: Data("canary898xyz".utf8)) == nil)
            #expect(data.range(of: Data("SQLite format".utf8)) == nil)
        }
        #expect(throws: IndexFailure.locked) {
            _ = try SearchIndex(url: url, key: Data(repeating: 33, count: 32), model: nil)
        }
        do {
            let index = try SearchIndex(url: url, key: key, model: TestModel())
            #expect(try index.search("canary898xyz").hits.isEmpty)
            index.allowed.insert(grant.id)
            #expect(try index.search("canary898xyz").hits.count == 1)
            try index.publish(scan("phone charger"), for: grant)
            #expect(try index.search("canary898xyz", mode: .keyword).hits.isEmpty)
            #expect(try index.search("flowers", mode: .semantic).hits.isEmpty)
            #expect(try index.search("phone").hits.count == 1)
            try index.revoke(grant.id)
            #expect(throws: IndexFailure.invalidScope) { try index.publish(scan(), for: grant) }
        }
        let index = try SearchIndex(url: url, key: key, model: TestModel())
        #expect(try index.scopes().isEmpty)
        for table in ["words", "documents", "parts"] {
            #expect(try index.db.rows("SELECT count(*) FROM " + table) { $0.int(0) } == [0])
        }
    }

    @Test func staleOnPrivacyFailureAndModelFallback() throws {
        let index = try SearchIndex(url: nil, key: key, model: TestModel(fail: true))
        try index.register(grant, label: "Sample")
        try index.publish(scan(), for: grant)
        let result = try index.search("garden")
        #expect(result.keywordsOnly)
        #expect(result.hits.count == 1)
        let last = try index.scope(grant.id).lastSuccess
        for bad in ["Nessie", "password=fictional"] {
            #expect(throws: IndexFailure.policy) { try index.publish(scan(bad), for: grant) }
            let status = try index.scope(grant.id)
            #expect(status.lastSuccess == last)
            #expect(status.stale)
            #expect(try index.search("garden").hits.isEmpty)
        }
        try index.publish(scan("replaced"), for: grant)
        #expect(try index.search("garden").hits.isEmpty)
    }

    @Test func modelChangeRebuildsFromStoredText() async throws {
        let directory = try temp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("search.db")
        let file = directory.appendingPathComponent("sample.md")
        try Data("garden".utf8).write(to: file)
        let approval = Grant(source: .obsidian, access: .live, location: file.path)
        do {
            let store = try Library(location: url, key: key, demo: false, model: TestModel())
            try await store.register(approval, label: "Test")
            try await store.refresh(approval.id)
        }
        let store = try Library(location: url, key: key, demo: false, model: TestModel(version: "two"))
        let first = try await store.search("garden", sources: [.obsidian], mode: .hybrid)
        #expect(first.keywordsOnly)
        #expect(first.hits.count == 1)
        try await store.rebuild()
        let second = try await store.search("flowers", sources: [.obsidian], mode: .semantic)
        #expect(!second.keywordsOnly)
        #expect(second.hits.count == 1)
        try FileManager.default.removeItem(at: file)
        #expect(try await store.search("garden", sources: [.obsidian], mode: .hybrid).hits.isEmpty)
        #expect(try await store.status().scopes.first?.stale == true)
        try await store.revoke(approval.id)
        #expect(try await store.status().scopes.isEmpty)
    }
}
