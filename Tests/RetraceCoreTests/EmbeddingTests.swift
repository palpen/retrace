import Foundation
import RetraceCore
import Testing

@Suite(.enabled(if: LocalModel() != nil, "This Mac has no installed English word embedding."))
struct EmbeddingTests {
    @Test func modelAndQueryUseTheSameRecipe() throws {
        let model = try #require(LocalModel())
        let first = try #require(model.embed("A stolen bicycle!"))
        #expect(!first.isEmpty)
        #expect(first.allSatisfy { $0.isFinite })
        #expect(model.embed("stolen BICYCLE") == first)
        #expect(model.version.contains("-d\(first.count)-"))
        #expect(model.embed("1234567 !")?.isEmpty == true)
    }

    @Test func independentCalibration() throws {
        let model = try #require(LocalModel())
        // Independent from Demo and the ten evaluation topics. Each off-diagonal
        // pairing is a negative. See docs/Evaluation.md for the threshold sweep.
        let examples = [
            ("bicycle theft", "Someone stole the bike from the backyard."),
            ("car maintenance", "Check the engine oil every month."),
            ("abandoned cart", "Customers leave without buying the products in their basket."),
            ("bookstore opening hours", "The book shop opens at nine in the morning."),
            ("running shoes", "Wear your sneakers when you go jogging."),
            ("train travel", "I commuted to work by rail."),
            ("broken screen", "The phone display cracked when I dropped it."),
            ("rain forecast", "Expect showers tomorrow afternoon."),
            ("stomach ache", "My belly hurts after eating ice cream."),
            ("cheap flights", "Airline tickets are less expensive during the winter."),
            ("delayed package", "Your parcel will arrive later than expected."),
            ("lost keys", "I can't find the key to my apartment.")
        ]
        let queries = try examples.map { try #require(model.embed($0.0)) }
        let passages = try examples.map { try #require(model.embed($0.1)) }
        func dot(_ a: [Float], _ b: [Float]) -> Float {
            zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
        }
        var truePositives = 0
        var falsePositives = 0
        for (i, a) in queries.enumerated() {
            for (j, b) in passages.enumerated() {
                let similarity = dot(a, b) / sqrt(dot(a, a) * dot(b, b))
                if similarity >= model.minimumSimilarity {
                    if i == j { truePositives += 1 } else { falsePositives += 1 }
                }
            }
        }
        #expect(truePositives >= 9)
        #expect(falsePositives <= 5)
    }

    @Test func syntheticRetrieval() throws {
        let model = try #require(LocalModel())
        let index = try SearchIndex(url: nil, key: Data(repeating: 37, count: 32), model: model)
        try index.loadDemo()
        let phrase = try index.search("\"retry window\"")
        #expect(Set(phrase.hits.map { $0.document.id }) == ["jobs", "worker"])
        let keyword = try index.search("inexpensive lodging", mode: .keyword)
        #expect(keyword.hits.isEmpty)
        for mode in [SearchMode.semantic, .hybrid] {
            let result = try index.search("inexpensive lodging", mode: mode)
            #expect(!result.keywordsOnly)
            let hit = try #require(result.hits.first)
            #expect(hit.document.id == "trip")
            #expect(hit.matches.first == 1)
            #expect(hit.related)
            #expect(try index.search("tectonic plates", mode: mode).hits.isEmpty)
        }
    }
}
