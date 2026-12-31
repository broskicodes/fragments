import SwiftUI

struct WritingRoom: View {
    let desk: Desk
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage("appearance") private var appearance = ""
    @State private var hovering = false
    @State private var fullScreen = false

    private var palette: Palette {
        Palette(dark: appearance.isEmpty ? scheme == .dark : appearance == "dark")
    }

    private var barVisible: Bool {
        hovering || desk.showBar || desk.history
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                palette.paper.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 20) {
                    Text(desk.journal.current.created, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .opacity(barVisible ? 1 : 0)
                        .animation(fade, value: barVisible)
                        .accessibilityHidden(!barVisible)

                    ZStack(alignment: .topLeading) {
                        PlainEditor(journal: desk.journal, review: desk.review, palette: palette) {
                            hovering = false
                            desk.showBar = desk.journal.text.isEmpty
                            if !desk.journal.text.isEmpty { desk.timer.beginWriting() }
                        }
                        .modifier(ReviewOverlay(desk: desk, palette: palette))
                        if desk.journal.text.isEmpty {
                            Text("Start writing…")
                                .font(.system(size: 18))
                                .foregroundStyle(palette.hint)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(maxWidth: 650, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 42)
                .padding(.top, min(116, max(36, proxy.size.height * 0.112)))
                .padding(.bottom, 80)

                VStack(spacing: 0) {
                    Spacer()
                    if let error = desk.journal.error {
                        HStack {
                            Text(error).lineLimit(2).textSelection(.enabled)
                            Button("Retry") { desk.journal.refresh() }
                        }
                        .padding(10)
                        .background(palette.panel, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal)
                    }
                    controls(width: proxy.size.width)
                }

                if desk.history {
                    HStack(spacing: 0) {
                        Color.black.opacity(palette.dark ? 0.18 : 0.035)
                            .contentShape(Rectangle())
                            .onTapGesture { desk.toggleHistory() }
                        HistoryPanel(desk: desk, palette: palette)
                            .frame(width: min(355, proxy.size.width * 0.5))
                    }
                    .ignoresSafeArea()
                    .transition(.opacity)
                }
            }
        }
        .tint(palette.accent)
        .preferredColorScheme(appearance.isEmpty ? nil : (palette.dark ? .dark : .light))
        .animation(reducedMotion ? nil : .easeOut(duration: 0.16), value: desk.history)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            fullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            fullScreen = false
        }
        .task(id: desk.timer.deadline) {
            guard let deadline = desk.timer.deadline else { return }
            while deadline > .now {
                do { try await Task.sleep(for: .seconds(min(1, deadline.timeIntervalSinceNow))) }
                catch { return }
            }
            if !Task.isCancelled {
                desk.timer.finishIfDue(at: .now)
                if desk.timer.finished { desk.showBar = true }
            }
        }
        .onExitCommand {
            if desk.history { desk.toggleHistory() }
            else if desk.review.active { desk.review.stop(); desk.focus() }
            else if fullScreen { desk.fullScreen() }
        }
    }

    private var checkTitle: String {
        if !desk.review.active { return "Check" }
        if desk.review.checking { return "Checking…" }
        return desk.review.issues.isEmpty ? "No issues" : "Done"
    }

    private var fade: Animation? {
        reducedMotion ? nil : .easeInOut(duration: barVisible ? 0.15 : 0.55)
    }

    private func controls(width: CGFloat) -> some View {
        HStack(spacing: 2) {
            let count = desk.journal.count
            Text(count == 1 ? "1 word" : "\(count.formatted()) words")
                .monospacedDigit()
            Spacer(minLength: 8)
            TimerControl(desk: desk, palette: palette)
            Text("·")
            Button("New entry", action: desk.newEntry)
                .help("New entry (⌘N)")
            Text("·")
            Button("History", action: desk.toggleHistory)
                .help("History (⇧⌘H)")
            Text("·")
            Button(checkTitle, action: desk.check)
                .buttonStyle(QuietButton(palette: palette, highlighted: desk.review.active))
                .disabled(desk.journal.text.isEmpty && !desk.review.active)
                .opacity(desk.journal.text.isEmpty && !desk.review.active ? 0.58 : 1)
                .accessibilityLabel(desk.review.active ? "End review" : "Check spelling and grammar")
                .help(desk.review.active ? "End review (Esc)" : "Check spelling and grammar (⇧⌘;)")
            Button {
                appearance = palette.dark ? "light" : "dark"
                desk.focus()
            } label: {
                Image(systemName: palette.dark ? "sun.max" : "moon")
            }
            .help(palette.dark ? "Light mode" : "Dark mode")
            .accessibilityLabel(palette.dark ? "Light mode" : "Dark mode")
            Button(action: desk.fullScreen) {
                Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" :
                        "arrow.up.left.and.arrow.down.right")
            }
            .accessibilityLabel(fullScreen ? "Exit full screen" : "Enter full screen")
            .help("Toggle full screen (⇧⌘Space)")
        }
        .font(.system(size: 13))
        .foregroundStyle(palette.muted)
        .lineLimit(1)
        .buttonStyle(QuietButton(palette: palette))
        .padding(.horizontal, width > 760 ? 26 : 14)
        .opacity(barVisible ? 1 : 0)
        .animation(fade, value: barVisible)
        .frame(height: 78)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active: hovering = true
            case .ended:
                hovering = false
                if !desk.journal.text.isEmpty { desk.showBar = false }
            }
        }
    }
}
