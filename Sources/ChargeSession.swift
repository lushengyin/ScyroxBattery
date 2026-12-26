import Foundation

/// How the current charging session is being observed.
enum ChargeActivity: Equatable {
    /// Definitive signal from the mouse (card byte[5] == 1 or 0x20 notification).
    case definitive
    /// Inferred dock charging: receiver online, wireless link down, last battery 0...99.
    case inferredDock
    /// Quiet full-battery standby on the dock: receiver online, wireless link down,
    /// last battery 100 ("可能已充满（推测）"). Still counts as a charge session.
    case fullStandby

    var isDefinitive: Bool { self == .definitive }

    /// The charging activity currently observable in `state`, if any.
    static func current(for state: DeviceState) -> ChargeActivity? {
        guard state.receiverConnected else { return nil }
        if state.isDefinitiveCharging { return .definitive }
        if state.hasInferredDockCharging { return .inferredDock }
        if state.hasLastKnownFullBattery { return .fullStandby }
        return nil
    }
}

/// One charge session: from the moment charging is detected until the mouse
/// leaves the dock / the charging signal turns off.
struct ChargeSession: Codable, Equatable {
    /// When charging started (or was first observed).
    var startedAt: Date
    /// When charging ended. `nil` while the session is still active.
    var endedAt: Date?
    /// Last known battery before charging began (nil when unknown).
    var batteryBefore: Int?
    /// First valid, non-transient battery reading after charging ended
    /// (nil until a real reading arrives).
    var batteryAfter: Int?
    /// True when the session ever had a definitive charging signal; false for
    /// inferred dock charging / full-battery standby.
    var isDefinitive: Bool
    /// Last time the session was observed active. Persisted so an app relaunch
    /// that discovers charging already stopped can close the session at the
    /// last known active moment instead of "now".
    var lastSeenAt: Date
    /// True when the session ended because the mouse woke up / reconnected to
    /// the wireless link, which is when the transient 99% (0x63) wake reading
    /// can appear. Used to filter that transient from `batteryAfter`.
    var endedByReconnect: Bool

    init(
        startedAt: Date,
        endedAt: Date? = nil,
        batteryBefore: Int? = nil,
        batteryAfter: Int? = nil,
        isDefinitive: Bool,
        lastSeenAt: Date? = nil,
        endedByReconnect: Bool = false
    ) {
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.batteryBefore = batteryBefore
        self.batteryAfter = batteryAfter
        self.isDefinitive = isDefinitive
        self.lastSeenAt = lastSeenAt ?? endedAt ?? startedAt
        self.endedByReconnect = endedByReconnect
    }
}

/// An inferred dock-charging interval that has not yet been confirmed by a real
/// battery increase. It is shown in the UI while the wireless link is down and
/// persisted so charging that spans an app restart keeps its original start
/// time, but it never becomes part of `sessions` until the first reading after
/// reconnecting proves the battery rose. Sleep/idle intervals are discarded.
struct ChargePendingInference: Codable, Equatable {
    var startedAt: Date
    var batteryBefore: Int?
    var endedAt: Date?
    var batteryAfter: Int?
    var endedByReconnect: Bool
    var lastSeenAt: Date
    /// True when this offline interval started right after a validated
    /// inferred session ended (quick re-dock blip to merge).
    var mergeWithLast: Bool
}

/// Pure state machine that turns `DeviceState` observations into persisted
/// charge sessions.
///
/// Only the mouse's definitive charging signal (card byte[5] == 1 or 0x20
/// notification) is treated as confirmed charging. A dropped wireless link is
/// indistinguishable from the mouse going to sleep / idle, so it never opens
/// or extends a persisted session by itself: such an interval is held as a
/// pending dock inference and only becomes a session when the first reading
/// after reconnecting proves the battery actually rose. Sleep / idle intervals
/// therefore never count as charging time.
struct ChargeTracker {
    /// A charging signal briefly disappearing and coming back within this
    /// window (quick dock/undock blip, wireless notification jitter, HID
    /// reopen during wake) is treated as the same session.
    static let debounceInterval: TimeInterval = 5
    /// Window after a reconnect in which a 99% reading is treated as the
    /// mouse's transient 0x63 wake value.
    static let transientWakeWindow: TimeInterval = 0.5
    /// Maximum gap between two fresh device observations that may still be
    /// counted as one continuous charging session. Longer gaps (system
    /// sleep, app quit, HID silence / no data) are excluded: the previous
    /// session ends at its last observed moment and a new one starts after
    /// charging is observed again.
    static let maxObservationGap: TimeInterval = 120
    /// Upper bounds for plausible single-session durations. Sessions longer
    /// than these are treated as stale/abnormal artifacts (e.g. an old
    /// inferred session spanning a multi-hour sleep gap) and dropped.
    static let maxInferredChargeDuration: TimeInterval = 12 * 60 * 60
    static let maxDefinitiveChargeDuration: TimeInterval = 12 * 60 * 60
    /// Number of recent sessions kept in history.
    static let maxSessions = 10

