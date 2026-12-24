import Foundation
import NaturalLanguage
import os

/// Pool the system's English word vectors using the same recipe for short queries
/// and passages. Only an installed model is used. No asset download is requested.
public final class LocalModel: Embedder {
    public let version: String
    public let minimumSimilarity: Float = 0.55
    private let model: OSAllocatedUnfairLock<NLEmbedding>

    // Keep the recipe versioned with the embedding. Stop words otherwise dominate
    // the mean and increase similarity between unrelated dialogue turns.
    private static let stopWords = Set("""
        a an the and of if or to around for is was its in through at with on that it
        i my we our this they are will can do shall may have so where how why should
        what us from after before be as without when into has until you your their
        he she his her yes were had does any during about other
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    public init?() {
        guard let embedding = NLEmbedding.wordEmbedding(for: .english) else { return nil }
        version = "apple-word-en-r\(embedding.revision)-d\(embedding.dimension)-mean-v1"
        model = OSAllocatedUnfairLock(uncheckedState: embedding)
    }

    public func embed(_ text: String) -> [Float]? {
        let tokens = text.lowercased().components(separatedBy: CharacterSet.letters.inverted)
        // NLEmbedding is not Sendable. Serialize access and never expose the instance.
        return model.withLock { embedding in
            var sum = [Float](repeating: 0, count: embedding.dimension)
            var count = 0
            for token in tokens where !token.isEmpty && !Self.stopWords.contains(token) {
                guard let vector = embedding.vector(for: token) else { continue }
                guard vector.count == sum.count else { return nil }
                for i in vector.indices { sum[i] += Float(vector[i]) }
                count += 1
            }
            guard count > 0 else { return [] }
            guard sum.allSatisfy(\.isFinite) else { return nil }
            return sum.map { $0 / Float(count) }
        }
    }
}
