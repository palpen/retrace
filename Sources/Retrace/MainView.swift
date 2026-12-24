import SwiftUI
import RetraceCore

enum Palette {
    static let iris = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.67, green: 0.62, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.33, green: 0.25, blue: 0.76, alpha: 1)
    })
    static let paper = Color(nsColor: .textBackgroundColor)
    static let side = Color(nsColor: .windowBackgroundColor)
}

extension SourceKind {
    var symbol: String {
        switch self {
        case .codex: "terminal"
        case .claude: "sun.max.fill"
        case .appleNotes: "note.text"
        case .obsidian: "diamond.fill"
        }
    }

    var color: Color {
        switch self {
        case .codex: Color(red: 0.12, green: 0.48, blue: 0.56)
        case .claude: Color(red: 0.82, green: 0.36, blue: 0.19)
        case .obsidian: Color(red: 0.48, green: 0.32, blue: 0.83)
        case .appleNotes: Color(red: 0.84, green: 0.58, blue: 0.06)
        }
    }

    var isChat: Bool { self == .codex || self == .claude }
}

struct Glyph: View {
    let kind: SourceKind
    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(kind.color)
            .frame(width: 23, height: 23)
            .background(kind.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
    }
}

struct Caption: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(value.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.1)
            .foregroundStyle(.secondary)
    }
}

struct MainView: View {
    @ObservedObject var store: Workspace
    @FocusState private var editing: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(store: store).frame(width: 210)
            Divider()
            VStack(spacing: 0) {
                searchBar
                Divider()
                if let error = store.error {
                    message(error, symbol: "exclamationmark.triangle", action: store.connected ? "Dismiss" : "Retry") {
                        if store.connected { store.error = nil } else { store.open(demo: store.demo) }
                    }
                }
                if !store.demo && store.connected && !store.loading && (!store.gaps.isEmpty || !store.missing.isEmpty) {
                    let absent = store.missing.map(\.label).joined(separator: ", ")
                    message(absent.isEmpty ? "Some items were skipped or access is unverified." : "Unavailable · " + absent,
                            symbol: "exclamationmark.circle", action: "Review sources") { store.showSources = true }
                }
                if store.loading || store.busy {
                    VStack(spacing: 15) {
                        ProgressView().controlSize(.small)
                        Text(store.loading ? "Opening library…" : "Updating local index…").foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.hits.isEmpty {
                    EmptyViewContent(store: store)
                } else {
                    HStack(spacing: 0) {
                        ResultsView(store: store).frame(minWidth: 300, idealWidth: 370, maxWidth: 398)
                        Divider()
                        if let hit = store.current {
                            Reader(hit: hit, query: store.query,
                                   scope: store.scopes.first(where: { $0.id == hit.scopeID }))
                                .id(hit.id)
                        } else { Color.clear }
                    }
                }
            }
            .background(Palette.paper)
        }
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $store.showSources) { SourcesView(store: store) }
        .onChange(of: store.focusRequest) { editing = true }
        .onChange(of: phase) { _, state in
            if state == .active && !store.demo { store.search(immediate: true) }
        }
    }

    private func message(_ text: String, symbol: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.orange)
                Text(text).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(action, action: perform).buttonStyle(.link)
            }.padding(.horizontal, 24).padding(.vertical, 10)
            Divider()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(.secondary)
            TextField("Search chats and notes", text: $store.query)
                .font(.system(size: 19)).textFieldStyle(.plain)
                .focused($editing)
                .disableAutocorrection(true)
                .onSubmit { store.search(immediate: true) }
                .accessibilityLabel("Search chats and notes")
            if store.searching {
                ProgressView().controlSize(.small)
            } else if !store.query.isEmpty {
                Button { store.query = ""; editing = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary).font(.system(size: 17))
                }.buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
            } else {
                Text("⌘ F").font(.callout).foregroundStyle(.secondary)
            }
            Divider().frame(height: 24).padding(.horizontal, 6)
            Menu {
                ForEach(SearchMode.allCases, id: \.self) { mode in
                    Button { store.mode = mode } label: {
                        if mode == store.mode { Label(mode.rawValue.capitalized, systemImage: "checkmark") }
                        else { Text(mode.rawValue.capitalized) }
                    }
                }
            } label: {
                Label(store.keywordsOnly ? "Keywords only" : store.mode.rawValue.capitalized,
                      systemImage: store.keywordsOnly || store.mode == .keyword ? "textformat.abc" : "slider.horizontal.3")
                    .fontWeight(.medium)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(store.keywordsOnly)
            .help("Compare hybrid, keyword and semantic search")
        }
        .padding(.horizontal, 26).frame(height: 80)
        .background(Palette.paper)
    }
}