    private(set) var sessions: [ChargeSession] = []
    private var lastReceiverConnected = false
    /// Last `DeviceState.lastUpdate` we treated as a real device observation.
    /// Restored derived flags (e.g. `inferredDockCharging` recomputed from a
    /// persisted battery before the first card reply) do not carry a fresh
    /// `lastUpdate`, so they must not start or end a session.
    private var lastObservedUpdate: Date?
    /// An active session loaded from disk; until we observe a real state we
    /// cannot tell whether charging is still underway.
    private var restoredActiveSession = false
    /// An inferred dock interval that has not been confirmed by a battery
    /// increase yet. Never counted in `sessions` until the mouse reconnects
    /// with a higher reading; persisted separately so a restart does not lose
    /// its start time.
    private var pendingDock: ChargePendingInference?
    /// Pending inference loaded from disk and not yet re-observed.
    private var restoredPending = false

    init(
        sessions: [ChargeSession] = [],
        pendingInference: ChargePendingInference? = nil,
        now: Date = Date()
    ) {
        let sanitized = Self.sanitize(sessions)
        self.sessions = sanitized
        if let last = sanitized.last, last.endedAt == nil {
            restoredActiveSession = true
        }
        if let pendingInference {
            let sanitizedPending = Self.sanitizePending(pendingInference, now: now)
            self.pendingDock = sanitizedPending
            self.restoredPending = sanitizedPending != nil
            if let pending = sanitizedPending,
               pending.endedAt != nil,
               pending.batteryAfter != nil {
                self.restoredPending = false
                self.pendingDock = nil
                self.finalizePendingDock(pending)
            }
        }
    }

    /// The session currently in progress, if any.
    var activeSession: ChargeSession? {
        sessions.last.flatMap { $0.endedAt == nil ? $0 : nil }
    }

    /// The most recent completed session ("上次充电").
    var lastCompletedSession: ChargeSession? {
        sessions.last(where: { $0.endedAt != nil })
    }

    /// Whether an unconfirmed inferred dock interval is being tracked.
    var hasPendingDockInference: Bool { pendingDock != nil }

    /// Snapshot of the unconfirmed dock inference for UI/persistence.
    var pendingInference: ChargePendingInference? { pendingDock }

    /// Normalize loaded/persisted sessions: clamp invalid battery values, fix
    /// reversed intervals, ensure only the newest session can be open, drop
    /// sessions that cannot represent real charging (unconfirmed inferred
    /// sessions such as sleep/idle periods, or absurd durations), cap the
    /// history length.
    static func sanitize(_ raw: [ChargeSession]) -> [ChargeSession] {
        var result = raw.sorted { $0.startedAt < $1.startedAt }
        for index in result.indices {
            if let battery = result[index].batteryBefore, !(0...100).contains(battery) {
                result[index].batteryBefore = nil
            }
            if let battery = result[index].batteryAfter, !(0...100).contains(battery) {
                result[index].batteryAfter = nil
            }
            if let endedAt = result[index].endedAt, endedAt < result[index].startedAt {
                result[index].endedAt = result[index].startedAt
            }
            if result[index].lastSeenAt < result[index].startedAt {
                result[index].lastSeenAt = result[index].endedAt ?? result[index].startedAt
            }
        }
        if result.count > 1 {
            for index in 0..<(result.count - 1) where result[index].endedAt == nil {
                result[index].endedAt = max(result[index].startedAt, result[index + 1].startedAt)
                result[index].endedByReconnect = false
            }
        }
        result = result.filter { isValidStoredSession($0) }
        if result.count > maxSessions {
            result.removeFirst(result.count - maxSessions)
        }
        return result
    }

    /// Normalize a persisted pending dock inference and drop it when it can
    /// no longer become a plausible charge (missing before battery, reversed
    /// interval, or longer than the inferred-session cap).
    static func sanitizePending(_ pending: ChargePendingInference, now: Date = Date()) -> ChargePendingInference? {
        var result = pending
        if let battery = result.batteryBefore, !(0...100).contains(battery) {
            result.batteryBefore = nil
        }
        if let battery = result.batteryAfter, !(0...100).contains(battery) {
            result.batteryAfter = nil
        }
        guard result.batteryBefore != nil else { return nil }
        if let endedAt = result.endedAt, endedAt < result.startedAt {
            result.endedAt = result.startedAt
        }
        if result.lastSeenAt < result.startedAt {
            result.lastSeenAt = result.endedAt ?? result.startedAt
        }
        let referenceEnd = result.endedAt ?? now
        guard referenceEnd.timeIntervalSince(result.startedAt) <= maxInferredChargeDuration else {
            return nil
        }
        if let endedAt = result.endedAt, result.batteryAfter == nil {
            // Waiting for the post-reconnect reading; ignore if we never saw
            // the mouse again within the plausible charge window.
            guard now.timeIntervalSince(endedAt) <= maxInferredChargeDuration else {
                return nil
            }
        }
        return result
    }

