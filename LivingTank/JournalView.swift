import SwiftUI

/// Claude's journal for Aqua (`SIGNALS.md` on the `signals` branch), read in the app.
/// The newest copy comes from GitHub, so a new entry shows up without a new build.
/// The last copy read is kept for when the phone is offline.
enum Journal {
    static let url = URL(string: "https://raw.githubusercontent.com/taylorolsen-vogt/Aqua/signals/SIGNALS.md")!
    static let savedKey = "journal.lastText"

    enum Block: Equatable {
        case title(String)
        case heading(String)
        case item(String)
        case paragraph(String)
    }

    /// Splits the markdown into blocks. Lines wrapped inside a paragraph or list item are
    /// joined back into one, so the text flows to the phone's width.
    static func blocks(from text: String) -> [Block] {
        var blocks: [Block] = []
        var current: String?
        var currentIsItem = false

        func flush() {
            if let c = current, !c.isEmpty { blocks.append(currentIsItem ? .item(c) : .paragraph(c)) }
            current = nil
            currentIsItem = false
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("## ") {
                flush(); blocks.append(.heading(String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                flush(); blocks.append(.title(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") {
                flush(); current = String(line.dropFirst(2)); currentIsItem = true
            } else if let c = current {
                current = c + " " + line
            } else {
                current = line
            }
        }
        flush()
        return blocks
    }
}

struct JournalView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Journal.savedKey) private var saved = ""
    @State private var offline = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if saved.isEmpty {
                        Text(offline ? "Couldn't reach the journal. Try again when you're online." : "Loading…")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(Journal.blocks(from: saved).enumerated()), id: \.offset) { _, block in
                        view(for: block)
                    }
                    if offline && !saved.isEmpty {
                        Text("Offline: this is the last copy you read.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await load() }
            .navigationTitle("Journal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    @ViewBuilder private func view(for block: Journal.Block) -> some View {
        switch block {
        case .title(let s):
            Text(s).font(.title2.weight(.semibold))
        case .heading(let s):
            Text(s).font(.headline).padding(.top, 8)
        case .item(let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                Text(inline(s))
            }
        case .paragraph(let s):
            Text(inline(s))
        }
    }

    /// Bold, italics and code inside a line.
    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }

    private func load() async {
        var request = URLRequest(url: Journal.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let text = String(data: data, encoding: .utf8) else {
                offline = true; return
            }
            saved = text
            offline = false
        } catch {
            offline = true
        }
    }
}
