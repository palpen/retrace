import SwiftUI
import RetraceCore

// Construct AttributedString from plain text only. No Markdown, data detectors,
// link handling or source activation is involved in result display.
private func highlighted(_ value: String, query: String, excerpt: Bool = false) -> AttributedString {
    let words = query.split { $0.isWhitespace || "\"“”".contains($0) }.map(String.init)
    var text = value
    let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    if excerpt {
        let match = words.compactMap { value.range(of: $0, options: options)?.lowerBound }.min() ?? value.startIndex
        let start = value.index(match, offsetBy: -44, limitedBy: value.startIndex) ?? value.startIndex
        text = (start == value.startIndex ? "" : "…") + value[start...].prefix(195)
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    var result = AttributedString(text)
    for word in Set(words) {
        var start = text.startIndex
        while start < text.endIndex, let range = text.range(of: word, options: options, range: start..<text.endIndex) {
            if let a = AttributedString.Index(range.lowerBound, within: result),
               let b = AttributedString.Index(range.upperBound, within: result) {
                result[a..<b].backgroundColor = Color.yellow.opacity(0.34)
            }
            guard range.upperBound > start else { break }
            start = range.upperBound
        }
    }
    return result
}

private struct Origin: View {
    let hit: SearchHit

    var body: some View {
        HStack(spacing: 7) {
            Glyph(kind: hit.source)
            Text(hit.source.label).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Spacer()
            if let date = hit.document.date {
                Text(date, format: .dateTime.month(.abbreviated).day().year())
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ResultsView: View {
    @ObservedObject var store: Workspace

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Caption(store.hits.count == 5 ? "Top 5 results" : "\(store.hits.count) result" + (store.hits.count == 1 ? "" : "s"))
                Spacer()
                if let ms = store.latency {
                    Text(String(format: "%.1f ms", ms)).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                }
            }.padding(.horizontal, 23).frame(height: 53)
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(store.hits) { hit in
                        result(hit)
                    }
                }.padding(.horizontal, 11).padding(.bottom)
            }
        }
        .background(Palette.side.opacity(0.35))
    }

    private func result(_ hit: SearchHit) -> some View {
        let active = store.selected == hit.id
        let passage = hit.document.passages[hit.matches[0]]
        let source = store.scopes.first { $0.id == hit.scopeID }
        return Button { store.selected = hit.id } label: {
            VStack(alignment: .leading, spacing: 9) {
                Origin(hit: hit)
                Text(verbatim: hit.document.title)
                    .font(.system(size: 16, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(highlighted(passage.text, query: store.query, excerpt: true))
                    .font(.system(size: 13)).lineSpacing(3).lineLimit(3)
                    .multilineTextAlignment(.leading).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    if hit.related {
                        Label("Related meaning", systemImage: "waveform.path")
                            .foregroundStyle(Palette.iris)
                    }
                    if source?.grant.access == .snapshot { Text("Snapshot") }
                    Text(verbatim: passage.speaker ?? passage.heading ?? passage.location).lineLimit(1)
                    Spacer(minLength: 2)
                    if hit.matches.count > 1 { Text("\(hit.matches.count) matches") }
                }.foregroundStyle(.secondary).font(.caption)
            }
            .padding(14)
            .background(active ? Palette.iris.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? Palette.iris.opacity(0.28) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct Reader: View {
    let hit: SearchHit
    let query: String
    let scope: Scope?
    @ViewState private var match = 0
    @ViewState private var radius = 2

    private var index: Int { hit.matches[match] }
    private var start: Int { max(0, index - radius) }
    private var end: Int { min(hit.document.passages.count - 1, index + radius) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Caption(hit.source.isChat ? "Conversation" : "Note")
                Spacer()
                Text("Match \(match + 1) of \(hit.matches.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                ControlGroup {
                    Button { match -= 1 } label: { Label("Previous match", systemImage: "chevron.up") }
                        .disabled(match == 0)
                    Button { match += 1 } label: { Label("Next match", systemImage: "chevron.down") }
                        .disabled(match + 1 >= hit.matches.count)
                }.labelsHidden().controlSize(.small).fixedSize()
            }.padding(.horizontal, 25).frame(height: 53)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        Divider()
                        if start > 0 {
                            Button("Show earlier context") { radius += 5 }.buttonStyle(.link)
                        }
                        ForEach(start...end, id: \.self) { offset in
                            section(hit.document.passages[offset], active: index == offset).id(offset)
                        }
                        if end + 1 < hit.document.passages.count {
                            Button("Show later context") { radius += 5 }.buttonStyle(.link)
                        }
                    }.padding(.horizontal, 25).padding(.vertical, 13)
                }
                .onChange(of: index, initial: true) { _, value in
                    if value > 0 || match > 0 { scroll.scrollTo(value, anchor: .center) }
                    else { scroll.scrollTo("top", anchor: .top) }
                }
            }
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "lock")
                Text("Read only")
                Spacer()
                Text(verbatim: hit.document.passages[index].location)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 25).frame(height: 45)
        }
        .frame(minWidth: 355, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Origin(hit: hit)
            Text(verbatim: hit.document.title).font(.system(size: 25, weight: .semibold, design: .serif))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let scope, scope.grant.access == .snapshot, let date = scope.lastSuccess {
                Text("Snapshot imported \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.id("top")
    }

    private func section(_ passage: Passage, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: passage.speaker ?? passage.heading ?? passage.location)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? Palette.iris : Color.secondary)
                Spacer()
                if active && hit.relatedMatches.contains(index) {
                    Label("Related meaning", systemImage: "waveform.path")
                        .foregroundStyle(Palette.iris).font(.caption)
                }
            }
            Text(highlighted(passage.text, query: query))
                .font(.system(size: 15)).lineSpacing(5).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15).padding(.vertical, 14)
        .background(active ? Palette.iris.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(alignment: .leading) {
            if active { Capsule().fill(Palette.iris).frame(width: 3).padding(.vertical, 8) }
        }
    }
}
