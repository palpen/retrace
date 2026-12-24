import Foundation
import Carbon

func noteSections(_ raw: String) -> [Passage] {
    // Remove metadata and embedded content before splitting to avoid indexing their
    // captions, base64 data, or headings. Ordinary links always remain inert text.
    let patterns = [
        #"(?s)\A\uFEFF?---\h*\R.*?(?:\R---\h*(?:\R|\z)|\z)"#,
        #"(?s)<!--.*?(?:-->|\z)|%%.*?(?:%%|\z)"#,
        #"!\[\[.*?\]\]|!\[[^]\r\n]*\]\([^\r\n)]*\)"#,
        #"(?i)<(?:img|audio|video|object|embed|iframe)\b[^>]*>"#
    ]
    var visible = raw.replacingOccurrences(of: "\r\n", with: "\n")
    for pattern in patterns {
        let expression = try! NSRegularExpression(pattern: pattern)
        let matches = expression.matches(in: visible, range: NSRange(visible.startIndex..., in: visible))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: visible) else { continue }
            let breaks = visible[range].filter(\.isNewline)
            visible.replaceSubrange(range, with: " " + breaks)
        }
    }
    var passages: [Passage] = []
    var body: [String] = []
    var headings: [(Int, String)] = []
    var start = 1
    var fence: String?
    func emit() {
        let heading = headings.isEmpty ? nil : headings.map(\.1).joined(separator: " › ")
        let chunks = importChunks(body.joined(separator: "\n"))
        for (index, text) in chunks.enumerated() {
            let part = chunks.count == 1 ? "" : " · part \(index + 1)"
            passages.append(Passage(text: text, heading: heading, location: "Line \(start)" + part))
        }
        body.removeAll(keepingCapacity: true)
    }
    for (index, line) in Privacy.redact(visible).components(separatedBy: .newlines).enumerated() {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let marker = fence {
            if trimmed.hasPrefix(marker) { fence = nil }
        } else if trimmed.hasPrefix("~~~") || trimmed.hasPrefix("\u{60}\u{60}\u{60}") {
            fence = String(trimmed.prefix(3))
        } else {
            let depth = trimmed.prefix(while: { $0 == "#" }).count
            if (1...6).contains(depth), trimmed.dropFirst(depth).first?.isWhitespace == true {
                emit()
                headings.removeAll { $0.0 >= depth }
                headings.append((depth, trimmed.dropFirst(depth).trimmingCharacters(in: .whitespaces)))
                start = index + 1
                continue
            }
        }
        body.append(line)
    }
    emit()
    if passages.isEmpty, let heading = headings.last?.1, !heading.isEmpty {
        passages.append(Passage(text: heading, location: "Line \(start)"))
    }
    return passages
}

enum NotesBridge {
    struct Row: Sendable {
        let id: String
        let title: String
        let text: String
        let date: Date?
    }

    struct Batch: Sendable {
        let rows: [Row]
        let skipped: Int
    }

    // Inputs are Apple event descriptors. No folder or note value becomes executable code.
    // The picker reads names and IDs only. A scan addresses the selected folder by ID
    // and rechecks each note's container in case a folder includes nested results.
    static let script = """
    on fetch(wanted, noteID)
        tell application "/System/Applications/Notes.app"
            if wanted is "" then
                set choices to {}
                repeat with f in every folder
                    if shared of f is false then
                        set labelText to name of f
                        set p to container of f
                        repeat while class of p is folder
                            set labelText to (name of p) & " / " & labelText
                            set p to container of p
                        end repeat
                        set end of choices to {id of f, (name of p) & " / " & labelText}
                    end if
                end repeat
                return choices
            end if
            set f to folder id wanted
            if shared of f is not false or id of f is not wanted then error number -128
            if noteID is "" then return id of every note of f
            set n to note id noteID of f
            if password protected of n is false and shared of n is false and (id of container of n) is wanted then
                if (count of attachments of n) is 0 then
                    return {id of n, name of n, plaintext of n, modification date of n}
                end if
            end if
            return {}
        end tell
    end fetch
    """

    @MainActor private static let bridge = NSAppleScript(source: script)

    @MainActor private static func call(_ folder: String, note: String = "") throws -> NSAppleEventDescriptor {
        guard let script = bridge else { throw ImportFailure.unavailable }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite),
            eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "fetch"), forKeyword: AEKeyword(keyASSubroutineName))
        let args = NSAppleEventDescriptor.list()
        args.insert(NSAppleEventDescriptor(string: folder), at: 1)
        args.insert(NSAppleEventDescriptor(string: note), at: 2)
        event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        let response = script.executeAppleEvent(event, error: &error)
        guard error == nil, response.descriptorType == typeAEList else { throw ImportFailure.unavailable }
        return response
    }

    @MainActor static func folders() throws -> [String: String] {
        let result = try call("")
        var choices: [String: String] = [:]
        for index in 0..<result.numberOfItems {
            guard let row = result.atIndex(index + 1), let id = row.atIndex(1)?.stringValue,
                  let name = row.atIndex(2)?.stringValue, !id.isEmpty, !Privacy.excluded(name)
            else { continue }
            choices[id] = Privacy.redact(name)
        }
        return choices
    }

    @MainActor static func read(_ folder: String) async throws -> Batch {
        guard !folder.isEmpty, try folders()[folder] != nil else { throw ImportFailure.unavailable }
        try Task.checkCancellation()
        let result = try call(folder)
        var rows: [Row] = []
        for index in 0..<result.numberOfItems {
            await Task.yield()
            try Task.checkCancellation()
            guard let id = result.atIndex(index + 1)?.stringValue, !id.isEmpty else { throw ImportFailure.unavailable }
            let row = try call(folder, note: id)
            if row.numberOfItems == 0 { continue }
            guard row.atIndex(1)?.stringValue == id,
                  let name = row.atIndex(2)?.stringValue, let text = row.atIndex(3)?.stringValue else {
                throw ImportFailure.unavailable
            }
            rows.append(Row(id: id, title: name, text: text, date: row.atIndex(4)?.dateValue))
        }
        return Batch(rows: rows, skipped: result.numberOfItems - rows.count)
    }

    static func parse(_ batch: Batch) throws -> Scan {
        var documents: [Document] = []
        for row in batch.rows {
            try Task.checkCancellation()
            guard !Privacy.excluded(row.text), !Privacy.hasMachineFrame(row.text),
                  let doc = importedDocument(key: "appleNotes:" + row.id, title: row.title, date: row.date,
                                             passages: noteSections(row.text)) else { continue }
            documents.append(doc)
        }
        let skipped = batch.skipped + batch.rows.count - documents.count
        return Scan(documents: documents, skipped: skipped, gaps: skipped > 0
            ? ["Skipped locked, shared, attachment-bearing, empty or excluded notes."] : [])
    }
}
