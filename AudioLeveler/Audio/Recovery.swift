import Foundation

// Mutated only on the control queue. A scheduled start owns one generation.
struct Recovery {
    enum Phase: Equatable { case idle, starting, waiting, running, rebuilding, sleeping, failed }
    private(set) var phase: Phase = .idle
    private(set) var generation: UInt64 = 0
    private(set) var desiredEnabled = false
    private(set) var asleep = false
    private(set) var retries = 0
    private var deviceUID: String?

    mutating func enable() {
        generation &+= 1
        desiredEnabled = true
        retries = 0
        deviceUID = nil
        phase = asleep ? .sleeping : .starting
    }

    mutating func stop(failed: Bool = false) {
        generation &+= 1
        desiredEnabled = false
        phase = failed ? .failed : .idle
    }

    mutating func sleep() {
        asleep = true
        generation &+= 1
        if desiredEnabled { phase = .sleeping }
    }

    mutating func wake() -> Bool {
        guard asleep else { return false }
        asleep = false
        guard desiredEnabled else { return false }
        retries = 0
        rebuild()
        return true
    }

    mutating func waitForPlayback() {
        guard desiredEnabled, !asleep else { return }
        phase = .waiting
    }

    mutating func running(uid: String) {
        guard desiredEnabled, !asleep else { return }
        // A brief callback on the same device must not replenish the retry budget.
        if deviceUID != uid { retries = 0 }
        deviceUID = uid
        phase = .running
    }

    mutating func rebuild() {
        guard desiredEnabled, !asleep else { return }
        generation &+= 1
        phase = .rebuilding
    }

    mutating func nextRetry() -> Int? {
        guard desiredEnabled, !asleep, retries < 3 else { return nil }
        let delay = 500 << retries
        retries += 1
        rebuild()
        return delay
    }

    func accepts(_ token: UInt64) -> Bool {
        desiredEnabled && !asleep && generation == token
    }
}

// Per session. Only continuous external output counts toward startup timeouts.
struct PlaybackClock {
    private var since: UInt64?

    mutating func elapsed(active: Bool, now: UInt64) -> UInt64? {
        guard active else { since = nil; return nil }
        let start = since ?? now
        since = start
        return now - start
    }
}

struct OverloadWindow {
    private var start: DispatchTime?
    private var count = 0
    mutating func record(_ now: DispatchTime) -> Bool {
        if let start, now < start + 2 {
            count += 1
        } else {
            start = now
            count = 1
        }
        return count >= 5
    }
}
