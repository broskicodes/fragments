import Foundation

struct SyncChange: Sendable {
    let previous: EntryBody?
    let record: SyncRecord
    let copies: [SyncRecord]
    let publish: Bool
}

struct SyncPlan: Sendable {
    var changes = [SyncChange]()
    var unchanged = [UUID: [String: Date]]()
    var waiting = false
    var failed = false
}

enum SyncFailure: LocalizedError {
    case unavailable, accountChanged, invalid
    var errorDescription: String? {
        switch self {
        case .unavailable: "iCloud Drive is unavailable. Retrying automatically."
        case .accountChanged: "Sync paused. Sign back in to the original Apple Account."
        case .invalid: "An entry could not be verified."
        }
    }
}

/// All calls, including account detection and placeholder downloads, run on a
/// dedicated queue. No iCloud file is used to open, autosave or close an entry.
struct SyncStorage: Sendable {
    let entries: URL
    let device: String
    var testFolder: URL? = nil

    private var state: URL {
        entries.deletingLastPathComponent().appending(path: "Sync", directoryHint: .isDirectory)
    }

    private func directory() throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
        if let testFolder {
            try fm.createDirectory(at: testFolder, withIntermediateDirectories: true)
            return testFolder
        }
        let drive = fm.homeDirectoryForCurrentUser.appending(
            path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        guard let account = fm.ubiquityIdentityToken, fm.isUbiquitousItem(at: drive),
              fm.isWritableFile(atPath: drive.path) else { throw SyncFailure.unavailable }
        // Never automatically copy a library to a different Apple Account.
        let identity = state.appending(path: "Account")
        if fm.fileExists(atPath: identity.path) {
            let data = try Data(contentsOf: identity)
            let token = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [type(of: account) as AnyClass], from: data)
            guard account.isEqual(token) else { throw SyncFailure.accountChanged }
        } else {
            try NSKeyedArchiver.archivedData(withRootObject: account, requiringSecureCoding: true)
                .write(to: identity, options: .atomic)
        }
        #if DEBUG
        let name = "fragments-dev"
        #else
        let name = "fragments"
        #endif
        let folder = drive.appending(path: name + "/Entries-v1", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func plan(_ local: [Entry], known: [UUID: [String: Date]]) throws -> SyncPlan {
        let fm = FileManager.default
        let folder = try directory()
        var result = SyncPlan()
        var remote = [UUID: [URL]]()
        var blocked = Set<UUID>()
        var stamps = [UUID: [String: Date]]()
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
            .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsUploadedKey,
            .ubiquitousItemUploadingErrorKey, .ubiquitousItemDownloadingErrorKey]
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                               options: .skipsHiddenFiles)
        for file in files where file.pathExtension == "json" {
            let name = file.lastPathComponent
            guard let id = UUID(uuidString: String(name.prefix(36))) else { continue }
            do {
                let values = try file.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true, values.isRegularFile == true else { throw SyncFailure.invalid }
                if values.ubiquitousItemDownloadingError != nil || values.ubiquitousItemUploadingError != nil {
                    result.failed = true
                }
                if let status = values.ubiquitousItemDownloadingStatus, status != .current {
                    result.waiting = true
                    blocked.insert(id)
                    try fm.startDownloadingUbiquitousItem(at: file)
                    continue
                }
                if values.ubiquitousItemIsUploaded == false { result.waiting = true }
                remote[id, default: []].append(file)
                stamps[id, default: [:]][name] = values.contentModificationDate ?? .now
            } catch {
                result.failed = true
                blocked.insert(id)
            }
        }

        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = Set(localByID.keys).union(remote.keys).subtracting(blocked)
        for id in ids {
            do {
                var signature = stamps[id] ?? [:]
                let entry = localByID[id]
                if let entry {
                    signature["text"] = entry.modified
                    let review = entries.appending(path: ".\(id.uuidString).resolved.json")
                    if fm.fileExists(atPath: review.path) {
                        signature["resolved"] = try review.resourceValues(forKeys: [.contentModificationDateKey])
                            .contentModificationDate ?? .now
                    }
                }
                if known[id] == signature {
                    result.unchanged[id] = signature
                    continue
                }

                let previous = try entry.map { try EntryBody.read($0, folder: entries) }
                let cache = state.appending(path: id.uuidString + ".json")
                let base = fm.fileExists(atPath: cache.path) ? try decode(cache, id: id) : nil
                let peers = try (remote[id] ?? []).map { try decode($0, id: id) }
                var versions = peers
                if let previous {
                    versions.append(.local(id, body: previous, base: base, device: device))
                }
                guard !versions.isEmpty else { continue }
                let (primary, forks) = SyncRecord.merge(versions)
                let copies = forks.filter { localByID[$0.id] == nil && remote[$0.id] == nil }
                let publish = !peers.contains(primary)
                if previous != nil, base == primary, !publish, copies.isEmpty {
                    result.unchanged[id] = signature
                } else {
                    result.changes.append(SyncChange(previous: previous, record: primary,
                                                     copies: copies, publish: publish))
                }
            } catch {
                // A single damaged document must not stop transfers for the rest.
                result.failed = true
            }
        }
        return result
    }

    private func decode(_ file: URL, id: UUID) throws -> SyncRecord {
        let value = try JSONDecoder().decode(SyncRecord.self, from: Data(contentsOf: file))
        guard value.id == id, !value.clock.isEmpty,
              value.clock.values.allSatisfy({ $0 > 0 && $0 < Int.max - 1 }),
              value.body.resolved.allSatisfy({
                  $0.range.location >= 0 && $0.range.length >= 0 &&
                  $0.range.location <= value.body.text.utf16.count - $0.range.length
              }) else { throw SyncFailure.invalid }
        return value
    }

    /// Remember the causal base before upload. Offline edits can be reconstructed
    /// from the local text and this record even if the app quits between passes.
    func commit(_ changes: [SyncChange]) throws -> Bool {
        let encoder = JSONEncoder()
        var outgoing = [(UUID, Data)]()
        for change in changes {
            for record in change.copies + [change.record] {
                let data = try encoder.encode(record)
                try data.write(to: state.appending(path: record.id.uuidString + ".json"), options: .atomic)
                if change.publish || record.id != change.record.id {
                    outgoing.append((record.id, data))
                }
            }
        }
        guard !outgoing.isEmpty else { return false }
        let folder = try directory()
        for (id, data) in outgoing {
            // Each Mac owns its own file. Two offline writers never replace the same path.
            let file = folder.appending(path: "\(id.uuidString)_\(device).json")
            try data.write(to: file, options: .atomic)
        }
        return true
    }
}
