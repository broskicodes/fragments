import AppKit
import Testing

@Suite("Writing")
struct WritingTests {
    @Test func previewStopsAfterOneSentence() {
        let entry = Entry(text: "\n\n  first thought. another one.\nNext paragraph.")
        #expect(entry.preview == "first thought.")
        #expect(entry.title.contains("another one"))
        #expect(Entry(text: "“really?” yes.").preview == "“really?”")
        #expect(Entry(text: "Dr. Lee paid $2.50. Then left.").preview == "Dr. Lee paid $2.50.")
        #expect(Entry(text: "wait! what?").preview == "wait!")
        #expect(Entry(text: "ひとつ。ふたつ。").preview == "ひとつ。")
        #expect(Entry(text: "a fragment\nnext line").preview == "a fragment")
        #expect(Entry(text: "  \n").preview == "Untitled")
    }

    @Test func countsWords() {
        #expect(" \t \n… !".wordCount == 0)
        #expect("Hello, world.\nDon’t stop!".wordCount == 4)
        #expect("🚲 café — naïve".wordCount == 2)
    }

    @Test func deadlineAndPause() {
        let start = Date(timeIntervalSince1970: 1000)
        var timer = WritingTimer()
        #expect(timer.seconds(at: start) == 900)
        timer.beginWriting(at: start)
        timer.toggle(at: start + 10.5)
        timer.beginWriting(at: start + 20)
        #expect(timer.paused)
        #expect(timer.seconds(at: start + 300) == 890)
        timer.toggle(at: start + 400)
        #expect(timer.seconds(at: start + 410) == 880)
        timer.finishIfDue(at: start + 1500)
        #expect(timer.finished)
        timer.beginWriting(at: start + 1501)
        #expect(timer.finished)
        timer.reset(minutes: 5)
        #expect(timer.seconds(at: start + 1502) == 300)
        #expect(!timer.running)
    }

    @Test func scrollingChangesTime() {
        var timer = WritingTimer()
        timer.step(1)
        #expect(timer.minutes == 20 && !timer.running)
        timer.step(-1)
        #expect(timer.minutes == 15)
        let start = Date.now
        timer.beginWriting(at: start)
        timer.step(-1, at: start + 5)
        #expect(timer.seconds(at: start + 5) == 600 && timer.running)
        timer.toggle(at: start + 6)
        timer.step(1, at: start + 7)
        #expect(timer.paused)
        timer.reset(minutes: 25)
        timer.step(1)
        #expect(timer.minutes == 30)
        timer.step(1)
        #expect(timer.untimed && !timer.finished)
        timer.step(1)
        #expect(timer.untimed)
        timer.step(-1)
        #expect(timer.minutes == 30)
        timer.step(-1)
        #expect(timer.minutes == 25)
        timer.reset(minutes: 5)
        timer.step(-1)
        #expect(timer.minutes == 5)
    }

    @Test func grammarUsesRelativeUTF16Offsets() throws {
        let details: [[String: Any]] = [
            [NSGrammarRange: NSValue(range: NSRange(location: 3, length: 3)),
             NSGrammarUserDescription: "Use a singular verb.", NSGrammarCorrections: ["is"]]
        ]
        let result = NSTextCheckingResult.grammarCheckingResult(range: NSRange(location: 7, length: 10),
                                                              details: details)
        let issue = try #require(Issue.parse([result], length: 17).first)
        #expect(issue.range == NSRange(location: 10, length: 3))
        #expect(issue.corrections == ["is"])
        #expect(Issue.parse([result], length: 12).isEmpty)
    }
}

@MainActor
@Suite("Local storage")
struct JournalTests {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let defaults: UserDefaults
    let journal: Journal

    init() {
        defaults = UserDefaults(suiteName: folder.lastPathComponent)!
        journal = Journal(folder: folder, defaults: defaults)
    }