    /// A persisted session is kept only when it can be trusted as real
    /// charging evidence. Inferred sessions must be completed, show a real
    /// battery increase, and stay within a plausible duration; open inferred
    /// sessions are never persisted (they are only a live guess). Definitive
    /// sessions are kept unless their duration is absurd.
    private static func isValidStoredSession(_ session: ChargeSession) -> Bool {
        if !session.isDefinitive {
            guard let endedAt = session.endedAt else { return false }
            guard let before = session.batteryBefore,
                  let after = session.batteryAfter,
                  (0...100).contains(before),
                  (0...100).contains(after),
                  after > before
            else { return false }
            let duration = endedAt.timeIntervalSince(session.startedAt)
            return duration > 0 && duration <= maxInferredChargeDuration
        }
        if let endedAt = session.endedAt {
            let duration = endedAt.timeIntervalSince(session.startedAt)
            if duration > maxDefinitiveChargeDuration { return false }
        }
        return true
    }

    /// Feed a new `DeviceState` observation at `now`. Returns true when the
    /// persisted session list changed.
    @discardableResult
    mutating func update(with state: DeviceState, at now: Date) -> Bool {
        let before = sessions
        let receiverConnected = state.receiverConnected
        let activity = ChargeActivity.current(for: state)

        // Receiver disconnect transition: charging cannot be confirmed without
        // the receiver (the dock itself is powered by the receiver), so close
        // an active session at this moment and drop any unconfirmed inference.
        if lastReceiverConnected && !receiverConnected {
            lastReceiverConnected = false
            if let index = activeIndex {
                finishSession(at: index, endedAt: endTimeForActive(now: now), byReconnect: false)
            }
            pendingDock = nil
            restoredActiveSession = false
            return sessions != before
        }
        if receiverConnected {
            lastReceiverConnected = true
        }

        // Only act on fresh device observations. A state whose lastUpdate did
        // not advance is a restored/provisional or UI-only (refreshing/error)
        // change and cannot confirm charging.
        guard let updateDate = state.lastUpdate, updateDate != lastObservedUpdate else {
            return sessions != before
        }
        lastObservedUpdate = updateDate

        if activity == .definitive {
            pendingDock = nil
            handleDefinitive(state: state, now: now)
            restoredActiveSession = false
            return sessions != before
        }

        // Not definitively charging: end any active confirmed session. If the
        // last observation was long ago (system sleep / no data), end at that
        // last observed moment instead of counting the silent gap.
        if let index = activeIndex {
            let endAt = endTimeForActive(now: now)
            let byReconnect = state.mouseConnected && !sessions[index].isDefinitive
            finishSession(at: index, endedAt: endAt, byReconnect: byReconnect)
        }
        restoredActiveSession = false

        if activity == .inferredDock {
            handleInferredDock(state: state, now: now)
        } else {
            handlePendingDockEnd(state: state, activity: activity, now: now)
            if activity == nil {
                fillBatteryAfter(state: state, now: now)
            }
        }
        return sessions != before
    }

    private mutating func handleDefinitive(state: DeviceState, now: Date) {
        if let index = activeIndex {
            let gap = now.timeIntervalSince(sessions[index].lastSeenAt)
            if gap > Self.maxObservationGap {
                // Unobserved gap: close at the last observed moment and start a
                // fresh session so the silent interval is never counted.
                let lastSeen = max(sessions[index].lastSeenAt, sessions[index].startedAt)
                finishSession(at: index, endedAt: lastSeen, byReconnect: false)
                startDefinitiveSession(state: state, now: now)
            } else {
                sessions[index].lastSeenAt = max(sessions[index].lastSeenAt, now)
                sessions[index].isDefinitive = true
            }
            return
        }
        if let lastIndex = sessions.indices.last,
           let endedAt = sessions[lastIndex].endedAt,
           sessions[lastIndex].isDefinitive,
           now.timeIntervalSince(endedAt) <= Self.debounceInterval {
            // Quick blip in a definitive charging signal: continue the session.
            sessions[lastIndex].endedAt = nil
            sessions[lastIndex].batteryAfter = nil
            sessions[lastIndex].endedByReconnect = false
            sessions[lastIndex].lastSeenAt = max(sessions[lastIndex].lastSeenAt, now)
            return
        }
        startDefinitiveSession(state: state, now: now)
    }

    private mutating func startDefinitiveSession(state: DeviceState, now: Date) {
        let beforeBattery: Int?
        if state.hasBatteryReading {
            beforeBattery = state.battery
        } else {
            beforeBattery = state.lastKnownBattery
        }
        let validBefore = beforeBattery.flatMap { (0...100).contains($0) ? $0 : nil }
        appendSession(
            ChargeSession(
                startedAt: now,
                endedAt: nil,
                batteryBefore: validBefore,
                batteryAfter: nil,
                isDefinitive: true,
                lastSeenAt: now
            )
        )
    }

