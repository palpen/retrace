import Foundation

private struct Turn {
    let speaker: String
    let text: String
    var date: Date?

    func passages(_ index: Int) -> [Passage] {
        let chunks = importChunks(Privacy.redact(text))
        return chunks.enumerated().map { number, chunk in
            let part = chunks.count == 1 ? "" : " · part \(number + 1)"
            return Passage(text: chunk, speaker: speaker, location: "Turn \(index + 1)" + part)
        }
    }
}

func snapshotTurns(_ text: String) -> [Passage] {
    var turns: [Turn] = []
    var lines: [String] = []
    var speaker: String?
    func flush() {
        if let speaker { turns.append(Turn(speaker: speaker, text: lines.joined(separator: "\n"))) }
        lines.removeAll(keepingCapacity: true)
    }
    for line in text.components(separatedBy: .newlines) {
        let line = line.trimmingCharacters(in: .whitespaces)
        if let role = ["You:", "User:", "Assistant:"].first(where: { line.hasPrefix($0) }) {
            flush()
            speaker = role == "Assistant:" ? "Assistant" : "You"
            lines.append(String(line.dropFirst(role.count)))
        } else if line.range(of: #"(?i)^(system|developer|tool|tool result|output|attachment|instruction|thinking|reasoning)\s*:"#, options: .regularExpression) != nil
                    || speaker == nil && !line.isEmpty {
            return []
        } else {
            lines.append(line)
        }
    }
    flush()
    return turns.enumerated().flatMap { $1.passages($0) }
}

// A session can have multiple exports or continuations. Merge turns only within
// a stable session ID. Forks with distinct IDs retain independent context.
struct TranscriptCollection {
    private typealias Object = [String: Any]
    private struct Session {
        var turns: [Turn] = []
        var seen: Set<String> = []
    }
    let source: SourceKind
    private var sessions: [String: Session] = [:]
    private var blocked: Set<String> = []
    private var interfaces: Set<String> = []
    private(set) var skipped = 0

    init(source: SourceKind) { self.source = source }

    var coverage: [String] {
        ["Desktop", "CLI"].compactMap {
            interfaces.contains($0) ? nil : "\($0) coverage unconfirmed."
        }
    }

    mutating func append(_ raw: String) throws {
        var codexID: String?
        var origin = ""
        var found: Set<String> = []
        var count = 0
        var excluded = Privacy.excluded(raw)
        for (offset, line) in raw.split(whereSeparator: \.isNewline).enumerated() {
            try Task.checkCancellation()
            guard let item = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object else {
                throw ImportFailure.invalidFormat
            }
            // JSON may encode letters as Unicode escapes. Also inspect decoded fields.
            if !excluded, line.contains("\\u") { excluded = Self.containsExcluded(item) }
            let type = item["type"] as? String
            let id, speaker, text: String
            if source == .codex {
                guard let payload = item["payload"] as? Object else { continue }
                if type == "session_meta" {
                    codexID = payload["id"] as? String
                    if let codexID { found.insert(codexID) }
                    origin = (payload["originator"] as? String ?? payload["source"] as? String ?? "").lowercased()
                    if payload["source"] is Object || payload["agent_nickname"] != nil { excluded = true }
                    continue
                }
                // Only visible events. The parallel response_item stream also contains
                // injected user-role context, reasoning, tool output and duplicate turns.
                guard type == "event_msg", let codexID, let message = payload["message"] as? String else { continue }
                switch payload["type"] as? String {
                case "user_message": speaker = "You"
                case "agent_message": speaker = "Assistant"
                default: continue
                }
                text = message
                id = codexID
            } else {
                guard let session = item["sessionId"] as? String else { continue }
                found.insert(session)
                guard type == "user" || type == "assistant",
                      item["isMeta"] as? Bool != true, item["isSidechain"] as? Bool != true,
                      item["isCompactSummary"] as? Bool != true, item["isApiErrorMessage"] as? Bool != true,
                      item["toolUseResult"] == nil, item["agentId"] == nil,
                      let message = item["message"] as? Object, let role = message["role"] as? String,
                      role == type, let visible = Self.claudeText(message["content"]) else { continue }
                speaker = role == "user" ? "You" : "Assistant"
                origin = (item["entrypoint"] as? String ?? "").lowercased()
                text = visible
                id = session
            }
            guard !excluded, !id.isEmpty, !blocked.contains(id), !Privacy.hasMachineFrame(text),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            count += 1
            if origin.contains("desktop") { interfaces.insert("Desktop") }
            else if ["cli", "codex_cli_rs", "codex-tui", "codex_cli"].contains(origin) { interfaces.insert("CLI") }
            let timestamp = item["timestamp"] as? String
            let key = item["uuid"] as? String ?? importDigest("\(timestamp ?? String(offset))|"+speaker+"|"+text)
            guard sessions[id, default: Session()].seen.insert(key).inserted else { continue }
            let date = timestamp.flatMap {
                (try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                    ?? (try? Date($0, strategy: .iso8601))
            }
            sessions[id, default: Session()].turns.append(Turn(speaker: speaker, text: text, date: date))
        }
        if excluded {
            blocked.formUnion(found)
            for id in found { sessions[id] = nil }
        }
        if count == 0 || excluded { skipped += 1 }
    }

    private static func containsExcluded(_ value: Any) -> Bool {
        if let text = value as? String { return Privacy.excluded(text) }
        if let list = value as? [Any] { return list.contains(where: containsExcluded) }
        if let map = value as? Object { return map.values.contains(where: containsExcluded) }
        return false
    }

    private static func claudeText(_ content: Any?) -> String? {
        if let string = content as? String { return string }
        guard let blocks = content as? [Object] else { return nil }
        return blocks.compactMap { block -> String? in
            guard block["type"] as? String == "text" else { return nil }
            return block["text"] as? String
        }.joined(separator: "\n")
    }

    func documents() throws -> [Document] {
        try sessions.keys.sorted().compactMap { id in
            try Task.checkCancellation()
            guard var turns = sessions[id]?.turns else { return nil }
            if turns.allSatisfy({ $0.date != nil }) {
                turns.sort { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            }
            let passages = turns.enumerated().flatMap { $1.passages($0) }
            let opening = passages.first(where: { $0.speaker == "You" }) ?? passages.first
            let title = opening?.text.components(separatedBy: .newlines).first ?? source.label
            return importedDocument(key: source.rawValue + ":" + id, title: title,
                                    date: turns.compactMap(\.date).max(), passages: passages)
        }
    }
}
