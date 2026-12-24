import Foundation
import Testing
@testable import RetraceCore

struct SearchTests {
    // Fixed cosines make these checks independent of OS model availability and revision.
    private struct Directions: Embedder {
        let version = "test-directions-v1"
        let minimumSimilarity: Float = 0.75

        func embed(_ text: String) -> [Float]? {
            if text.hasPrefix("Orthogonal ") { return [0, 1] }
            if text.hasPrefix("Weak ") { return [0.6, 0.8] }
            if text.hasPrefix("Close ") { return [0.8, 0.6] }
            if text.hasPrefix("Unknown ") { return [] }
            return [5, 0]
        }
    }

    private func index() throws -> SearchIndex {
        try SearchIndex(url: nil, key: Data(repeating: 42, count: 32), model: Directions())
    }

    private func doc(_ name: String, _ passages: [String], heading: String? = nil) -> Document {
        Document(id: name, title: name, revision: "fixture", passages: passages.enumerated().map {
            Passage(text: $0.element, heading: heading, location: "Part \($0.offset + 1)")
        })
    }

    private func add(_ documents: [Document], from source: SourceKind, to index: SearchIndex) throws {
        let grant = Grant(source: source, access: .snapshot, location: UUID().uuidString)
        try index.register(grant, label: source.label)
        try index.publish(Scan(documents: documents), for: grant)
    }

    @Test func fusionCountsDocumentsOncePerList() throws {
        let index = try index()
        try add([
            doc("literal", Array(repeating: "Orthogonal orbit", count: 12)),
            doc("agreement", ["Close orbit around the sun in our solar system"]),
            doc("semantic", ["Earth circles the sun."]),
            doc("below cutoff", ["Weak association with astronomy."]),
            doc("unrecognized", ["Unknown symbols."])
        ], from: .codex, to: index)

        let lexical = try index.search("orbit", mode: .keyword).hits
        #expect(lexical.map(\.document.id) == ["literal", "agreement"])
        #expect(lexical.first?.matches.count == 12)

        let semantic = try index.search("orbit", mode: .semantic).hits
        #expect(semantic.map(\.document.id) == ["semantic", "agreement"])
        #expect(semantic.map(\.related) == [true, false])

        // Rank two in each method beats a single rank-one vote. The twelve lexical
        // hits from one chat must not supply twelve votes or crowd out other items.
        let hybrid = try index.search("orbit").hits
        #expect(hybrid.first?.document.id == "agreement")
        #expect(hybrid.first?.matches == [0])
        #expect(Set(hybrid.map(\.document.id)) == ["literal", "semantic", "agreement"])
    }

    @Test func phrasesGateEveryMethodBeforeTruncation() throws {
        let index = try index()
        let distractions = (0..<8).map { doc("Other \($0)", ["Orbit launch delayed window"]) }
        try add(distractions + [
            doc("body", ["Window launch", "Close launch window for the first flight"]),
            doc("Launch window", ["Close forecast"]),
            doc("section", ["Close schedule"], heading: "Launch window")
        ], from: .obsidian, to: index)

        for mode in SearchMode.allCases {
            let hits = try index.search("“launch window” orbit", mode: mode).hits
            #expect(Set(hits.map(\.document.id)) == ["body", "Launch window", "section"])
            #expect(hits.first { $0.document.id == "body" }?.matches == [1])
            let both = try index.search("\"launch window\" \"first flight\"", mode: mode)
            #expect(both.hits.map(\.document.id) == ["body"])
        }
    }

    @Test func distinctTopFiveAndScopeIdentity() throws {
        let index = try index()
        let duplicate = doc("A", ["Orbit", "Orbit"])
        try add([duplicate], from: .claude, to: index)
        try add([duplicate], from: .claude, to: index)
        try add([duplicate], from: .appleNotes, to: index)
        try add((0..<8).map { doc("Chat \($0)", ["Orbit", "Orbit"]) }, from: .codex, to: index)
        for mode in SearchMode.allCases {
            let top = try index.search("orbit", mode: mode)
            #expect(top.hits.count == 5)
            #expect(Set(top.hits.map { $0.source.rawValue + $0.document.id }).count == 5)
            let pair = try index.search("orbit", sources: [.claude, .appleNotes], mode: mode).hits
            #expect(pair.count == 2)
            #expect(Set(pair.map(\.source)) == [.claude, .appleNotes])
            let absent = try index.search("orbit", sources: [.obsidian], mode: mode)
            #expect(absent.hits.isEmpty)
            #expect(try index.search("orbit", sources: [], mode: mode).hits.isEmpty)
        }
    }

    @Test func aTitleMatchIsNotRepeatedForEverySection() throws {
        let index = try index()
        try add([doc("launch", ["Overview", "launch next Friday", "Budget"])], from: .obsidian, to: index)
        let keyword = try index.search("launch", mode: .keyword)
        #expect(keyword.hits.first?.matches == [1])
        let hybrid = try index.search("launch")
        #expect(hybrid.hits.first?.relatedMatches == [0, 2])
    }

    @Test func oddQueriesAreData() throws {
        let index = try index()
        try add([
            doc("report", ["Keep quiet OR leave.", "Check ERR-PAY-204."]),
            doc("other", ["Keep calm.", "Other words."])
        ], from: .appleNotes, to: index)
        for query in ["", "   ", "\"\"", "*****", "🪐", "keep\0calm", String(repeating: "x", count: 513)] {
            #expect(try index.search(query).hits.isEmpty)
        }
        let literal = try index.search("OR", mode: .keyword)
        #expect(literal.hits.map(\.document.id) == ["report"])
        let partialQuote = try index.search("\"keep quiet", mode: .keyword)
        #expect(partialQuote.hits.map(\.document.id) == ["report"])
        _ = try index.search("OR : * NEAR( ) - \" ; DROP TABLE words", mode: .keyword)
        let exact = try index.search("ERR-PAY-204", mode: .keyword)
        #expect(exact.hits.first?.matches == [1])
    }
}