    private mutating func handleInferredDock(state: DeviceState, now: Date) {
        restoredPending = false
        if var pending = pendingDock {
            if let endedAt = pending.endedAt {
                if now.timeIntervalSince(endedAt) <= Self.debounceInterval {
                    // Quick blip back to link-down: continue the same pending interval.
                    pending.endedAt = nil
                    pending.endedByReconnect = false
                    pending.batteryAfter = nil
                    pending.lastSeenAt = max(pending.lastSeenAt, now)
                    pendingDock = pending
                } else {
                    pendingDock = makePendingDock(state: state, now: now)
                }
            } else {
                // An explicit 0x2A link-down event after an earlier idle/sleep
                // blank-card inference marks a new placement (e.g. mouse was
                // idle on the desk and is now put on the dock): restart the
                // interval from that event so the charge duration does not
                // include pre-dock idle time.
                if let explicit = state.wirelessDisconnectedAt,
                   explicit > pending.startedAt,
                   explicit <= now,
                   now.timeIntervalSince(explicit) <= 5 {
                    pending.startedAt = explicit
                    pending.batteryBefore = Self.validBatteryBefore(state)
                    pending.mergeWithLast = false
                }
                pending.lastSeenAt = max(pending.lastSeenAt, now)
                pendingDock = pending
            }
            return
        }
        pendingDock = makePendingDock(state: state, now: now)
    }

