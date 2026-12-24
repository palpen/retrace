import Foundation

public enum SourceKind: String, Codable, CaseIterable, Sendable {
    case codex, claude, obsidian, appleNotes

    public var label: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .obsidian: "Obsidian"
        case .appleNotes: "Apple Notes"
        }
    }
}

public enum Access: String, Codable, Sendable {
    case live, snapshot
}

public struct Grant: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let source: SourceKind
    public let access: Access
    public let location: String
    public let exclusions: [String]

    public init(id: String = UUID().uuidString, source: SourceKind, access: Access, location: String, exclusions: [String] = []) {
        self.id = id
        self.source = source
        self.access = access
        self.location = location
        self.exclusions = exclusions
    }
}

public struct Document: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let date: Date?
    public let revision: String
    public let passages: [Passage]

    public init(id: String, title: String, date: Date? = nil, revision: String, passages: [Passage]) {
        self.id = id
        self.title = title
        self.date = date
        self.revision = revision
        self.passages = passages
    }
}

public struct Passage: Codable, Sendable, Equatable {
    public let text: String
    public let speaker: String?
    public let heading: String?
    public let location: String

    public init(text: String, speaker: String? = nil, heading: String? = nil, location: String) {
        self.text = text
        self.speaker = speaker
        self.heading = heading
        self.location = location
    }
}

public struct Scan: Sendable {
    public let documents: [Document]
    public let skipped: Int
    public let gaps: [String]

    public init(documents: [Document], skipped: Int = 0, gaps: [String] = []) {
        self.documents = documents
        self.skipped = skipped
        self.gaps = gaps
    }
}

public enum SearchMode: String, CaseIterable, Sendable {
    case hybrid, keyword, semantic
}

public struct SearchHit: Identifiable, Sendable {
    public let source: SourceKind
    public let document: Document
    public let matches: [Int]
    public let relatedMatches: Set<Int>
    public var related: Bool { matches.first.map(relatedMatches.contains) ?? false }
    public let scopeID: String

    public var id: String { scopeID + "/" + document.id }
}

public struct SearchResult: Sendable {
    public let hits: [SearchHit]
    public let keywordsOnly: Bool
}

public protocol Embedder: Sendable {
    var version: String { get }
    var minimumSimilarity: Float { get }
    func embed(_ text: String) -> [Float]?
}
