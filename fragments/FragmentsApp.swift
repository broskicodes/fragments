import SwiftUI

@main
struct FragmentsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("fragments", id: "writing") {
            WritingRoom(desk: delegate.desk)
                .frame(minWidth: 620, minHeight: 400)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1020, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Entry") { delegate.desk.newEntry() }
                    .keyboardShortcut("n")
                Button("History") { delegate.desk.toggleHistory() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Divider()
                Button("Show Entries in Finder") { delegate.desk.revealFiles() }
                Menu("iCloud Drive") {
                    let sync = delegate.desk.sync
                    if sync.enabled {
                        Text(sync.status)
                        Button("Sync Now") {
                            delegate.desk.journal.save()
                            sync.request()
                        }
                        Divider()
                        Button("Turn Off Sync on This Mac") { sync.setEnabled(false) }
                    } else {
                        Button("Enable Sync…") { delegate.desk.enableSync() }
                    }
                }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Entry") {
                    delegate.desk.journal.save()
                    delegate.desk.sync.request()
                }
                .keyboardShortcut("s")
            }
            CommandMenu("Writing") {
                Button(delegate.desk.review.active ? "End Review" : "Check Spelling and Grammar") { delegate.desk.check() }
                    .keyboardShortcut(";", modifiers: [.command, .shift])
                    .disabled(delegate.desk.journal.text.isEmpty && !delegate.desk.review.active)
                Divider()
                Button("Start or Pause Timer") { delegate.desk.timer.toggle() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Reset Timer") { delegate.desk.timer.reset(minutes: 15) }
                Divider()
                Button("Toggle Full Screen") { delegate.desk.fullScreen() }
                    .keyboardShortcut(.space, modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let desk = Desk()

    func applicationDidFinishLaunching(_ notification: Notification) { desk.sync.request() }

    func applicationDidBecomeActive(_ notification: Notification) { desk.sync.request() }

    func applicationWillResignActive(_ notification: Notification) {
        desk.journal.save()
        if desk.sync.needsFlush { desk.sync.request() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if desk.journal.save() {
            // A quick quit after typing gets one bounded opportunity to hand
            // the last save to Drive. The local file is already durable.
            guard desk.sync.needsFlush else { return .terminateNow }
            desk.sync.request()
            Task {
                for _ in 0..<20 where desk.sync.needsFlush {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        let alert = NSAlert()
        alert.messageText = "This entry hasn’t been saved."
        alert.informativeText = desk.journal.error ?? "Check your available disk space."
        alert.addButton(withTitle: "Keep Writing")
        alert.addButton(withTitle: "Quit Without Saving")
        if alert.runModal() == .alertSecondButtonReturn { return .terminateNow }
        return .terminateCancel
    }
}

@MainActor @Observable
final class Desk {
    let journal: Journal
    let review: Proofreading
    let sync: CloudSync
    var history = false
    var timer = WritingTimer()

    init() {
        let support = URL.applicationSupportDirectory
        #if DEBUG
        let folder = support.appending(path: "fragments-dev/Entries", directoryHint: .isDirectory)
        #else
        let folder = support.appending(path: "fragments/Entries", directoryHint: .isDirectory)
        #endif
        let journal = Journal(folder: folder)
        self.journal = journal
        review = Proofreading(journal: journal)
        sync = CloudSync(journal: journal)
        journal.onReload = { [weak review] in review?.stop() }
    }

    func enableSync() {
        let alert = NSAlert()
        alert.messageText = "Sync entries with iCloud Drive?"
        alert.informativeText = "Existing and future entries will be copied to the fragments folder in iCloud Drive. Enable sync on each Mac using the same Apple Account. Local copies stay on this Mac."
        alert.addButton(withTitle: "Enable Sync")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        sync.setEnabled(true)
    }

    func focus() {
        guard let editor = review.editor else { return }
        editor.window?.makeFirstResponder(editor)
    }

    func fullScreen() {
        review.editor?.window?.toggleFullScreen(nil)
    }

    func toggleHistory() {
        review.stop()
        if history {
            history = false
            focus()
        } else {
            journal.refresh()
            sync.request()
            history = true
        }
    }

    func newEntry() {
        guard journal.newEntry() else { return }
        resetWriting()
    }

    func open(_ entry: Entry) {
        if entry.id == journal.current.id {
            toggleHistory()
        } else if journal.open(entry) {
            resetWriting()
        }
    }

    private func resetWriting() {
        history = false
        review.stop()
        timer.reset()
        focus()
    }

    func check() {
        history = false
        focus()
        if review.active { review.stop() } else { review.start() }
    }

    func revealFiles() {
        NSWorkspace.shared.open(journal.folder)
    }
}
