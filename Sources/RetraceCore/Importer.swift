import Foundation

enum ImportFailure: Error {
    case unavailable, changed, invalidFormat
}

public enum Importer {
    public static func scan(_ grant: Grant) async throws -> Scan {
        try Task.checkCancellation()
        guard !Privacy.excluded(grant.location) else { throw ImportFailure.unavailable }
        if grant.source == .appleNotes && grant.access == .live {
            guard grant.exclusions.isEmpty else { throw ImportFailure.unavailable }
            let rows = try await NotesBridge.read(grant.location)
            return try NotesBridge.parse(rows)
        }
        do {
            return try LocalScope(grant).scan()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Never propagate a Cocoa error carrying a path or transcript fragment.
            throw ImportFailure.unavailable
        }
    }

    public static func available(_ grant: Grant) async -> Bool {
        guard !Privacy.excluded(grant.location), !Task.isCancelled else { return false }
        if grant.source == .appleNotes && grant.access == .live {
            guard grant.exclusions.isEmpty else { return false }
            return (try? await noteFolders()[grant.location]) != nil
        }
        return (try? LocalScope(grant)) != nil
    }

    public static func noteFolders() async throws -> [String: String] {
        try Task.checkCancellation()
        return try await NotesBridge.folders()
    }
}

private struct LocalScope {
    let grant: Grant
    let root: URL
    let directory: Bool
    let exclusions: Set<String>
    let extensions: Set<String>
    static let maxBytes = 64 * 1024 * 1024

    init(_ grant: Grant) throws {
        guard grant.location.hasPrefix("/"), !grant.location.contains("\0"),
              !grant.location.split(separator: "/").contains("..")
        else { throw ImportFailure.unavailable }
        self.grant = grant
        root = URL(fileURLWithPath: grant.location)
        exclusions = Set(grant.exclusions.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "/"))).lowercased()
        })
        extensions = grant.access == .snapshot ? ["md", "txt"] : grant.source == .obsidian ? ["md"] : ["jsonl"]
        let attributes = try Self.metadata(root)
        directory = attributes.st_mode & S_IFMT == S_IFDIR
        var volume = statfs()
        guard statfs(root.path, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
              attributes.st_flags & UInt32(SF_DATALESS) == 0,
              access(root.path, directory ? R_OK | X_OK : R_OK) == 0,
              !exclusions.contains(root.lastPathComponent.lowercased()),
              directory || (attributes.st_mode & S_IFMT == S_IFREG && attributes.st_nlink == 1
                            && extensions.contains(root.pathExtension.lowercased()))
        else { throw ImportFailure.unavailable }
    }

    private static func metadata(_ url: URL) throws -> stat {
        var attributes = stat()
        guard fstatat(AT_FDCWD, url.path, &attributes, AT_SYMLINK_NOFOLLOW_ANY) == 0
        else { throw ImportFailure.unavailable }
        return attributes
    }

    func scan() throws -> Scan {
        let isChat = grant.source == .codex || grant.source == .claude
        var documents: [Document] = []
        var skipped = 0
        var chats = TranscriptCollection(source: grant.source)
        let volumeID = try Self.metadata(root).st_dev
        func visit(_ url: URL, relative: String) throws {
            try Task.checkCancellation()
            let name = url.lastPathComponent.lowercased()
            if Privacy.excluded(relative) || exclusions.contains(name) || exclusions.contains(relative.lowercased())
                || (relative != "" && (name.hasPrefix(".") || name == "subagents" && isChat)) {
                skipped += 1
                return
            }
            var leaf = stat()
            guard lstat(url.path, &leaf) == 0 else { throw ImportFailure.unavailable }
            if leaf.st_mode & S_IFMT == S_IFLNK || leaf.st_dev != volumeID || leaf.st_flags & UInt32(SF_DATALESS) != 0 {
                skipped += 1
                return
            }
            let attributes = try Self.metadata(url)
            if attributes.st_mode & S_IFMT == S_IFDIR {
                let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                for child in children.sorted(by: { $0.path < $1.path }) {
                    try visit(child, relative: relative.isEmpty ? child.lastPathComponent : relative + "/" + child.lastPathComponent)
                }
                return
            }
            guard attributes.st_mode & S_IFMT == S_IFREG, extensions.contains(url.pathExtension.lowercased()),
                  attributes.st_nlink == 1, attributes.st_size <= Self.maxBytes
            else { skipped += 1; return }
            let data = try Self.read(url, expected: attributes)
            guard let raw = String(data: data, encoding: .utf8), !raw.contains("\0") else {
                skipped += 1
                return
            }
            if isChat && grant.access == .live {
                try chats.append(raw)
                return
            }
            guard !Privacy.excluded(raw), !Privacy.hasMachineFrame(raw) else { skipped += 1; return }
            let title = url.deletingPathExtension().lastPathComponent
            let passages = isChat ? snapshotTurns(raw) : noteSections(raw)
            let date = grant.access == .snapshot ? nil : Date(timeIntervalSince1970: Double(attributes.st_mtimespec.tv_sec))
            if let document = importedDocument(key: grant.source.rawValue + ":" + url.path, title: title,
                                               date: date, passages: passages) {
                documents.append(document)
            } else { skipped += 1 }
        }
        try visit(root, relative: "")
        documents += try chats.documents()
        skipped += chats.skipped
        var gaps = skipped == 0 ? [] : ["Some items were excluded, empty or unsupported."]
        if grant.access == .live && isChat {
            gaps += chats.coverage
        }
        if documents.isEmpty { gaps.append("No eligible text found. Check the format and scope.") }
        return Scan(documents: documents, skipped: skipped, gaps: gaps)
    }

    // Refuse links anywhere in the path and files swapped or modified during a scan.
    private static func read(_ url: URL, expected: stat) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw ImportFailure.unavailable }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        func checkFile() throws {
            var current = stat()
            guard fstat(descriptor, &current) == 0, current.st_dev == expected.st_dev,
                  current.st_ino == expected.st_ino, current.st_nlink == 1, current.st_size == expected.st_size,
                  current.st_mtimespec.tv_sec == expected.st_mtimespec.tv_sec,
                  current.st_mtimespec.tv_nsec == expected.st_mtimespec.tv_nsec
            else { throw ImportFailure.changed }
        }
        try checkFile()
        var data = Data()
        while let chunk = try file.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            data.append(chunk)
            if data.count > expected.st_size { throw ImportFailure.changed }
        }
        try checkFile()
        guard data.count == expected.st_size else { throw ImportFailure.changed }
        return data
    }
}
