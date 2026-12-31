import SwiftUI

struct HistoryPanel: View {
    let desk: Desk
    let palette: Palette
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var hovered: UUID?

    private var matches: [Entry] {
        guard !search.isEmpty else { return desk.journal.entries }
        return desk.journal.entries.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("History").font(.system(size: 17, weight: .medium))
                Spacer()
                Button(action: desk.revealFiles) { Image(systemName: "folder") }
                    .help("Show entries in Finder")
                    .accessibilityLabel("Show entries in Finder")
                Button(action: desk.toggleHistory) { Image(systemName: "xmark") }
                    .help("Close history (Esc)")
                    .accessibilityLabel("Close history")
            }
            .buttonStyle(QuietButton(palette: palette))
            .padding(.leading, 9)

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
                TextField("Search first lines", text: $search)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onSubmit { if let first = matches.first { desk.open(first) } }
            }
            .padding(10)
            .background(palette.paper, in: RoundedRectangle(cornerRadius: 8))

            if matches.isEmpty {
                Text(search.isEmpty ? "Your entries will appear here as you write." : "No matching entries")
                    .foregroundStyle(palette.muted)
                    .padding(10)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(matches) { entry in
                            row(entry)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 17)
        .padding(.top, 36)
        .padding(.bottom, 20)
        .foregroundStyle(Color(nsColor: palette.ink))
        .background(palette.panel)
        .overlay(alignment: .leading) { Rectangle().fill(palette.faint).frame(width: 1) }
        .task {
            await Task.yield()
            searching = true
        }
        .onExitCommand { desk.toggleHistory() }
    }

    private func row(_ entry: Entry) -> some View {
        let selected = entry.id == desk.journal.current.id
        return Button {
            desk.open(entry)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.created, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.muted)
                    if desk.journal.conflictIDs.contains(entry.id) {
                        Text("Conflict copy").font(.system(size: 11)).foregroundStyle(palette.accent)
                    }
                    if selected {
                        Circle().fill(palette.accent).frame(width: 5, height: 5)
                    }
                }
                Text(entry.preview)
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(selected ? palette.accent.opacity(0.1) :
                (hovered == entry.id ? palette.faint : .clear), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in hovered = over ? entry.id : nil }
        .help(Text("Last updated \(entry.modified, format: .dateTime.month(.abbreviated).day().year().hour().minute())"))
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([desk.journal.url(for: entry)])
            }
        }
    }
}
