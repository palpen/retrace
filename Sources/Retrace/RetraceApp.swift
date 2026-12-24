import SwiftUI
import RetraceCore

@main
struct RetraceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Workspace()

    var body: some Scene {
        Window("Retrace", id: "search") {
            MainView(store: store)
                .frame(minWidth: 990, minHeight: 625)
                .tint(Palette.iris)
                .onAppear { store.open(demo: true) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1150, height: 738)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .textEditing) {
                Button("Find in Library") { store.focusRequest += 1 }.keyboardShortcut("f")
                Button("Manage Sources…") { store.showSources = true }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(store.demo || store.loading)
                Button("Refresh Sources") { store.refreshAll() }
                    .keyboardShortcut("r")
                    .disabled(store.demo || store.busy || store.scopes.isEmpty)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { false }
    func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool { false }
    func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool { false }
}

@MainActor
final class Workspace: ObservableObject {
    @Published var query = "" { didSet { search() } }
    @Published var filter: SourceKind? { didSet { search() } }
    @Published var mode: SearchMode = .hybrid { didSet { search() } }
    @Published var hits: [SearchHit] = []
    @Published var selected: String?
    @Published var scopes: [Scope] = []
    @Published var demo = true
    @Published var loading = false
    @Published var searching = false
    @Published var keywordsOnly = false
    @Published var rebuilding = false
    @Published var busy = false
    @Published var refreshingID: String?
    @Published var showSources = false
    @Published var error: String?
    @Published var focusRequest = 0
    @Published var latency: Double?
    @Published var lastIndexTime: Double?
    @Published var size: Int?
    private var library: Library?
    private var queryTask: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var rebuild: Task<Void, Never>?
    private var generation = 0
    private var searchID = 0
    private var attempted = false

    var current: SearchHit? { hits.first { $0.id == selected } }
    var gaps: [Scope] { scopes.filter { $0.stale || !$0.gaps.isEmpty } }
    var missing: [SourceKind] {
        SourceKind.allCases.filter { kind in
            !scopes.contains { $0.grant.source == kind && !$0.stale && $0.count > 0 }
        }
    }
    var connected: Bool { library != nil }

    func open(demo: Bool, manage: Bool = false) {
        if attempted && self.demo == demo && connected { return }
        attempted = true
        resetTasks()
        loading = true
        self.demo = demo
        library = nil
        scopes = []
        query = demo ? "retry window" : ""
        filter = nil
        mode = .hybrid
        error = nil
        keywordsOnly = false
        size = nil
        lastIndexTime = nil
        let token = generation
        work = Task {
            do {
                let library = try await Library.open(demo: demo)
                guard token == generation else { return }
                self.library = library
                try await update(library)
                guard token == generation else { return }
                loading = false
                showSources = manage || (!demo && scopes.isEmpty)
                search()
                if keywordsOnly && !demo {
                    rebuilding = true
                    rebuild = Task {
                        defer { if token == generation { rebuilding = false } }
                        do {
                            try await library.rebuild()
                            try Task.checkCancellation()
                            try await update(library)
                            if token == generation { search() }
                        } catch { /* The keyword index is still usable. */ }
                    }
                }
            } catch {
                guard token == generation else { return }
                loading = false
                self.library = nil
                self.error = "Couldn’t open the encrypted library. Check Keychain access and available storage, then try again."
            }
        }
    }

    private func update(_ source: Library) async throws {
        let state = try await source.status()
        guard source === library, !Task.isCancelled else { return }
        scopes = state.scopes
        keywordsOnly = state.keywordsOnly
        size = state.bytes
    }

    func search(immediate: Bool = false) {
        clearResults()
        guard !busy, !loading, let library, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let id = searchID
        let sources = filter.map { Set([$0]) } ?? Set(SourceKind.allCases)
        searching = true
        queryTask = Task {
            defer { if id == searchID { searching = false } }
            do {
                if !immediate { try await Task.sleep(for: .milliseconds(220)) }
                let start = Date()
                let result = try await library.search(query, sources: sources, mode: mode)
                try Task.checkCancellation()
                try await update(library)
                guard id == searchID else { return }
                latency = -start.timeIntervalSinceNow * 1000
                hits = result.hits
                keywordsOnly = result.keywordsOnly
                selected = hits.first?.id
            } catch {
                if id == searchID && !Task.isCancelled { self.error = "Unable to search. Check source access and refresh." }
            }
        }
    }

    func example(_ text: String) {
        filter = nil
        mode = .hybrid
        query = text
    }

    private func clearResults() {
        queryTask?.cancel()
        searchID += 1
        searching = false
        hits = []
        selected = nil
        latency = nil
    }

    private func resetTasks() {
        generation += 1
        clearResults()
        work?.cancel()
        rebuild?.cancel()
        rebuilding = false
        busy = false
        refreshingID = nil
    }

    func refreshAll() { importScopes(scopes.map(\.id)) }

    func importScopes(_ ids: [String], adding: Grant? = nil, label: String = "") {
        guard !demo, let library, !busy else { return }
        resetTasks()
        error = nil
        busy = true
        let token = generation
        work = Task {
            let start = Date()
            do {
                if let adding {
                    try await library.register(adding, label: label)
                    try await update(library)
                }
                for id in ids {
                    try Task.checkCancellation()
                    refreshingID = id
                    do {
                        try await library.refresh(id)
                    } catch IndexFailure.policy {
                        self.error = "Import stopped by a privacy check. Remove this source and review its contents before retrying."
                        break
                    } catch {
                        try Task.checkCancellation()
                        self.error = "Refresh failed. Affected results are hidden. Check the selected location or use a reviewed snapshot."
                    }
                    try await update(library)
                }
            } catch {
                guard token == generation else { return }
                self.error = "Couldn’t add this scope. Check for an existing selection or an excluded location."
            }
            try? await update(library)
            guard token == generation else { return }
            lastIndexTime = -start.timeIntervalSinceNow
            refreshingID = nil
            busy = false
            search()
        }
    }

    func revoke(_ id: String) {
        guard !demo, let library else { return }
        resetTasks()
        scopes.removeAll { $0.id == id }
        busy = true
        error = nil
        let token = generation
        work = Task {
            do {
                try await library.revoke(id)
                try await update(library)
                guard token == generation else { return }
                busy = false
                search()
            } catch {
                guard token == generation else { return }
                self.library = nil
                scopes = []
                busy = false
                showSources = false
                self.error = "Removal could not be confirmed. Library locked. Check disk access and retry removal before searching."
            }
        }
    }
}

// Select the property wrapper explicitly. The standalone macOS 27 SDK also
// exports a State macro whose plug-in ships only in full Xcode.
typealias ViewState<Value> = SwiftUI.State<Value>
