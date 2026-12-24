import Foundation
import CryptoKit

public enum Privacy {
    // Inspect the original inputs before redaction, including names, paths and chat metadata.
    public static func excluded(_ text: String) -> Bool {
        let normalized = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                      locale: Locale(identifier: "en_US_POSIX"))
        return normalized.contains("nessie")
    }

    private static let secretPatterns = [
        #"(?s)-----BEGIN [^\r\n]*PRIVATE KEY-----.*?(?:-----END [^\r\n]*PRIVATE KEY-----|\z)"#,
        #"(?i)\b(?:[\w-]*[_-])?(?:api[_ -]?key|private[_ -]?key|password|passwd|passphrase|pwd|secret|client[_ -]?secret|(?:access|refresh|auth)?[_ -]?token|authorization|cookie|session[_ -]?id)['"]?\s*[:=][^\r\n]*"#,
        #"(?i)\b(?:bearer|basic)\s+[a-z\d._~+/=-]{6,}"#,
        #"(?i)\b[a-z][a-z0-9+.-]*://[^\s/@]+:[^\s/@]+@"#,
        #"(?:sk-(?:proj-|ant-)?|g[h]p_|gh[osru]_|github_pat_|glpat-|xox[baprs]-|AIza|(?:AKIA|ASIA)|(?:sk|rk)_(?:live|test)_)[a-zA-Z0-9_=-]{12,}"#,
        #"\beyJ[\w-]{4,}\.[\w-]{4,}\.[\w-]{4,}"#,
        #"(?i)data:[^\s;,]+;base64,[a-z0-9+/=]+"#
    ].map { try! NSRegularExpression(pattern: $0) }

    public static func redact(_ text: String) -> String {
        secretPatterns.reduce(text) { current, pattern in
            pattern.stringByReplacingMatches(in: current, range: NSRange(current.startIndex..., in: current),
                                             withTemplate: "[redacted]")
        }
    }

    // Skip whole turns containing recognized machine frames. Stripping only a prefix could
    // expose the remainder of a system reminder, command response or attachment as prose.
    static func hasMachineFrame(_ text: String) -> Bool {
        let pattern = #"(?i)<\/?(?:system(?:-reminder)?|developer|instructions|environment_context|permissions|local-command[^>]*|command-[^>]*|tool[_-](?:result|use|output|response|call)|attachment|ide_[^>]*|task-notification|user-prompt-submit-hook|context|turn_aborted|subagent_notification|skills_instructions|user_instructions|image|file|input_file|input_image)(?:\s|>|/)"#
        return text.range(of: pattern, options: .regularExpression) != nil
            || text.localizedCaseInsensitiveContains("# AGENTS.md instructions")
    }
}

// Identifiers never contain a source path or note title. Only sanitized text is
// used to generate the revision retained alongside an indexed document.
func importDigest(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
}

func importedDocument(key: String, title: String, date: Date?, passages: [Passage]) -> Document? {
    guard !passages.isEmpty, !Privacy.excluded(title) else { return nil }
    let title = String(Privacy.redact(title).prefix(120))
    let revision = ([title, String(date?.timeIntervalSince1970 ?? 0)] + passages.flatMap {
        [$0.text, $0.heading ?? "", $0.speaker ?? "", $0.location]
    }).joined(separator: "\u{0}")
    return Document(id: importDigest(key), title: title, date: date, revision: importDigest(revision),
                    passages: passages)
}

// Keep large sections and long replies usable with a compact sentence embedding model.
func importChunks(_ text: String) -> [String] {
    var remaining = text[...]
    var result: [String] = []
    while !remaining.isEmpty {
        var end = remaining.index(remaining.startIndex, offsetBy: 800, limitedBy: remaining.endIndex)
            ?? remaining.endIndex
        if end < remaining.endIndex,
           let split = remaining[..<end].suffix(280).lastIndex(where: { $0.isWhitespace }) {
            end = remaining.index(after: split)
        }
        let chunk = remaining[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        if !chunk.isEmpty { result.append(chunk) }
        remaining = remaining[end...]
    }
    return result
}
