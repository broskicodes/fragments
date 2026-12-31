import Foundation
import Testing

@MainActor
@Suite("Two Mac sync")
struct SyncTests {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var shared: URL { root.appending(path: "Shared", directoryHint: .isDirectory) }

    func mac(_ device: String) -> (Journal, SyncStorage) {
        let folder = root.appending(path: device + "/Entries", directoryHint: .isDirectory)
        let defaults = UserDefaults(suiteName: root.lastPathComponent + device)!
        return (Journal(folder: folder, defaults: defaults),
                SyncStorage(entries: folder, device: device, testFolder: shared))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
        for device in ["A", "B"] {
            let name = root.lastPathComponent + device
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        }
    }

    @discardableResult
    func exchange(_ journal: Journal, _ store: SyncStorage) throws -> SyncPlan {
        let plan = try store.plan(journal.entries, known: [:])
        let accepted = try plan.changes.filter { try journal.apply($0) }
        _ = try store.commit(accepted)
        return plan
    }

    @Test func crossMacEditsAndReview() throws {
        defer { cleanup() }
        let (a, left) = mac("A")
        let (b, right) = mac("B")
        let text = "🌱 speling"
        let issue = Issue(range: NSRange(location: 3, length: 7), explanation: nil, corrections: [])
        a.edit(text)
        #expect(a.save())
        a.resolve(Resolution(issue, in: text))
        let original = a.current
        try exchange(a, left)
        try exchange(b, right)
        #expect(b.entries.count == 1)
        let imported = try #require(b.entries.first)
        #expect(b.open(imported))
        #expect(b.text == text)
        #expect(b.current.created == original.created)
        #expect(abs(b.current.modified.timeIntervalSince(original.modified)) < 0.01)
        #expect(b.resolved == a.resolved)
        b.edit(text + " from the other Mac")
        #expect(b.save())
        try exchange(b, right)
        let (reopened, _) = mac("A")
        let revision = reopened.externalRevision
        try exchange(reopened, left)
        #expect(reopened.externalRevision > revision)
        #expect(reopened.text == b.text)
        #expect(reopened.current.created == original.created)
        #expect(reopened.entries.count == 1)
        #expect(try exchange(reopened, left).changes.isEmpty)
        #expect(try exchange(b, right).changes.isEmpty)
    }

    @Test func simultaneousOfflineEditsConvergeWithoutLosingEitherText() throws {
        defer { cleanup() }
        let (a, left) = mac("A")
        let (b, right) = mac("B")
        a.edit("Common text")
        #expect(a.save())
        try exchange(a, left)
        try exchange(b, right)
        let imported = try #require(b.entries.first)
        #expect(b.open(imported))
        a.edit("One version")
        b.edit("Another version")
        #expect(a.save() && b.save())
        // Both writers prepared their updates before either had a network connection.
        let first = try left.plan(a.entries, known: [:])
        let second = try right.plan(b.entries, known: [:])
        _ = try left.commit(first.changes)
        _ = try right.commit(second.changes)
        let (one, _) = mac("A")
        let (two, _) = mac("B")
        let firstMerge = try left.plan(one.entries, known: [:])
        let secondMerge = try right.plan(two.entries, known: [:])
        _ = try left.commit(firstMerge.changes.filter { try one.apply($0) })
        _ = try right.commit(secondMerge.changes.filter { try two.apply($0) })
        for _ in 0..<3 {
            try exchange(one, left)
            try exchange(two, right)
        }
        #expect(one.entries.count == 2 && two.entries.count == 2)
        #expect(one.conflictIDs == two.conflictIDs && one.conflictIDs.count == 1)
        #expect(Set(one.entries.map(\.title)) == ["One version", "Another version"])
        #expect(Set(two.entries.map(\.title)) == Set(one.entries.map(\.title)))
        #expect(one.text == "One version" && two.text == "Another version")
        #expect(one.entries.allSatisfy { $0.created == a.current.created })
        #expect(try exchange(one, left).changes.isEmpty)
    }

    @Test func staleResultNeverOverwritesTypingOrNewerSave() throws {
        defer { cleanup() }
        let (a, left) = mac("A")
        let (b, right) = mac("B")
        a.edit("Original")
        #expect(a.save())
        try exchange(a, left)
        try exchange(b, right)
        let imported = try #require(b.entries.first)
        #expect(b.open(imported))
        a.edit("Incoming")
        #expect(a.save())
        try exchange(a, left)
        let change = try #require(right.plan(b.entries, known: [:]).changes.first)
        b.edit("Still writing")
        #expect(try !b.apply(change))
        #expect(b.save())
        #expect(try !b.apply(change))
        #expect(b.text == "Still writing")
        #expect(try String(contentsOf: b.url(for: b.current), encoding: .utf8) == b.text)
    }

    @Test func unavailableDriveThenRestart() async throws {
        defer { cleanup() }
        let (a, left) = mac("A")
        let settings = UserDefaults(suiteName: root.lastPathComponent + "A")!
        try Data().write(to: shared)
        let sync = CloudSync(journal: a, defaults: settings, storage: left)
        #expect(!sync.enabled)
        sync.setEnabled(true)
        a.edit("Saved while offline")
        #expect(a.save())
        await sync.run()
        #expect(sync.status.contains("Retrying"))
        #expect(sync.needsFlush)
        sync.setEnabled(false)
        try FileManager.default.removeItem(at: shared)
        let (reopened, _) = mac("A")
        #expect(reopened.text == "Saved while offline")
        let resumed = CloudSync(journal: reopened, defaults: settings, storage: left)
        resumed.setEnabled(true)
        await resumed.run()
        resumed.setEnabled(false)
        let (b, right) = mac("B")
        try exchange(b, right)
        #expect(b.entries.first?.title == reopened.text)
    }

    @Test func malformedOrMissingCloudDataCannotRemoveLocalEntries() throws {
        defer { cleanup() }
        let (a, left) = mac("A")
        a.edit("Keep me")
        #expect(a.save())
        try exchange(a, left)
        let file = try #require(FileManager.default.contentsOfDirectory(at: shared,
                                    includingPropertiesForKeys: nil).first)
        try Data("broken".utf8).write(to: file)
        #expect(a.newEntry())
        a.edit("Independent")
        #expect(a.save())
        #expect(try exchange(a, left).failed)
        let (b, right) = mac("B")
        try exchange(b, right)
        #expect(b.entries.map(\.title) == ["Independent"])
        try FileManager.default.removeItem(at: file)
        try exchange(a, left)
        try exchange(b, right)
        #expect(Set(b.entries.map(\.title)) == ["Keep me", "Independent"])
    }
}
