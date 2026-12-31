import Foundation

/// One atomic document carries text, timestamps and the matching review ranges.
struct EntryBody: Codable, Equatable, Sendable {
    let created: Date
    let modified: Date
    let text: String
    var resolved: [Resolution]

    static func read(_ entry: Entry, folder: URL) throws -> Self {
        let id = entry.id.uuidString
        let file = folder.appending(path: id + ".txt")
        let review = folder.appending(path: ".\(id).resolved.json")
        let resolved = FileManager.default.fileExists(atPath: review.path)
            ? try JSONDecoder().decode([Resolution].self, from: Data(contentsOf: review)) : []
        return try Self(created: entry.created,
                        modified: file.resourceValues(forKeys: [.contentModificationDateKey])
                            .contentModificationDate ?? entry.modified,
                        text: String(contentsOf: file, encoding: .utf8), resolved: resolved)
    }

    func matches(_ other: Self) -> Bool {
        // File systems can round modification times when importing a document.
        text.utf8.elementsEqual(other.text.utf8) && resolved == other.resolved
    }
}

struct SyncRecord: Codable, Equatable, Sendable {
    let id: UUID
    var body: EntryBody
    var revision: UUID
    var clock: [String: Int]
    let conflictCopy: Bool

    static func local(_ id: UUID, body: EntryBody, base: Self?, device: String) -> Self {
        if let base, base.body.matches(body) { return base }
        var clock = base?.clock ?? [:]
        clock[device, default: 0] += 1
        return Self(id: id, body: body, revision: UUID(), clock: clock,
                    conflictCopy: base?.conflictCopy ?? false)
    }

    // A later wall clock alone cannot show whether the author saw the other edit.
    func includes(_ other: Self) -> Bool {
        other.clock.allSatisfy { clock[$0.key, default: 0] >= $0.value }
    }

    /// Every Mac chooses the same primary and the same ID for each extra draft.
    /// Only concurrent, different texts need extra entries.
    static func merge(_ records: [Self]) -> (primary: Self, copies: [Self]) {
        let heads = records.filter { candidate in
            !records.contains { $0.includes(candidate) && $0.clock != candidate.clock }
        }.sorted {
            if $0.body.modified != $1.body.modified { return $0.body.modified > $1.body.modified }
            return $0.revision.uuidString > $1.revision.uuidString
        }
        var primary = heads[0]
        var copies = [Self]()
        for record in heads.dropFirst() {
            primary.clock.merge(record.clock, uniquingKeysWith: max)
            if primary.body.text.utf8.elementsEqual(record.body.text.utf8) {
                for item in record.body.resolved where !primary.body.resolved.contains(item) {
                    primary.body.resolved.append(item)
                }
            } else if !copies.contains(where: { $0.id == record.revision }) {
                copies.append(Self(id: record.revision, body: record.body, revision: record.revision,
                                   clock: ["original": 1], conflictCopy: true))
            }
        }
        return (primary, copies)
    }
}
