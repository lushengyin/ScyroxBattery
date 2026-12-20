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

/// Pure state machine that turns `DeviceState` observations into persisted
/// charge sessions.
struct ChargeTracker {
    /// A charging signal briefly disappearing and coming back within this
    /// window (quick dock/undock blip, wireless notification jitter, HID
    /// reopen during wake) is treated as the same session.
    static let debounceInterval: TimeInterval = 5
    /// Window after a reconnect in which a 99% reading is treated as the
    /// mouse's transient 0x63 wake value.
    static let transientWakeWindow: TimeInterval = 0.5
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

    init(sessions: [ChargeSession] = []) {
        let sanitized = Self.sanitize(sessions)
        self.sessions = sanitized
        if let last = sanitized.last, last.endedAt == nil {
            restoredActiveSession = true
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

    /// Normalize loaded/persisted sessions: clamp invalid battery values, fix
    /// reversed intervals, ensure only the newest session can be open, cap the
    /// history length.
    static func sanitize(_ raw: [ChargeSession]) -> [ChargeSession] {
        var result = raw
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
        if result.count > maxSessions {
            result.removeFirst(result.count - maxSessions)
        }
        return result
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
        // an active session at this moment.
        if lastReceiverConnected && !receiverConnected {
            lastReceiverConnected = false
            if let index = activeIndex {
                finishSession(at: index, endedAt: now, byReconnect: false)
            }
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

        if let activity {
            if let index = activeIndex {
                sessions[index].lastSeenAt = max(sessions[index].lastSeenAt, now)
                if activity == .definitive {
                    sessions[index].isDefinitive = true
                }
            } else if let lastIndex = sessions.indices.last,
                      let endedAt = sessions[lastIndex].endedAt,
                      now.timeIntervalSince(endedAt) <= Self.debounceInterval {
                // Quick re-dock / blip: continue the session we just ended.
                sessions[lastIndex].endedAt = nil
                sessions[lastIndex].batteryAfter = nil
                sessions[lastIndex].endedByReconnect = false
                sessions[lastIndex].lastSeenAt = max(sessions[lastIndex].lastSeenAt, now)
                if activity == .definitive {
                    sessions[lastIndex].isDefinitive = true
                }
            } else {
                let beforeBattery: Int?
                if state.hasBatteryReading {
                    beforeBattery = state.battery
                } else {
                    beforeBattery = state.lastKnownBattery
                }
                let validBefore = beforeBattery.flatMap { (0...100).contains($0) ? $0 : nil }
                sessions.append(
                    ChargeSession(
                        startedAt: now,
                        endedAt: nil,
                        batteryBefore: validBefore,
                        batteryAfter: nil,
                        isDefinitive: activity == .definitive,
                        lastSeenAt: now
                    )
                )
                if sessions.count > Self.maxSessions {
                    sessions.removeFirst(sessions.count - Self.maxSessions)
                }
            }
            restoredActiveSession = false
            return sessions != before
        }

        // Not charging. Ignore intermediate states while restoring persisted
        // data (lastUpdate == nil) so a relaunch does not close a live session.
        guard state.lastUpdate != nil else {
            return sessions != before
        }

        if let index = activeIndex {
            let endAt: Date
            if restoredActiveSession {
                endAt = min(now, max(sessions[index].lastSeenAt, sessions[index].startedAt))
            } else {
                endAt = now
            }
            // A reconnect end only applies to inferred dock sessions: the mouse
            // was offline on the dock and just came back online. A definitive
            // charging session that simply stops while the mouse stays linked
            // is not a wake/reconnect.
            let byReconnect = state.mouseConnected && !sessions[index].isDefinitive
            finishSession(at: index, endedAt: endAt, byReconnect: byReconnect)
        }
        restoredActiveSession = false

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
        return sessions != before
    }

    /// Record that an active session was still running at `now` (called when
    /// the app is about to quit). Returns true when anything changed.
    @discardableResult
    mutating func touchActive(at now: Date) -> Bool {
        guard let index = activeIndex else { return false }
        let updated = max(sessions[index].lastSeenAt, now)
        guard updated != sessions[index].lastSeenAt else { return false }
        sessions[index].lastSeenAt = updated
        return true
    }

    private var activeIndex: Int? {
        guard let last = sessions.indices.last, sessions[last].endedAt == nil else { return nil }
        return last
    }

    private mutating func finishSession(at index: Int, endedAt: Date, byReconnect: Bool) {
        let fixedEnd = max(endedAt, sessions[index].startedAt)
        sessions[index].endedAt = fixedEnd
        sessions[index].endedByReconnect = byReconnect
        sessions[index].lastSeenAt = max(sessions[index].lastSeenAt, fixedEnd)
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
        at now: Date
    ) -> ChargeSummary {
        let validCurrent = currentBattery.flatMap { (0...100).contains($0) ? $0 : nil }
        if let activity {
            let active = sessions.last.flatMap { $0.endedAt == nil ? $0 : nil }
            let chargingSeconds = active.map { max(0, now.timeIntervalSince($0.startedAt)) }
            return ChargeSummary(
                phase: .charging,
                activity: activity,
                session: active,
                currentBattery: validCurrent,
                usedSeconds: nil,
                chargingSeconds: chargingSeconds,
                chargeDurationSeconds: nil,
                startBattery: active?.batteryBefore,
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

    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        if let defaults {
            self.defaults = defaults
        } else if Bundle.main.bundleIdentifier == Self.defaultSuiteName {
            self.defaults = .standard
        } else {
            self.defaults = UserDefaults(suiteName: Self.defaultSuiteName) ?? .standard
        }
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

    func clear() {
        defaults.removeObject(forKey: Self.sessionsKey)
    }
}