private struct Sidebar: View {
    @ObservedObject var store: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                Text("Retrace").font(.system(size: 22, weight: .bold, design: .rounded))
            }.padding(.leading, 4).padding(.top, 48).padding(.bottom, 20)
            Picker("Library", selection: Binding(get: { store.demo }, set: { store.open(demo: $0) })) {
                Text("Sample").tag(true)
                Text("My library").tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).disabled(store.busy || store.loading)
            .padding(.horizontal, 4)
            Caption("Sources").padding(.leading, 10).padding(.top, 34).padding(.bottom, 10)
            sourceRow(nil)
            ForEach(SourceKind.allCases, id: \.self) { kind in sourceRow(kind) }
            if store.demo {
                Caption("Try a search").padding(.leading, 10).padding(.top, 32).padding(.bottom, 7)
                ForEach(["retry window", "inexpensive lodging", "“release checklist”", "BUILD_7421"], id: \.self) { text in
                    Button { store.example(text) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.left").font(.caption)
                            Text(text).font(.callout).lineLimit(1)
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 10)
            if store.demo {
                Label("Invented examples", systemImage: "tray.full").font(.callout)
                    .foregroundStyle(.secondary).padding(.horizontal, 9).padding(.bottom, 14)
            } else {
                Button { store.showSources = true } label: {
                    Label("Manage sources", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(9)
                }
                .disabled(!store.connected || store.loading).buttonStyle(.plain)
            }
            Divider()
            Label("On this Mac", systemImage: "lock.fill").font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 20)
        }
        .padding(.horizontal, 13)
        .background(Palette.side)
    }

    private func sourceRow(_ kind: SourceKind?) -> some View {
        let active = store.filter == kind
        let scopes = store.scopes.filter { kind == nil || $0.grant.source == kind }
        let count = scopes.filter { !$0.stale }.reduce(0) { $0 + $1.count }
        return Button { store.filter = kind } label: {
            HStack(spacing: 9) {
                if let kind {
                    Glyph(kind: kind)
                } else {
                    Image(systemName: "square.grid.2x2.fill").frame(width: 23).foregroundStyle(Palette.iris)
                }
                Text(kind?.label ?? "All sources").fontWeight(active ? .semibold : .regular)
                Spacer(minLength: 0)
                if kind != nil && scopes.contains(where: \.stale) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).help("Stale · refresh required")
                } else {
                    Text(count > 0 || store.demo ? String(count) : "–")
                        .monospacedDigit().foregroundStyle(.secondary).font(.callout)
                }
            }
            .padding(.horizontal, 10).frame(height: 39)
            .background(active ? Palette.iris.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .padding(.vertical, 1)
    }
}

private struct EmptyViewContent: View {
    @ObservedObject var store: Workspace

    var body: some View {
        let setup = !store.demo && store.scopes.isEmpty
        let blank = store.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(spacing: 14) {
            if !store.searching && store.connected {
                Image(systemName: setup ? "folder.badge.plus" : "text.magnifyingglass")
                    .font(.system(size: 34, weight: .light)).foregroundStyle(Palette.iris)
                Text(setup ? "Choose your first source" : blank ? "What have you explored?" : "No matches")
                    .font(.title2.weight(.semibold))
                if setup {
                    Text("Review a folder or a local text export before indexing it.")
                    Button("Manage sources") { store.showSources = true }.buttonStyle(.borderedProminent)
                } else if blank {
                    Text("Search by topic, or put an exact phrase in quotes.")
                } else if store.filter != nil {
                    Button("Search all sources") { store.filter = nil }
                } else {
                    Text("Try fewer words or remove the quotation marks.")
                }
            }
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
