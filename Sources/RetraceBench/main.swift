import Foundation
import RetraceCore

// This tool deliberately accepts no paths, user queries or references to the app's index.
private struct Report {
    var successes = Set<String>()
    var sources = Set<SourceKind>()
    var crossSource = 0
    var gaps = 0
    var rankingErrors = 0
    var contextErrors = 0
    var durations: [Double] = []
    var passed: Bool {
        successes.count >= 8 && crossSource >= 2 && sources == Set(SourceKind.allCases)
    }

    mutating func assess(_ topic: Topic, _ result: SearchResult, milliseconds: Double) {
        durations.append(milliseconds)
        var passedTopic = true
        var findings: [String] = []
        for item in topic.expected {
            let label = "\(item.source.label)/\(item.id)"
            guard let original = Demo.documents[item.source]?.first(where: { $0.id == item.id }),
                  original.passages.indices.contains(item.passage) else {
                gaps += 1
                passedTopic = false
                findings.append("\(label) missing fixture")
                continue
            }
            guard let (rank, hit) = result.hits.prefix(5).enumerated().first(where: {
                $0.element.source == item.source && $0.element.document.id == item.id
            }) else {
                rankingErrors += 1
                passedTopic = false
                findings.append("\(label) outside top five")
                continue
            }
            guard hit.matches.first == item.passage,
                  hit.document.passages.indices.contains(item.passage),
                  hit.document.passages[item.passage] == original.passages[item.passage] else {
                contextErrors += 1
                passedTopic = false
                findings.append("#\(rank + 1) \(label) wrong passage")
                continue
            }
            sources.insert(item.source)
            findings.append("#\(rank + 1) \(label) \(original.passages[item.passage].location)")
        }
        if passedTopic {
            successes.insert(topic.query)
            if topic.spansChatAndNote { crossSource += 1 }
        }
        let status = passedTopic ? "hit " : "miss"
        print("  \(status)  \(topic.query)  \(ms(milliseconds))  \(findings.joined(separator: ", "))")
    }

    func summarize() {
        let sorted = durations.sorted()
        print("  \(successes.count)/\(Topic.pilot.count) topics, \(crossSource) chat + note, \(sources.count)/4 synthetic sources")
        print("  Expected passages missed by cause — fixture gaps \(gaps), ranking \(rankingErrors), context \(contextErrors)")
        if let worst = sorted.last {
            let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            print("  Median \(ms(median)), slowest \(ms(worst))")
        }
    }
}

private func ms(_ value: Double) -> String {
    String(format: "%.2f ms", value)
}

private func measure<T>(_ body: () throws -> T) rethrows -> (T, Double) {
    let start = DispatchTime.now()
    let result = try body()
    return (result, Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
}

private func compare(_ index: SearchIndex, mode: SearchMode) throws -> Report? {
    print("\n\(mode.rawValue.capitalized)")
    var report = Report()
    for topic in Topic.pilot {
        let (result, elapsed) = try measure { try index.search(topic.query, mode: mode) }
        guard mode == .keyword || !result.keywordsOnly else {
            print("  Keywords only. Cannot score this method.")
            return nil
        }
        report.assess(topic, result, milliseconds: elapsed)
    }
    report.summarize()
    return report
}

private func run() throws {
    let fm = FileManager.default
    // Foundation can shorten /private/var to the /var symlink. SQLCipher
    // opens with SQLITE_OPEN_NOFOLLOW, so keep the canonical POSIX path.
    guard let path = realpath(fm.temporaryDirectory.path, nil) else { throw IndexFailure.locked }
    defer { free(path) }
    let directory = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: directory) }
    let url = directory.appendingPathComponent("fixture.sqlite")
    let key = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
    let model = LocalModel()
    let index = try SearchIndex(url: url, key: key, model: model)
    let (_, elapsed) = try measure { try index.loadDemo() }
    let bytes = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        .map { try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }.reduce(0, +)
    print("Retrace • invented examples only. Real source access remains unverified.")
    print("Model \(model?.version ?? "unavailable")")
    print("Indexed \(Demo.documents.values.flatMap { $0 }.count) documents in \(ms(elapsed)), \(bytes) bytes on disk.")
    let keyword = try compare(index, mode: .keyword)
    let semantic = try compare(index, mode: .semantic)
    let hybrid = try compare(index, mode: .hybrid)
    guard let keyword, semantic != nil, let hybrid else {
        print("\nInsufficient evidence for hybrid. Keep keyword search available.")
        return
    }
    let recovered = Topic.pilot.filter {
        $0.kind == .paraphrase && !keyword.successes.contains($0.query) && hybrid.successes.contains($0.query)
    }
    let preserved = Topic.pilot.filter { $0.kind == .identifier }.allSatisfy {
        !keyword.successes.contains($0.query) || hybrid.successes.contains($0.query)
    }
    let useful = !recovered.isEmpty && preserved && hybrid.successes.count >= keyword.successes.count
    let unrelated = try index.search("tectonic plates", mode: .hybrid).hits.isEmpty
    print("\nRecovered paraphrases \(recovered.count), successful identifiers preserved \(preserved), unrelated query rejected \(unrelated).")
    print(hybrid.passed && useful && unrelated
        ? "Synthetic gates passed. Retain hybrid provisionally pending the owner trial."
        : "Review misses, access and cost before expanding the trial.")
}

do {
    try run()
} catch {
    print("The synthetic benchmark could not run. Check the SQLCipher installation and temporary directory.")
    exit(EXIT_FAILURE)
}