    private static func validBatteryBefore(_ state: DeviceState) -> Int? {
        let raw = state.lastKnownBattery ?? state.battery
        return raw.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    private func makePendingDock(state: DeviceState, now: Date) -> ChargePendingInference {
        let before = Self.validBatteryBefore(state)
        let start: Date = {
            if let explicit = state.wirelessDisconnectedAt,
               explicit <= now,
               now.timeIntervalSince(explicit) <= 5 {
                return explicit
            }
            return now
        }()
        let mergeWithLast: Bool = {
            guard let last = sessions.last,
                  !last.isDefinitive,
                  let endedAt = last.endedAt
            else { return false }
            return start.timeIntervalSince(endedAt) <= Self.debounceInterval
        }()
        return ChargePendingInference(
            startedAt: start,
            batteryBefore: before,
            endedAt: nil,
            batteryAfter: nil,
            endedByReconnect: false,
            lastSeenAt: now,
            mergeWithLast: mergeWithLast
        )
    }

    /// The wireless link came back up (or the state stopped looking like a
    /// dock inference). Close the pending interval and wait for the first
    /// valid, non-transient reading to decide whether it was a real charge.
    private mutating func handlePendingDockEnd(state: DeviceState, activity: ChargeActivity?, now: Date) {
        guard var pending = pendingDock else { return }
        if pending.endedAt == nil {
            // A restored pending interval was not observed while the app was
            // closed: end it at the last moment we actually saw it docked
            // instead of counting the unobserved gap up to relaunch time.
            let wasRestored = restoredPending
            pending.endedAt = wasRestored
                ? max(pending.lastSeenAt, pending.startedAt)
                : now
            pending.endedByReconnect = state.mouseConnected
        }
        restoredPending = false
        if let battery = candidateBatteryAfter(state: state, activity: activity, pending: pending, now: now) {
            pending.batteryAfter = battery
            pendingDock = nil
            finalizePendingDock(pending)
        } else {
            pendingDock = pending
        }
    }

    private func candidateBatteryAfter(
        state: DeviceState,
        activity: ChargeActivity?,
        pending: ChargePendingInference,
        now: Date
    ) -> Int? {
        let end = pending.endedAt ?? now
        let value: Int?
        if state.hasBatteryReading, let battery = state.battery, (0...100).contains(battery) {
            value = battery
        } else if activity == .fullStandby, let last = state.lastKnownBattery, (0...100).contains(last) {
            // Reaching 100% while offline is positive evidence for a dock charge.
            value = last
        } else {
            value = nil
        }
        guard let value else { return nil }
        let sinceEnd = now.timeIntervalSince(end)
        let inWakeWindow = sinceEnd >= 0 && sinceEnd <= Self.transientWakeWindow
        let isTransient = pending.endedByReconnect && value == 99 && inWakeWindow
        return isTransient ? nil : value
    }

    /// Only an inferred interval with a real battery gain and a plausible
    /// duration becomes a completed session. Sleep/idle intervals (battery
    /// unchanged or lower), long stale intervals, and intervals with unknown
    /// before/after readings are discarded.
    private mutating func finalizePendingDock(_ pending: ChargePendingInference) {
        guard let endedAt = pending.endedAt, endedAt >= pending.startedAt else { return }
        let duration = endedAt.timeIntervalSince(pending.startedAt)
        guard duration > 0, duration <= Self.maxInferredChargeDuration else { return }
        guard let before = pending.batteryBefore,
              let after = pending.batteryAfter,
              (0...100).contains(before),
              (0...100).contains(after),
              after > before
        else { return }

        if pending.mergeWithLast,
           let lastIndex = sessions.indices.last,
           !sessions[lastIndex].isDefinitive,
           let lastEnd = sessions[lastIndex].endedAt,
           pending.startedAt.timeIntervalSince(lastEnd) <= Self.debounceInterval {
            sessions[lastIndex].endedAt = max(lastEnd, endedAt)
            sessions[lastIndex].batteryAfter = after
            sessions[lastIndex].endedByReconnect = pending.endedByReconnect
            sessions[lastIndex].lastSeenAt = max(sessions[lastIndex].lastSeenAt, endedAt)
            return
        }
        appendSession(
            ChargeSession(
                startedAt: pending.startedAt,
                endedAt: endedAt,
                batteryBefore: before,
                batteryAfter: after,
                isDefinitive: false,
                lastSeenAt: endedAt,
                endedByReconnect: pending.endedByReconnect
            )
        )
    }

    private mutating func fillBatteryAfter(state: DeviceState, now: Date) {
        // Fill batteryAfter for the most recent ended session from the first
        // valid live reading, skipping the transient 99% right after wake.
        if let index = sessions.indices.last,
           let endedAt = sessions[index].endedAt,
           sessions[index].batteryAfter == nil,
           state.hasBatteryReading,
           let battery = state.battery,
           (0...100).contains(battery) {
            let sinceEnd = now.timeIntervalSince(endedAt)
            let inWakeWindow = sinceEnd >= 0 && sinceEnd <= Self.transientWakeWindow
            let isTransient = sessions[index].endedByReconnect && battery == 99 && inWakeWindow
            if !isTransient {
                sessions[index].batteryAfter = battery
            }
        }
    }

    /// Record that an active session was still running at `now` (called when
    /// the app is about to quit). Returns true when anything changed.
    @discardableResult
    mutating func touchActive(at now: Date) -> Bool {
        var changed = false
        if let index = activeIndex {
            let updated = max(sessions[index].lastSeenAt, now)
            if updated != sessions[index].lastSeenAt {
                sessions[index].lastSeenAt = updated
                changed = true
            }
        }
        if var pending = pendingDock, pending.endedAt == nil {
            let updated = max(pending.lastSeenAt, now)
            if updated != pending.lastSeenAt {
                pending.lastSeenAt = updated
                pendingDock = pending
                changed = true
            }
        }
        return changed
    }

    /// Called when the Mac is about to sleep. Any active session is pinned to
    /// this moment so the sleep interval is not counted as charging time, and
    /// an unconfirmed dock inference is dropped (it cannot be observed while
    /// the system is asleep).
    @discardableResult
    mutating func suspendForSystemSleep(at now: Date) -> Bool {
        let hadPending = pendingDock != nil
        pendingDock = nil
        restoredPending = false
        let touched = touchActive(at: now)
        return hadPending || touched
    }

    private var activeIndex: Int? {
        guard let last = sessions.indices.last, sessions[last].endedAt == nil else { return nil }
        return last
    }

    private func endTimeForActive(now: Date) -> Date {
        guard let index = activeIndex else { return now }
        let session = sessions[index]
        if restoredActiveSession {
            return min(now, max(session.lastSeenAt, session.startedAt))
        }
        if now.timeIntervalSince(session.lastSeenAt) > Self.maxObservationGap {
            return max(session.lastSeenAt, session.startedAt)
        }
        return now
    }

    private mutating func appendSession(_ session: ChargeSession) {
        sessions.append(session)
        if sessions.count > Self.maxSessions {
            sessions.removeFirst(sessions.count - Self.maxSessions)
        }
    }

    private mutating func finishSession(at index: Int, endedAt: Date, byReconnect: Bool) {
        let fixedEnd = max(endedAt, sessions[index].startedAt)
        sessions[index].endedAt = fixedEnd
        sessions[index].endedByReconnect = byReconnect
        sessions[index].lastSeenAt = max(sessions[index].lastSeenAt, fixedEnd)
        let duration = fixedEnd.timeIntervalSince(sessions[index].startedAt)
        let maxDuration = sessions[index].isDefinitive
            ? Self.maxDefinitiveChargeDuration
            : Self.maxInferredChargeDuration
        if duration > maxDuration {
            sessions.remove(at: index)
        }
    }
}

// MARK: - Usage & endurance math

enum ChargeMath {
    /// Minimum elapsed time since charge end before an estimate is shown.
    static let minimumUsageForEstimate: TimeInterval = 5 * 60
    /// Beyond this age the extrapolation is too unreliable to display.
    static let maximumUsageForEstimate: TimeInterval = 14 * 24 * 60 * 60
    /// At least this much battery drop is required for an estimate.
    static let minimumDropPercent = 1