    private func cleanUp() {
        defaults.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func historyRoundTrip() throws {
        defer { cleanUp() }
        journal.edit("  \n  ")
        #expect(journal.newEntry())
        #expect(journal.entries.isEmpty)
        let first = journal.current
        journal.edit("One small thought\nSecond line")
        #expect(journal.newEntry())
        #expect(journal.entries.first?.title == "One small thought")
        #expect(journal.count == 0)
        journal.edit("Another entry")
        #expect(journal.open(first))
        #expect(journal.count == 5)
        let restored = Journal(folder: folder, defaults: defaults)
        #expect(restored.current.id == first.id)
        #expect(restored.entries.count == 2)
        #expect(restored.text == "One small thought\nSecond line")
        #expect(!restored.open(Entry()))
        #expect(restored.text == journal.text)
    }

    @Test func historyPreservesOriginalWritingDates() throws {
        defer { cleanUp() }
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        let file = journal.url(for: journal.current)
        try "Original".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.creationDate: old], ofItemAtPath: file.path)
        journal.refresh()
        let imported = try #require(journal.entries.first)
        #expect(imported.created == old)
        #expect(journal.newEntry())
        journal.edit("Later")
        #expect(journal.open(imported))
        journal.edit("Revised")
        #expect(journal.save())
        let restored = Journal(folder: folder, defaults: defaults)
        #expect(restored.current.created == old)
        #expect(restored.current.modified > old)
        #expect(restored.entries.map(\.title) == ["Later", "Revised"])
        let disk = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(disk[.creationDate] as? Date == old)
        // Simulate an external editor replacing the file and its birth time.
        try "Another edit".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.creationDate: Date.now], ofItemAtPath: file.path)
        let reopened = Journal(folder: folder, defaults: defaults)
        #expect(reopened.current.created == old)
        #expect(reopened.text == "Another edit")
    }

    @Test func autoSave() async throws {
        defer { cleanUp() }
        journal.edit("Still here")
        try await Task.sleep(for: .seconds(1))
        let file = journal.url(for: journal.current)
        #expect(try String(contentsOf: file, encoding: .utf8) == "Still here")
    }

    @Test func failedSaveKeepsDraft() throws {
        defer { cleanUp() }
        let blocked = folder.appending(path: "file")
        try Data().write(to: blocked)
        let other = Journal(folder: blocked.appending(path: "directory"), defaults: defaults)
        other.edit("Keep this draft")
        #expect(!other.newEntry())
        #expect(other.text == "Keep this draft")
        #expect(other.error != nil)
    }

    @Test func resolveDoesNotRewriteText() throws {
        defer { cleanUp() }
        let text = "xxyy and xxyy"
        let issue = Issue(range: NSRange(location: 9, length: 4), explanation: nil, corrections: [])
        let first = Issue(range: NSRange(location: 0, length: 4), explanation: nil, corrections: [])
        journal.edit(text)
        #expect(journal.save())
        let originalDate = journal.current.modified
        journal.resolve(Resolution(issue, in: text))
        #expect(journal.current.modified == originalDate)
        #expect(!journal.resolved.contains(Resolution(first, in: text)))
        #expect(try String(contentsOf: journal.url(for: journal.current), encoding: .utf8) == text)

        journal.trackEdit(newRange: NSRange(location: 0, length: 3), change: 3)
        journal.edit("🌱 " + text)
        #expect(journal.save())
        let restored = Journal(folder: folder, defaults: defaults)
        #expect(restored.resolved.first?.range == NSRange(location: 12, length: 4))
        #expect(restored.resolved.first?.phrase == "xxyy")
        restored.trackEdit(newRange: NSRange(location: 13, length: 0), change: -1)
        #expect(restored.resolved.isEmpty)
        #expect(journal.newEntry())
        #expect(journal.resolved.isEmpty)
    }

    @Test func staleCountCannotLeakToNextEntry() async throws {
        defer { cleanUp() }
        journal.edit(String(repeating: "word ", count: 20000))
        #expect(journal.newEntry())
        journal.edit("Only one line")
        try await Task.sleep(for: .milliseconds(150))
        #expect(journal.count == 3)
        #expect(journal.save())
    }
}
