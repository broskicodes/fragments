import Foundation
import Observation

struct Entry: Identifiable, Equatable {
    let id: UUID
    let created: Date
    var modified: Date
    let title: String

    // Keep the full first line searchable, even when its next sentence is lowercase.
    var preview: String {
        let abbreviations = ["mr.", "mrs.", "ms.", "dr.", "prof.", "e.g.", "i.e."]
        let boundary = #/(?:[.!?…]+["'”’)\]]*(?=\s|$)|[。！？]+[」』”’）]*)/#
        for match in title.matches(of: boundary) {
            let sentence = title[..<match.range.upperBound]
            if let last = sentence.split(whereSeparator: \.isWhitespace).last,
               abbreviations.contains(last.lowercased()) { continue }
            return String(sentence)
        }
        return title
    }

    init(id: UUID = UUID(), created: Date = .now, modified: Date = .now, text: String = "") {
        self.id = id
        self.created = created
        self.modified = modified
        let first = text.prefix(512).split(whereSeparator: \.isNewline)
            .lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        title = String(first?.prefix(100) ?? "Untitled")
    }
}

extension String {
    var wordCount: Int {
        var count = 0
        enumerateSubstrings(in: startIndex..<endIndex, options: [.byWords, .substringNotRequired]) {
            _, _, _, stop in
            if Task.isCancelled { stop = true } else { count += 1 }
        }
        return count
    }
}

@Observable @MainActor
final class Journal {
    private(set) var entries: [Entry] = []
    private(set) var current = Entry()
    private(set) var text = ""
    private(set) var count = 0
    private(set) var resolved = [Resolution]()
    private(set) var error: String?
    let folder: URL

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var counting: Task<Void, Never>?
    private var dirty = false
    private var contentChanged = false

    init(folder: URL, defaults: UserDefaults = .standard) {
        self.folder = folder
        self.defaults = defaults
        refresh()
        if let last = defaults.string(forKey: "currentEntry"),
           let entry = entries.first(where: { $0.id.uuidString == last }) {
            open(entry)
        }
    }

    func url(for entry: Entry) -> URL {
        folder.appending(path: entry.id.uuidString + ".txt")
    }

    // Keep the original timestamp even if another editor replaces the text file.
    private func creationURL(for id: UUID) -> URL {
        folder.appending(path: ".\(id.uuidString).created.json")
    }

    private func creationDate(for id: UUID, fallback: Date) -> Date {
        guard let data = try? Data(contentsOf: creationURL(for: id)),
              let seconds = try? JSONDecoder().decode(Double.self, from: data) else { return fallback }
        return Date(timeIntervalSince1970: seconds)
    }

    private var reviewURL: URL {
        folder.appending(path: ".\(current.id.uuidString).resolved.json")
    }

    func resolve(_ item: Resolution) {
        resolved.append(item)
        dirty = true
        save()
    }

    func trackEdit(newRange: NSRange, change: Int) {
        guard !resolved.isEmpty else { return }
        let old = NSRange(location: newRange.location, length: newRange.length - change)
        resolved = resolved.compactMap { $0.updating(for: old, delta: change) }
    }

    func refresh() {
        guard save() else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .isRegularFileKey]
            let files = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
            )
            var list = [Entry]()
            var unreadable = 0
            for file in files where file.pathExtension == "txt" {
                guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
                do {
                    let attributes = try file.resourceValues(forKeys: keys)
                    guard attributes.isRegularFile == true else { continue }
                    let handle = try FileHandle(forReadingFrom: file)
                    defer { try? handle.close() }
                    let prefix = try handle.read(upToCount: 2048) ?? Data()
                    let created = creationDate(for: id, fallback: attributes.creationDate ?? .now)
                    list.append(Entry(id: id, created: created,
                                      modified: attributes.contentModificationDate ?? .now,
                                      text: String(decoding: prefix, as: UTF8.self)))
                } catch {
                    unreadable += 1
                }
            }
            entries = list.sorted { $0.created > $1.created }
            error = unreadable == 0 ? nil : "Some entries could not be read."
        } catch {
            self.error = "Couldn’t open history. \(error.localizedDescription)"
        }
    }

    func edit(_ value: String) {
        text = value
        contentChanged = true
        dirty = true
        updateCount()
        // Throttle instead of waiting for a typing pause. Long sessions save too.
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            self?.save()
        }
    }

    @discardableResult
    func save() -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard dirty else { return true }
        if !entries.contains(where: { $0.id == current.id }),
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dirty = false
            contentChanged = false
            return true
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if contentChanged {
                let file = url(for: current)
                let stamp = creationURL(for: current.id)
                if !FileManager.default.fileExists(atPath: stamp.path) {
                    let timestamp = try JSONEncoder().encode(current.created.timeIntervalSince1970)
                    try timestamp.write(to: stamp, options: .atomic)
                }
                try text.write(to: file, atomically: true, encoding: .utf8)
                // Atomic replacement can reset the creation date to the time of the edit.
                try FileManager.default.setAttributes([.creationDate: current.created], ofItemAtPath: file.path)
                current = Entry(id: current.id, created: current.created, text: text)
                if let index = entries.firstIndex(where: { $0.id == current.id }) {
                    entries[index] = current
                } else {
                    entries.insert(current, at: 0)
                }
                contentChanged = false
            }
            if !resolved.isEmpty || FileManager.default.fileExists(atPath: reviewURL.path) {
                try JSONEncoder().encode(resolved).write(to: reviewURL, options: .atomic)
            }
            defaults.set(current.id.uuidString, forKey: "currentEntry")
            dirty = false
            error = nil
            return true
        } catch {
            self.error = "Entry unsaved. \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func newEntry() -> Bool {
        guard save() else { return false }
        current = Entry()
        text = ""
        resolved = []
        updateCount()
        defaults.removeObject(forKey: "currentEntry")
        return true
    }

    @discardableResult
    func open(_ entry: Entry) -> Bool {
        guard save() else { return false }
        do {
            let contents = try String(contentsOf: url(for: entry), encoding: .utf8)
            current = entries.first(where: { $0.id == entry.id }) ?? entry
            text = contents
            resolved = (try? JSONDecoder().decode([Resolution].self, from: Data(contentsOf: reviewURL))) ?? []
            updateCount()
            defaults.set(entry.id.uuidString, forKey: "currentEntry")
            return true
        } catch {
            self.error = "Couldn’t open the entry. \(error.localizedDescription)"
            return false
        }
    }

    private func updateCount() {
        counting?.cancel()
        let snapshot = text
        if snapshot.utf8.count < 4096 {
            count = snapshot.wordCount
            return
        }
        counting = Task.detached { [weak self] in
            let total = snapshot.wordCount
            if !Task.isCancelled { await self?.publish(total) }
        }
    }

    private func publish(_ total: Int) {
        if !Task.isCancelled { count = total }
    }
}