    enum InsufficientReason: Equatable {
        case noCompletedCharge
        case noPostChargeBattery
        case noCurrentBattery
        case noDrop
        case tooShort
        case tooLong
    }

    struct Estimate: Equatable {
        let usedSeconds: TimeInterval
        let dropPercent: Int?
        let fullRuntimeSeconds: TimeInterval?
        let reason: InsufficientReason?

        var isAvailable: Bool { fullRuntimeSeconds != nil }
    }

    /// Estimate full-charge endurance from elapsed time and battery drop since
    /// the charge ended. Requires a known post-charge battery, a current
    /// battery, a drop of at least 1%, and at least 5 minutes of usage.
    static func estimate(
        after session: ChargeSession,
        currentBattery: Int?,
        at now: Date
    ) -> Estimate {
        guard let endedAt = session.endedAt else {
            return Estimate(usedSeconds: 0, dropPercent: nil, fullRuntimeSeconds: nil, reason: .noCompletedCharge)
        }
        let used = max(0, now.timeIntervalSince(endedAt))
        let current = currentBattery.flatMap { (0...100).contains($0) ? $0 : nil }
        guard let start = session.batteryAfter, (0...100).contains(start) else {
            return Estimate(usedSeconds: used, dropPercent: nil, fullRuntimeSeconds: nil, reason: .noPostChargeBattery)
        }
        guard let current else {
            return Estimate(usedSeconds: used, dropPercent: nil, fullRuntimeSeconds: nil, reason: .noCurrentBattery)
        }
        let drop = start - current
        guard drop >= minimumDropPercent else {
            return Estimate(usedSeconds: used, dropPercent: drop, fullRuntimeSeconds: nil, reason: .noDrop)
        }
        guard used >= minimumUsageForEstimate else {
            return Estimate(usedSeconds: used, dropPercent: drop, fullRuntimeSeconds: nil, reason: .tooShort)
        }
        guard used <= maximumUsageForEstimate else {
            return Estimate(usedSeconds: used, dropPercent: drop, fullRuntimeSeconds: nil, reason: .tooLong)
        }
        let runtime = used * 100.0 / Double(drop)
        return Estimate(usedSeconds: used, dropPercent: drop, fullRuntimeSeconds: runtime, reason: nil)
    }
}

/// Everything the popover needs to render「充电与续航」and the snapshot JSON to
/// assert on. Built purely from sessions + current battery + clock.
struct ChargeSummary: Equatable {
    enum Phase: Equatable {
        case none
        case charging
        case completed
    }

    let phase: Phase
    let activity: ChargeActivity?
    let session: ChargeSession?
    /// True when the charging phase is an unconfirmed dock inference (pending
    /// battery-increase validation) rather than a confirmed active session.
    let isPendingInference: Bool
    let currentBattery: Int?
    /// Completed phase: seconds elapsed since charging ended.
    let usedSeconds: TimeInterval?
    /// Charging phase: seconds elapsed since charging started.
    let chargingSeconds: TimeInterval?
    /// Completed phase: how long the charge itself lasted.
    let chargeDurationSeconds: TimeInterval?
    /// Completed phase: battery right after charging.
    let startBattery: Int?
    let dropPercent: Int?
    let estimatedFullRuntimeSeconds: TimeInterval?
    let insufficientReason: ChargeMath.InsufficientReason?

