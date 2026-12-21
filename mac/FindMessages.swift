import SwiftUI

struct SearchEntry: Identifiable, Sendable {
    let id: UInt64
    let author: String
    let login: String
    let body: String
    let received: Date

    static func matches(_ entries: [Self], query: String) async -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        var results = [Self]()
        for entry in entries {
            if Task.isCancelled { return [] }
            if entry.body.localizedCaseInsensitiveContains(term) ||
                entry.author.localizedCaseInsensitiveContains(term) ||
                entry.login.localizedCaseInsensitiveContains(term) {
                results.append(entry)
                if results.count == 100 { break }
            }
        }
        return results
    }
}

struct FindMessages: View {
    let tab: Controls
    @LocalState private var query = ""
    @LocalState private var results = [SearchEntry]()
    @LocalState private var selected = 0
    @LocalState private var revision = 0
    @LocalState private var searching = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private func choose(_ entry: SearchEntry) {
        dismiss()
        tab.transcript?.reveal(entry.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find in " + tab.title, text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { if results.indices.contains(selected) { choose(results[selected]) } }
                    .onKeyPress(.upArrow) { selected = max(0, selected - 1); return .handled }
                    .onKeyPress(.downArrow) { selected = max(0, min(results.count - 1, selected + 1)); return .handled }
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).background(HandCursor()).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close search")
            }.padding(14)
            Divider()
            if results.isEmpty {
                Text(query.isEmpty ? "Search recent messages and names in this chat." :
                        searching ? "Searching…" : "No matching messages.")
                    .foregroundStyle(.secondary).padding(16).frame(maxHeight:.infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                Button { choose(item) } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(item.author).fontWeight(.medium).lineLimit(1)
                                            Spacer()
                                            Text(item.received, style: .time).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                        }
                                        Text(item.body).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                                    }.padding(9).contentShape(Rectangle())
                                }.buttonStyle(.plain).background(HandCursor())
                                    .background(.primary.opacity(selected == index ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 8))
                                    .id(item.id)
                            }
                        }.padding(6)
                    }.onChange(of:selected) { _, i in
                        if results.indices.contains(i) { proxy.scrollTo(results[i].id) }
                    }
                }
            }
        }.frame(minWidth:280, idealWidth:420).frame(height:290)
        .onAppear { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: .historyPruned, object: tab.transcript)) { _ in
            results = []
            revision += 1
        }
        .onChange(of:query) { results = []; selected = 0; searching = true }
        .task(id: "\(revision):\(query)") {
            do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
            guard !Task.isCancelled, let transcript = tab.transcript else { return }
            let found = query.isEmpty ? [] : await SearchEntry.matches(transcript.searchSnapshot(), query: query)
            guard !Task.isCancelled else { return }
            selected = 0
            results = found
            searching = false
        }
    }
}

extension Notification.Name {
    static let historyPruned = Notification.Name("DonoWall.historyPruned")
}
