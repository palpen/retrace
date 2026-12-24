import RetraceCore

/// Freeze these judgments before calibration. A hit must open at this exact passage.
struct Topic {
    enum Kind { case phrase, paraphrase, identifier, words }
    struct Expected {
        let source: SourceKind
        let id: String
        let passage: Int

        init(_ source: SourceKind, _ id: String, _ passage: Int) {
            self.source = source
            self.id = id
            self.passage = passage
        }
    }
    let query: String
    let kind: Kind
    let expected: [Expected]

    init(_ query: String, _ kind: Kind, _ expected: Expected...) {
        self.query = query
        self.kind = kind
        self.expected = expected
    }

    var spansChatAndNote: Bool {
        expected.contains { [.claude, .codex].contains($0.source) } &&
        expected.contains { [.appleNotes, .obsidian].contains($0.source) }
    }

    static let pilot: [Topic] = [
        Topic("retry window", .words, .init(.codex, "jobs", 0), .init(.obsidian, "worker", 0)),
        Topic("\"release checklist\"", .phrase, .init(.claude, "release", 1), .init(.appleNotes, "launch", 0)),
        Topic("BUILD_7421", .identifier, .init(.codex, "runner", 1)),
        Topic("ERR-PAY-204", .identifier, .init(.obsidian, "payments", 1)),
        Topic("inexpensive lodging", .paraphrase, .init(.appleNotes, "trip", 1)),
        Topic("photo storage", .paraphrase, .init(.claude, "images", 1)),
        Topic("cooking pasta", .paraphrase, .init(.appleNotes, "supper", 1)),
        Topic("battery drain", .words, .init(.claude, "power", 0), .init(.obsidian, "lab", 0)),
        Topic("\"decision log\"", .phrase, .init(.obsidian, "log", 0)),
        Topic("migration plan", .words, .init(.codex, "schema", 1), .init(.appleNotes, "cutover", 0))
    ]
}