    static func make(
        sessions: [ChargeSession],
        activity: ChargeActivity?,
        currentBattery: Int?,
        pendingDock: ChargePendingInference? = nil,
        at now: Date
    ) -> ChargeSummary {
        let validCurrent = currentBattery.flatMap { (0...100).contains($0) ? $0 : nil }
        let active = sessions.last.flatMap { $0.endedAt == nil ? $0 : nil }
        // While the wireless link is down we cannot read the mouse's battery,
        // but the tracker can hold an unconfirmed dock inference. Surface it
        // as a clearly-marked pending charging phase (start time + elapsed)
        // instead of showing the previous charge's "已使用" ticking upward.
        let pendingSession: ChargeSession? = {
            guard active == nil,
                  activity == .inferredDock,
                  let pending = pendingDock,
                  pending.endedAt == nil
            else { return nil }
            return ChargeSession(
                startedAt: pending.startedAt,
                endedAt: nil,
                batteryBefore: pending.batteryBefore,
                batteryAfter: nil,
                isDefinitive: false,
                lastSeenAt: pending.lastSeenAt
            )
        }()
        let shownActive = active ?? pendingSession
        let isPending = active == nil && pendingSession != nil
        // Only definitive charging, an already-tracked active session (e.g.
        // demo fixtures), or an explicit pending dock inference enters the
        // charging phase. Full-battery standby never does.
        let activeActivity: ChargeActivity? = {
            guard let activity else { return nil }
            if activity == .definitive { return activity }
            if shownActive != nil { return activity }
            return nil
        }()
        if let activity = activeActivity {
            let chargingSeconds = shownActive.map { max(0, now.timeIntervalSince($0.startedAt)) }
            return ChargeSummary(
                phase: .charging,
                activity: activity,
                session: shownActive,
                isPendingInference: isPending,
                currentBattery: validCurrent,
                usedSeconds: nil,
                chargingSeconds: chargingSeconds,
                chargeDurationSeconds: nil,
                startBattery: shownActive?.batteryBefore,
                dropPercent: nil,
                estimatedFullRuntimeSeconds: nil,
                insufficientReason: nil
            )
        }
        guard let last = sessions.last(where: { $0.endedAt != nil }),
              let endedAt = last.endedAt else {
            return ChargeSummary(
                phase: .none,
                activity: nil,
                session: nil,
                isPendingInference: false,
                currentBattery: validCurrent,
                usedSeconds: nil,
                chargingSeconds: nil,
                chargeDurationSeconds: nil,
                startBattery: nil,
                dropPercent: nil,
                estimatedFullRuntimeSeconds: nil,
                insufficientReason: .noCompletedCharge
            )
        }
        let used = max(0, now.timeIntervalSince(endedAt))
        let duration = max(0, endedAt.timeIntervalSince(last.startedAt))
        let estimate = ChargeMath.estimate(after: last, currentBattery: validCurrent, at: now)
        return ChargeSummary(
            phase: .completed,
            activity: nil,
            session: last,
            isPendingInference: false,
            currentBattery: validCurrent,
            usedSeconds: used,
            chargingSeconds: nil,
            chargeDurationSeconds: duration,
            startBattery: last.batteryAfter,
            dropPercent: estimate.dropPercent,
            estimatedFullRuntimeSeconds: estimate.fullRuntimeSeconds,
            insufficientReason: estimate.reason
        )
    }
}

// MARK: - Formatting (zh_CN, local timezone)

enum ChargeFormat {
    static let chineseLocale = Locale(identifier: "zh_CN")

    private static func formatter(_ format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = chineseLocale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }

    /// "今天 18:30" / "昨天 18:30" / "12月18日 18:30" / "2025年12月18日 18:30".
    static func relativeDateTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let dayDiff = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        if dayDiff == 0 {
            return "今天 " + formatter("HH:mm", calendar: calendar).string(from: date)
        }
        if dayDiff == 1 {
            return "昨天 " + formatter("HH:mm", calendar: calendar).string(from: date)
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return formatter("M月d日 HH:mm", calendar: calendar).string(from: date)
        }
        return formatter("yyyy年M月d日 HH:mm", calendar: calendar).string(from: date)
    }

    /// Full absolute local date/time used in tooltips.
    static func absoluteDateTime(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("yyyy年M月d日 HH:mm:ss", calendar: calendar).string(from: date)
    }

    /// "HH:mm" in local time.
    static func timeOfDay(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("HH:mm", calendar: calendar).string(from: date)
    }

    /// Human duration rooted at the minute ("5 小时 20 分", "32 分钟", "不足 1 分钟").
    static func duration(_ seconds: TimeInterval) -> String {
        formatDuration(seconds, rounding: false)
    }

    /// Human duration rounded to the nearest minute (used for estimates).
    static func roundedDuration(_ seconds: TimeInterval) -> String {
        formatDuration(seconds, rounding: true)
    }

    private static func formatDuration(_ seconds: TimeInterval, rounding: Bool) -> String {
        let safe = max(0, seconds)
        let totalMinutes = rounding
            ? Int((safe / 60).rounded())
            : Int(safe / 60)
        if totalMinutes < 1 { return "不足 1 分钟" }
        if totalMinutes < 60 { return "\(totalMinutes) 分钟" }
        let totalHours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if totalHours < 24 {
            return minutes == 0 ? "\(totalHours) 小时" : "\(totalHours) 小时 \(minutes) 分"
        }
        let days = totalHours / 24
        let hours = totalHours % 24
        return hours == 0 ? "\(days) 天" : "\(days) 天 \(hours) 小时"
    }

