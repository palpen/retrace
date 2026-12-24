import SwiftUI
import UniformTypeIdentifiers
import RetraceCore

struct SourcesView: View {
    @ObservedObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @ViewState private var adding: SourceKind?
    @ViewState private var removal: Scope?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Sources").font(.title.bold())
                Spacer()
                Button("Refresh all") { store.refreshAll() }
                    .disabled(store.busy || store.scopes.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Only approved locations are indexed. Refresh manually after edits or deletions. Removing a selection erases its local index and leaves the original untouched.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = store.error { Text(error).foregroundStyle(.orange) }
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(SourceKind.allCases, id: \.self) { source in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Glyph(kind: source)
                                Text(source.label).font(.headline)
                                Spacer()
                                Button("Add…") { adding = source }.disabled(store.busy)
                                    .accessibilityLabel("Add \(source.label)")
                            }
                            let scopes = store.scopes.filter { $0.grant.source == source }
                            if scopes.isEmpty { Text("Not connected").foregroundStyle(.secondary).font(.callout) }
                            ForEach(scopes) { scope in
                                Divider()
                                scopeRow(scope)
                            }
                        }
                        .padding(15).background(Palette.paper, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            HStack {
                Label(store.rebuilding ? "Rebuilding vectors" : store.keywordsOnly ? "Keywords only" : "Local embeddings",
                      systemImage: "lock")
                Spacer()
                if let seconds = store.lastIndexTime { Text(String(format: "Last run %.2f s", seconds)) }
                if let size = store.size { Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
            }.font(.callout).foregroundStyle(.secondary)
        }
        .padding(24).frame(width: 630, height: 570)
        .sheet(isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } })) {
            if let source = adding { ApprovalView(store: store, source: source) }
        }
        .confirmationDialog("Remove this selection and its local text and vectors?",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                            titleVisibility: .visible, presenting: removal) { scope in
            Button("Remove from Retrace", role: .destructive) { store.revoke(scope.id) }
            Button("Cancel", role: .cancel) {}
        } message: { scope in Text(verbatim: scope.label) }
    }

    private func scopeRow(_ scope: Scope) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: scope.label).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                if store.refreshingID == scope.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button(scope.grant.access == .snapshot ? "Reimport" : "Refresh") { store.importScopes([scope.id]) }
                        .disabled(store.busy)
                }
                Button("Remove", role: .destructive) { removal = scope }
                    .disabled(store.busy && store.refreshingID == nil)
            }
            HStack(spacing: 6) {
                if scope.stale { Text("Stale · hidden").foregroundStyle(.orange) }
                if let date = scope.lastSuccess {
                    Text(scope.grant.access == .snapshot ? "Snapshot" : "Last refresh")
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                } else { Text("No successful import") }
                Text("· \(scope.count) indexed · \(scope.skipped) skipped")
            }.foregroundStyle(.secondary)
            if !scope.grant.exclusions.isEmpty {
                Text("Excluded · " + scope.grant.exclusions.joined(separator: ", ")).foregroundStyle(.secondary)
            }
            if !scope.gaps.isEmpty {
                Text(scope.gaps.joined(separator: " ")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.callout)
    }
}

private struct ApprovalView: View {
    @ObservedObject var store: Workspace
    let source: SourceKind
    @ViewState private var access = Access.live
    @ViewState private var location = ""
    @ViewState private var label = ""
    @ViewState private var exclusions = ""
    @ViewState private var folder = false
    @ViewState private var notes = [String: String]()
    @ViewState private var warning: String?
    @ViewState private var loading = false
    @Environment(\.dismiss) private var dismiss

    private var directNotes: Bool { source == .appleNotes && access == .live }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Glyph(kind: source); Text("Add \(source.label)").font(.title2.bold()) }
            Picker("Access", selection: $access) {
                Text("Direct").tag(Access.live)
                Text("Snapshot").tag(Access.snapshot)
            }
            .labelsHidden().pickerStyle(.segmented)
            .onChange(of: access) {
                location = ""; label = ""; exclusions = ""; warning = nil; folder = false
            }
            Text(instructions).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            if directNotes {
                if notes.isEmpty {
                    Button(loading ? "Checking access…" : "List Notes folders…", action: listNotes).disabled(loading)
                } else {
                    Picker("Folder", selection: $location) {
                        Text("Choose a folder").tag("")
                        ForEach(notes.keys.sorted { notes[$0]! < notes[$1]! }, id: \.self) { id in
                            Text(verbatim: notes[id]!).tag(id)
                        }
                    }.onChange(of: location) { label = notes[location] ?? "" }
                }
            } else {
                HStack {
                    Button("Choose file or folder…", action: choose)
                    if folder { Text("Includes subfolders").foregroundStyle(.secondary) }
                }
                if !location.isEmpty { Text(verbatim: label).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if folder {
                    TextField("Exclude names or relative paths, separated by commas", text: $exclusions)
                        .textFieldStyle(.roundedBorder).disableAutocorrection(true)
                }
            }
            if let warning { Text(warning).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Divider()
            Label("Review this scope first. Recognized secrets are redacted, but detection is limited. Approve only material you want stored on this Mac.", systemImage: "lock.shield")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Approve and index", action: approve).buttonStyle(.borderedProminent)
                    .disabled(location.isEmpty || label.isEmpty || loading)
            }
        }.padding(24).frame(width: 510)
    }

    private var instructions: String {
        if access == .snapshot {
            let format = source.isChat ? "Start each turn with You: or Assistant:. Include visible turns only." : "Include visible note text only."
            return "Choose a reviewed local .txt or .md export, one item per file. \(format) Replace it and reimport, or remove it to reflect deletions."
        }
        if directNotes {
            return "Allow Notes access to list folder names. Only the selected folder is read, without subfolders. Shared, locked and attachment-bearing notes are skipped."
        }
        return source.isChat
            ? "Select local .jsonl history files or a session folder. Review desktop and CLI coverage separately. Only recognized visible turns are eligible."
            : "Select a Markdown file or a folder in your vault. Headings and note text are included. Hidden folders and embedded files are skipped."
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.resolvesAliases = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Review"
        let types = access == .snapshot ? ["txt", "md"] : source.isChat ? ["jsonl"] : ["md"]
        panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        warning = nil
        location = ""
        label = ""
        exclusions = ""
        guard !Privacy.excluded(url.path), Privacy.redact(url.path) == url.path else {
            warning = "This path contains an excluded name or a recognized secret."
            return
        }
        location = url.path
        label = url.path
        folder = url.hasDirectoryPath
    }

    private func listNotes() {
        loading = true
        Task {
            defer { loading = false }
            do { notes = try await Importer.noteFolders() } catch { notes = [:] }
            warning = notes.isEmpty ? "No eligible folders found. Check Automation access or use a reviewed snapshot." : nil
        }
    }

    private func approve() {
        let excluded = folder ? exclusions.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty } : []
        guard excluded.allSatisfy({ Privacy.redact($0) == $0 }) else {
            warning = "An exclusion appears to contain a secret."
            return
        }
        let grant = Grant(source: source, access: access, location: location, exclusions: excluded)
        store.importScopes([grant.id], adding: grant, label: label)
        dismiss()
    }
}
