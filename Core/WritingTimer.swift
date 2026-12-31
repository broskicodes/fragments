import Foundation

/// A deadline keeps the countdown accurate across sleep and delayed redraws.
struct WritingTimer {
    private static let maximumMinutes = 30

    private(set) var minutes: Int
    private(set) var deadline: Date?
    private var remaining: TimeInterval
    private var startsOnEdit = true

    init(minutes: Int = 15) {
        self.minutes = minutes
        remaining = TimeInterval(minutes * 60)
    }

    var untimed: Bool { minutes == 0 }
    var running: Bool { deadline != nil }
    var finished: Bool { !untimed && !running && remaining == 0 }
    var paused: Bool { !running && !startsOnEdit && !finished }

    func seconds(at now: Date) -> Int {
        max(0, Int(ceil(deadline?.timeIntervalSince(now) ?? remaining)))
    }

    mutating func beginWriting(at now: Date = .now) {
        if startsOnEdit { toggle(at: now) }
    }

    mutating func toggle(at now: Date = .now) {
        guard !untimed else { return }
        startsOnEdit = false
        if let deadline {
            remaining = max(0, deadline.timeIntervalSince(now))
            self.deadline = nil
        } else {
            if finished { remaining = TimeInterval(minutes * 60) }
            deadline = now.addingTimeInterval(remaining)
        }
    }

    mutating func reset(minutes: Int? = nil) {
        self = WritingTimer(minutes: minutes ?? self.minutes)
    }

    /// 5, 10, …, 30, ∞. Adjust the session without starting a paused timer.
    mutating func step(_ direction: Int, at now: Date = .now) {
        let wasRunning = running
        let wasPaused = paused
        let next: Int
        if untimed {
            guard direction < 0 else { return }
            next = Self.maximumMinutes
        } else {
            let left = seconds(at: now)
            next = direction > 0 ? (left / 300 + 1) * 5 : max(5, ((left - 1) / 300) * 5)
        }
        reset(minutes: next > Self.maximumMinutes ? 0 : next)
        if wasRunning { toggle(at: now) }
        else if wasPaused { startsOnEdit = false }
    }

    mutating func finishIfDue(at now: Date) {
        if let deadline, now >= deadline {
            self.deadline = nil
            remaining = 0
        }
    }
}