    /// "18:30–18:52，共 22 分钟" (includes dates when crossing midnight).
    static func chargeRange(start: Date, end: Date, calendar: Calendar = .current) -> String {
        let sameDay = calendar.isDate(start, inSameDayAs: end)
        let durationText = duration(max(0, end.timeIntervalSince(start)))
        if sameDay {
            let f = formatter("HH:mm", calendar: calendar)
            return "\(f.string(from: start))–\(f.string(from: end))，共 \(durationText)"
        }
        let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: end)
        let f = formatter(sameYear ? "M月d日 HH:mm" : "yyyy年M月d日 HH:mm", calendar: calendar)
        return "\(f.string(from: start))–\(f.string(from: end))，共 \(durationText)"
    }

    /// "100% → 76%" / "充后 100%" / "当前 76%" / "—".
    static func batteryChangeText(after: Int?, current: Int?) -> String {
        switch (after, current) {
        case let (after?, current?):
            return "\(after)% → \(current)%"
        case let (after?, nil):
            return "充后 \(after)%"
        case let (nil, current?):
            return "当前 \(current)%"
        case (nil, nil):
            return "—"
        }
    }

    /// Display for the「电量变化」row. When there is no post-charge drop yet
    /// (or no live current reading), show the charge itself (before → after)
    /// instead of a confusing "55% → 55%"; once the battery has dropped, show
    /// the usage change (after → current) like before.
    static func batteryChangeDisplay(before: Int?, after: Int?, current: Int?) -> String {
        if let before, let after, after > before {
            if let current, current != after {
                return "\(after)% → \(current)%"
            }
            return "\(before)% → \(after)%"
        }
        if let after, let current, after == current {
            return "充后 \(after)%"
        }
        return batteryChangeText(after: after, current: current)
    }

    /// "15% → 55%（+40%），平均约 100%/小时" for a completed charge with valid
    /// before/after readings and a positive duration.
    static func chargeSpeedText(before: Int?, after: Int?, duration: TimeInterval) -> String? {
        guard let before, let after, after > before, duration > 0, duration.isFinite else { return nil }
        let perHour = Double(after - before) * 3600 / duration
        let rateText = perHour >= 10
            ? "\(Int(perHour.rounded()))%/小时"
            : String(format: "%.1f%%/小时", perHour)
        return "\(before)% → \(after)%（+\(after - before)%），平均约 \(rateText)"
    }

    /// "约 22 小时 10 分（估算）" or "数据不足".
    static func estimateText(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds > 0 else { return "数据不足" }
        return "约 \(roundedDuration(seconds))（估算）"
    }

    /// Explanation shown in the tooltip when there is not enough data.
    static func insufficientEstimateHelp(_ reason: ChargeMath.InsufficientReason?) -> String {
        switch reason {
        case .noCompletedCharge:
            return "还没有已完成的充电记录"
        case .noPostChargeBattery:
            return "缺少充电结束后的电量读数，无法估算续航"
        case .noCurrentBattery:
            return "当前没有可用的实时电量读数，无法估算续航"
        case .noDrop:
            return "电量尚未下降至少 1%，暂时无法估算续航"
        case .tooShort:
            return "已使用不足 5 分钟，暂时无法估算续航"
        case .tooLong:
            return "距上次充电已超过 14 天，数据过旧无法估算"
        case nil:
            return "数据不足"
        }
    }
}

// MARK: - Persistence

/// Persists the charge-session list (active + recent history) as JSON in
/// `UserDefaults` (same app suite as `BatteryHistoryStore`).
struct ChargeHistoryStore {
    static let defaultSuiteName = "dev.scyroxbattery.menubar"
    static let sessionsKey = "chargeSessions"
    static let pendingInferenceKey = "chargePendingInference"

    private let defaults: UserDefaults
    private let now: () -> Date

    init(defaults: UserDefaults? = nil, now: @escaping () -> Date = Date.init) {
        if let defaults {
            self.defaults = defaults
        } else if Bundle.main.bundleIdentifier == Self.defaultSuiteName {
            self.defaults = .standard
        } else {
            self.defaults = UserDefaults(suiteName: Self.defaultSuiteName) ?? .standard
        }
        self.now = now
    }

    func load() -> [ChargeSession] {
        guard let data = defaults.data(forKey: Self.sessionsKey),
              let decoded = try? JSONDecoder().decode([ChargeSession].self, from: data)
        else { return [] }
        return ChargeTracker.sanitize(decoded)
    }

    func save(_ sessions: [ChargeSession]) {
        let sanitized = ChargeTracker.sanitize(sessions)
        guard let data = try? JSONEncoder().encode(sanitized) else { return }
        defaults.set(data, forKey: Self.sessionsKey)
    }

    /// Load the persisted unconfirmed dock inference (if any). It is validated
    /// against the current clock so stale intervals cannot resurface.
    func loadPending() -> ChargePendingInference? {
        guard let data = defaults.data(forKey: Self.pendingInferenceKey),
              let decoded = try? JSONDecoder().decode(ChargePendingInference.self, from: data)
        else { return nil }
        guard let sanitized = ChargeTracker.sanitizePending(decoded, now: now()) else {
            defaults.removeObject(forKey: Self.pendingInferenceKey)
            return nil
        }
        return sanitized
    }

    /// Persist (or clear, when nil) the unconfirmed dock inference.
    func savePending(_ pending: ChargePendingInference?) {
        guard let pending,
              let sanitized = ChargeTracker.sanitizePending(pending, now: now()),
              let data = try? JSONEncoder().encode(sanitized)
        else {
            defaults.removeObject(forKey: Self.pendingInferenceKey)
            return
        }
        defaults.set(data, forKey: Self.pendingInferenceKey)
    }

    func clear() {
        defaults.removeObject(forKey: Self.sessionsKey)
        defaults.removeObject(forKey: Self.pendingInferenceKey)
    }
}
