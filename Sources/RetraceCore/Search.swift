import Foundation
import Accelerate

/// Treat all text as data, including FTS operators. Adjacent words within
/// quotes or a punctuation-delimited identifier form an FTS token phrase.
struct Query {
    let required: String?
    let expression: String
    let text: String

    init?(_ raw: String) {
        let cleaned = raw.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
        guard cleaned.count <= 512, !cleaned.contains("\0") else { return nil }
        var phrases = [String]()
        var terms = [String]()
        for (index, piece) in cleaned.components(separatedBy: "\"").enumerated() {
            let parts = index.isMultiple(of: 2) ? piece.split(whereSeparator: \.isWhitespace).map(String.init) : [piece]
            for part in parts {
                guard part.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
                let literal = "\"" + part + "\""
                if index.isMultiple(of: 2) { terms.append(literal) } else { phrases.append(literal) }
            }
        }
        guard !terms.isEmpty || !phrases.isEmpty else { return nil }
        let gate = phrases.joined(separator: " AND ")
        required = gate.isEmpty ? nil : gate
        // Requiring a phrase must not turn all unquoted words into requirements.
        let weighted = (terms + phrases).joined(separator: " OR ")
        expression = gate.isEmpty || terms.isEmpty ? (gate.isEmpty ? weighted : gate) : "(\(gate)) AND (\(weighted))"
        text = cleaned.replacingOccurrences(of: "\"", with: " ")
    }
}

private struct Candidate {
    var doc: Int
    var identity: String
    var scope: String
    var ordinal: Int
    var similarity: Float = 0
    var titleOnly = false
}

private struct Ranked {
    var best: Candidate
    var score: Double = 0
    var matches = [Int]()
    var literal = Set<Int>()
    var included = Set<Int>()
}

extension SearchIndex {
    public func search(_ query: String, sources: Set<SourceKind> = Set(SourceKind.allCases),
                       mode: SearchMode = .hybrid) throws -> SearchResult {
        let eligible = try scopes().filter {
            allowed.contains($0.id) && !$0.stale && $0.policy == Self.policy && sources.contains($0.grant.source)
        }
        var fallback = model == nil || eligible.contains { $0.model != model?.version }
        guard !eligible.isEmpty, let query = Query(query) else { return SearchResult(hits: [], keywordsOnly: fallback) }
        let kinds = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, $0.grant.source) })
        let placeholders = eligible.map { _ in "?" }.joined(separator: ",")
        let params = eligible.map { Value.text($0.id) }
        let base = """
            SELECT d.id,d.identity,d.scope,p.ordinal,p.vector
            FROM parts p JOIN documents d ON d.id=p.doc
            """
        let filter = " WHERE d.scope IN (\(placeholders))"
        let matching = " JOIN words ON words.rowid=p.id" + filter + " AND words MATCH ?"
        func candidate(_ row: Row) -> Candidate {
            Candidate(doc: row.int(0), identity: row.text(1), scope: row.text(2), ordinal: row.int(3))
        }

        var semantic = [Candidate]()
        if mode != .keyword, !fallback, let model {
            if let vector = model.embed(query.text), vector.allSatisfy(\.isFinite) {
                if !vector.isEmpty {
                    let sql = base + (query.required == nil ? filter : matching)
                    let bindings = params + (query.required.map { [Value.text($0)] } ?? [])
                    let norm = sqrt(vDSP.sumOfSquares(vector))
                    try db.each(sql, bindings) { row in
                        try Task.checkCancellation()
                        let bytes = row.data(4)
                        guard !bytes.isEmpty else { return }
                        guard bytes.count == vector.count * MemoryLayout<Float>.stride else {
                            fallback = true
                            return
                        }
                        var other = [Float](repeating: 0, count: vector.count)
                        _ = other.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
                        let cosine = vDSP.dot(vector, other) / (norm * sqrt(vDSP.sumOfSquares(other)))
                        if cosine.isFinite && cosine >= model.minimumSimilarity {
                            var item = candidate(row)
                            item.similarity = cosine
                            semantic.append(item)
                        }
                    }
                    semantic.sort { $0.similarity > $1.similarity }
                }
            } else { fallback = true }
        }
        if fallback { semantic.removeAll() }
        // Titles are searchable from every passage for phrase filtering. Avoid
        // presenting every passage as a separate match on a title alone.
        let wordSelect = """
            SELECT d.id,d.identity,d.scope,p.ordinal,
                   highlight(words,1,'[',']')=words.heading AND highlight(words,2,'[',']')=words.body
            FROM parts p JOIN documents d ON d.id=p.doc
            """
        let raw = try db.rows(wordSelect + matching + " ORDER BY bm25(words, 2.0, 1.5, 1.0), p.id",
                              params + [.text(query.expression)]) { row in
            try Task.checkCancellation()
            var item = candidate(row)
            item.titleOnly = row.int(4) != 0
            return item
        }
        var represented = Set(raw.filter { !$0.titleOnly }.map(\.doc))
        let lexical = raw.filter { !$0.titleOnly || represented.insert($0.doc).inserted }

        var ranked = [String: Ranked]()
        // Collapse to one vote per source document per method BEFORE fusion.
        for (list, literal) in [(lexical, true), (semantic, false)] {
            var seen = Set<String>()
            for item in list {
                guard let kind = kinds[item.scope] else { continue }
                let key = kind.rawValue + "/" + item.identity
                if mode == .semantic && !fallback && literal { continue }
                var value = ranked[key] ?? Ranked(best: item)
                if seen.insert(key).inserted { value.score += 1 / (60 + Double(seen.count)) }
                if item.doc == value.best.doc {
                    if value.included.insert(item.ordinal).inserted { value.matches.append(item.ordinal) }
                    if literal { value.literal.insert(item.ordinal) }
                }
                ranked[key] = value
            }
        }
        let top = ranked.values.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.literal.isEmpty != $1.literal.isEmpty { return !$0.literal.isEmpty }
            return $0.best.doc < $1.best.doc
        }.prefix(5)
        let hits = try top.map { result -> SearchHit in
            let item = result.best
            guard let source = kinds[item.scope],
                  let document = try db.rows("SELECT body FROM documents WHERE id=?", [.int(item.doc)], map: {
                      try JSONDecoder().decode(Document.self, from: $0.data(0))
                  }).first else { throw IndexFailure.database }
            let literal = mode == .semantic && !fallback
                ? Set(lexical.filter { $0.doc == item.doc }.map(\.ordinal))
                : result.literal
            return SearchHit(source: source, document: document, matches: result.matches,
                             relatedMatches: result.included.subtracting(literal), scopeID: item.scope)
        }
        return SearchResult(hits: hits, keywordsOnly: fallback)
    }
}
