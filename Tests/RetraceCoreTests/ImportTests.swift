import Foundation
import Testing
@testable import RetraceCore

private struct Fixture {
    let root: URL

    init() throws {
        let resolved = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved))
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    @discardableResult
    func put(_ path: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func clean() { try? FileManager.default.removeItem(at: root) }
}

struct ImportTests {
    @Test func codexInterfacesAndContinuation() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let first = """
        {"type":"session_meta","payload":{"id":"a","originator":"codex_cli_rs"}}
        {"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"injected"}]}}
        {"type":"response_item","payload":{"type":"function_call_output","output":"hidden"}}
        {"timestamp":"2026-01-01T01:03:11.123Z","type":"event_msg","payload":{"type":"user_message","message":"How do we pay?","images":["hidden"]}}
        """
        try fixture.put("prior.jsonl", first)
        try fixture.put("continuation.jsonl", first + """

        {"timestamp":"2026-01-01T01:03:12Z","type":"event_msg","payload":{"type":"agent_message","message":"Use coins."}}
        """)
        try fixture.put("desktop.jsonl", """
        {"type":"session_meta","payload":{"id":"b","originator":"Codex Desktop"}}
        {"type":"event_msg","payload":{"type":"user_message","message":"<environment_context>hidden</environment_context>"}}
        {"type":"event_msg","payload":{"type":"user_message","message":"How much?"}}
        """)
        let grant = Grant(source: .codex, access: .live, location: fixture.root.path)
        let result = try await Importer.scan(grant)
        #expect(result.gaps.isEmpty)
        #expect(result.documents.count == 2)
        #expect(result.documents.map(\.title).sorted() == ["How do we pay?", "How much?"])
        let chat = try #require(result.documents.first { $0.title == "How do we pay?" })
        #expect(chat.passages.map(\.speaker) == ["You", "Assistant"])
        #expect(chat.passages.map(\.text) == ["How do we pay?", "Use coins."])
        #expect(chat.date != nil)
        let repeated = try await Importer.scan(grant)
        #expect(result.documents == repeated.documents)
    }

    @Test func claudeVisibleTurnsAndSeparateForks() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        try fixture.put("original.jsonl", """
        {"type":"user","entrypoint":"cli","sessionId":"a","uuid":"1","message":{"role":"user","content":"Start"}}
        {"type":"user","sessionId":"a","uuid":"2","isMeta":true,"message":{"role":"user","content":"hidden"}}
        {"type":"user","sessionId":"a","uuid":"3","message":{"role":"user","content":[{"type":"tool_result","content":"hidden"}]}}
        {"type":"assistant","sessionId":"a","uuid":"4","message":{"role":"assistant","content":[{"type":"thinking","thinking":"hidden"},{"type":"text","text":"Done"},{"type":"image","data":"hidden"}]}}
        {"type":"user","sessionId":"a","uuid":"5","isCompactSummary":true,"message":{"role":"user","content":"hidden"}}
        """)
        try fixture.put("resumed.jsonl", """
        {"type":"user","sessionId":"a","uuid":"6","message":{"role":"user","content":"Next"}}
        """)
        try fixture.put("fork.jsonl", """
        {"type":"user","entrypoint":"claude-desktop","sessionId":"b","uuid":"1","message":{"role":"user","content":"Start"}}
        {"type":"assistant","sessionId":"b","uuid":"7","message":{"role":"assistant","content":"Fork"}}
        """)
        let result = try await Importer.scan(Grant(source: .claude, access: .live, location: fixture.root.path))
        #expect(Set(result.documents.map(\.id)).count == 2)
        #expect(result.gaps.isEmpty)
        #expect(result.documents.map { $0.passages.map(\.text) } == [["Start", "Done", "Next"], ["Start", "Fork"]])
    }

    @Test func excludedContinuationBlocksWholeSessionAndMalformedInputFails() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        try fixture.put("first.jsonl", """
        {"type":"user","sessionId":"same","message":{"role":"user","content":"Private work"}}
        """)
        try fixture.put("second.jsonl", #"""
        {"type":"user","sessionId":"same","cwd":"/demo/Ness\u0069e","message":{"role":"user","content":"Hidden project"}}
        """#)
        let grant = Grant(source: .claude, access: .live, location: fixture.root.path)
        let first = try await Importer.scan(grant)
        #expect(first.documents.isEmpty)
        #expect(!first.gaps.isEmpty)
        try fixture.put("bad.jsonl", "{truncated")
        await #expect(throws: ImportFailure.self) { try await Importer.scan(grant) }
    }

    @Test func markdownSelectionEditsAndRemovals() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let file = try fixture.put("Vault/Engineering.md", """
        ---
        private: hidden
        ---
        # Deliveries
        First decision. <!-- hidden -->
        ## Retry policy
        Wait for 15 seconds.
        ![[private.jpg]] ![caption](image.png) %% Hidden %%
        """)
        try fixture.put("Vault/Not allowed/Private.md", "Hidden")
        try fixture.put("Vault/Other/Closed/Other.md", "Hidden")
        try fixture.put("Vault/.settings/file.md", "Hidden")
        try fixture.put("Vault/NessIE/file.md", "Hidden")
        try fixture.put("Vault/Second.md", "Discuss NeSSie")
        let outside = try fixture.put("Outside.md", "Hidden")
        let alias = fixture.root.appendingPathComponent("Vault/Link.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside)
        let root = fixture.root.appendingPathComponent("Vault").path
        let grant = Grant(source: .obsidian, access: .live, location: root, exclusions: ["Not allowed", "other/closed"])
        #expect(await Importer.available(grant))
        #expect(!(await Importer.available(Grant(source: .obsidian, access: .live, location: alias.path))))
        let scan = try await Importer.scan(grant)
        #expect(scan.documents.count == 1)
        let doc = try #require(scan.documents.first)
        #expect(doc.title == "Engineering")
        #expect(doc.passages.map(\.text) == ["First decision.", "Wait for 15 seconds."])
        #expect(doc.passages.last?.heading == "Deliveries › Retry policy")
        #expect(doc.passages.last?.location == "Line 6")
        try fixture.put("Vault/Engineering.md", "New text")
        let updated = try await Importer.scan(grant)
        #expect(updated.documents.first?.id == doc.id)
        #expect(updated.documents.first?.revision != doc.revision)
        #expect(updated.documents.first?.passages.first?.text == "New text")
        try FileManager.default.removeItem(at: file)
        let removed = try await Importer.scan(grant)
        #expect(removed.documents.isEmpty)
    }

    @Test func snapshotRulesAndSecretPatterns() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        try fixture.put("Good.txt", """
        You: Testing
        Bearer abcd.abcdef
        Assistant: token=secret
        """)
        try fixture.put("Bad.txt", "You: Test\nSystem: hidden\nAssistant: nope")
        try fixture.put("Raw.txt", "unattributed text")
        try fixture.put("Tool.md", "You: <tool_result>hidden</tool_result>")
        let scan = try await Importer.scan(Grant(source: .codex, access: .snapshot, location: fixture.root.path))
        #expect(scan.documents.count == 1)
        #expect(scan.documents.first?.passages.map(\.text) == ["Testing\n[redacted]", "[redacted]"])
        #expect(scan.documents.first?.date == nil)
        let secret = [
            "api_key: abc123", "PASSWORD=abc123", "https://owner:abc123@host", "ghp_abc123456789012345",
            "sk-proj-abc123456789012345", "-----BEGIN RSA PRIVATE KEY-----\nabc123\n-----END RSA PRIVATE KEY-----"
        ]
        for value in secret { #expect(!Privacy.redact(value).contains("abc123")) }
        #expect(Privacy.redact("retry window") == "retry window")
    }

    @Test @MainActor func appleNotesScriptSyntaxAndSyntheticRows() throws {
        // Only compile with the system dictionary. Never run a script in a test.
        let script = try #require(NSAppleScript(source: NotesBridge.script))
        var error: NSDictionary?
        #expect(script.compileAndReturnError(&error))
        let rows: [NotesBridge.Row] = [
            .init(id: "a", title: "Old note", text: "Old text\npassword=secret", date: Date(timeIntervalSince1970: 1)),
            .init(id: "b", title: "Hidden", text: "Nessie", date: nil)
        ]
        let scan = try NotesBridge.parse(.init(rows: rows, skipped: 2))
        #expect(scan.skipped == 3)
        #expect(scan.documents.count == 1)
        #expect(scan.documents.first?.date == Date(timeIntervalSince1970: 1))
        #expect(scan.documents.first?.passages.first?.text == "Old text\n[redacted]")
    }
}
