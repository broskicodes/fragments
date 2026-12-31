import Foundation
import Observation

@MainActor @Observable
final class CloudSync {
    private(set) var enabled: Bool
    private(set) var status = "Saved on this Mac"
    private(set) var needsFlush = false
    private(set) var working = false
    @ObservationIgnored private let journal: Journal
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storage: SyncStorage
    @ObservationIgnored private let queue = DispatchQueue(label: "fragments.iCloud", qos: .utility)
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var known = [UUID: [String: Date]]()
    @ObservationIgnored private var edits = 0
    @ObservationIgnored private var requested = false

    init(journal: Journal, defaults: UserDefaults = .standard, storage: SyncStorage? = nil) {
        self.journal = journal
        self.defaults = defaults
        self.enabled = defaults.bool(forKey: "iCloudSync")
        self.storage = storage ?? SyncStorage(entries: journal.folder, device: Self.deviceID())
        journal.onSave = { [weak self] in self?.saved() }
    }

    // Keep the writer ID specific to this host even when preferences migrate.
    private static func deviceID() -> String {
        let key = "syncWriter" as CFString
        if let id = CFPreferencesCopyValue(key, kCFPreferencesCurrentApplication,
                                          kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? String,
           UUID(uuidString: id) != nil { return id }
        let id = UUID().uuidString
        CFPreferencesSetValue(key, id as CFString, kCFPreferencesCurrentApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return id
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: "iCloudSync")
        scheduled?.cancel()
        scheduled = nil
        known.removeAll()
        needsFlush = false
        status = "Saved on this Mac"
        if value { request() }
    }

    private func saved() {
        guard enabled else { return }
        edits += 1
        if !needsFlush { schedule(after: 2) }
        needsFlush = true
    }

    func request() {
        guard enabled else { return }
        if working { requested = true; return }
        schedule(after: 0)
    }

    private func schedule(after seconds: Int) {
        guard enabled else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self else { return }
            self.scheduled = nil
            await self.run()
        }
    }

    private func background<T: Sendable>(_ work: @escaping @Sendable (SyncStorage) throws -> T) async throws -> T {
        let storage = self.storage
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work(storage) })
            }
        }
    }

    func run() async {
        guard enabled, !working else { return }
        let start = edits
        working = true
        requested = false
        status = "Checking iCloud Drive…"
        let slow = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            if self?.enabled == true { self?.status = "Waiting for iCloud Drive. You can keep writing." }
        }
        var next = 25
        defer {
            slow.cancel()
            working = false
            if enabled { schedule(after: requested ? 0 : (start != edits ? 2 : next)) }
        }

        do {
            let plan = try await background { [entries = journal.entries, known] store in
                try store.plan(entries, known: known)
            }
            guard enabled else { return }
            known = plan.unchanged
            var accepted = [SyncChange]()
            var deferred = false
            var failed = plan.failed
            for (index, change) in plan.changes.enumerated() {
                if index.isMultiple(of: 10) { await Task.yield() }
                guard enabled else { break }
                do {
                    if try journal.apply(change) { accepted.append(change) }
                    else { deferred = true }
                } catch { failed = true }
            }
            let sent = try await background { [accepted] store in try store.commit(accepted) }
            guard enabled else { return }
            if start == edits && !deferred && !failed { needsFlush = false }
            if failed {
                status = "Some entries couldn’t sync. Retrying automatically."
                next = 15
            } else if plan.waiting || sent || deferred || start != edits {
                status = deferred ? "Waiting for edits to finish…" : "Waiting for iCloud Drive…"
                next = deferred ? 3 : 6
            } else {
                status = "Last checked at " + Date.now.formatted(date: .omitted, time: .standard)
            }
        } catch {
            if enabled {
                status = (error as? SyncFailure)?.errorDescription ?? "iCloud Drive unavailable. Retrying automatically."
                next = 15
            }
        }
    }
}
