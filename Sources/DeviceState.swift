import Foundation

struct DeviceState: Equatable {
    /// The receiver's vendor HID interface is open.
    var receiverConnected = false
    var receiverPID: Int? = nil
    var receiverSerial: String? = nil

    /// The mouse is connected to the receiver (either wirelessly or wired).
    var mouseConnected = false
    /// Live battery percentage, only meaningful while `mouseConnected` is true.
    var battery: Int? = nil
    /// Definitive charging state reported by the mouse (card byte[5] == 1 or
    /// notification 0x20 byte[4] == 1).
    var charging = false
    var usbPower = false

    /// Last valid battery percentage observed while the mouse was online.
    /// Kept across a wireless link drop so the UI can show a guessed
    /// dock-charging state; persisted to `UserDefaults` by `HIDController` so
    /// a relaunch while the mouse is already docked still has a last reading.
    var lastKnownBattery: Int? = nil
    /// When `lastKnownBattery` was read from the device (or restored from the
    /// persisted history). Used for the staleness policy and shown in the UI.
    var lastKnownBatteryAt: Date? = nil
    /// Heuristic latch for "mouse is probably charging on the receiver dock":
    /// the receiver is up, the mouse's wireless link is down, and the last
    /// known battery was below 100. The mouse turns off its 2.4G radio while
    /// docked, so no real charging field exists in that state.
    var inferredDockCharging = false

    var mouseVID: Int? = nil
    var mousePID: Int? = nil
    var mouseSerial: String? = nil

    /// When the receiver explicitly notified that the mouse's wireless link
    /// went down (0x2A byte[4] == 0). Unlike a blank card reply after idle,
    /// this is an event at the transition moment and gives an accurate start
    /// timestamp for a dock-charging inference.
    var wirelessDisconnectedAt: Date? = nil

    var lastUpdate: Date? = nil
    var lastError: String? = nil
    var isRefreshing = false

    var hasBatteryReading: Bool {
        receiverConnected && mouseConnected && battery != nil
    }

    /// True while the inferred dock-charging guess should be displayed.
    /// Always requires a valid last-known battery in 0...99 and never
    /// overrides a definitive charging signal.
    var hasInferredDockCharging: Bool {
        receiverConnected
            && !mouseConnected
            && !charging
            && inferredDockCharging
            && (lastKnownBattery.map { (0...99).contains($0) } ?? false)
    }

    /// Receiver online, mouse offline, and the last known battery is 100%:
    /// there is nothing left to charge, so the inference below is deliberately
    /// suppressed, but the last reading is still shown quietly as "上次 100%"
    /// instead of dropping to "鼠标未连接 / —".
    var hasLastKnownFullBattery: Bool {
        receiverConnected
            && !mouseConnected
            && !charging
            && !hasInferredDockCharging
            && lastKnownBattery == 100
    }

    /// True when a stale last-known reading (inferred dock charging or the
    /// full-battery standby state) should be displayed.
    var showsLastKnownBattery: Bool {
        hasInferredDockCharging || hasLastKnownFullBattery
    }

    /// Percentage shown in the UI: the live reading when online, otherwise the
    /// last known reading while an inferred/standby state is active.
    var displayBattery: Int? {
        if hasBatteryReading { return battery }
        if showsLastKnownBattery { return lastKnownBattery }
        return nil
    }

    /// The displayed percentage is a stale last-known value, not a live reading.
    var isShowingLastKnownBattery: Bool {
        !hasBatteryReading && showsLastKnownBattery
    }

    /// Definitive charging from the mouse, independent of the inference.
    var isDefinitiveCharging: Bool {
        receiverConnected && charging
    }
}

// MARK: - State transitions

extension DeviceState {
    /// Apply a parsed command-46 card response.
    mutating func applyCard(_ info: CardInfo) {
        if info.connected {
            mouseConnected = true
            inferredDockCharging = false
            wirelessDisconnectedAt = nil
            if (0...100).contains(info.battery) {
                battery = info.battery
                lastKnownBattery = info.battery
                lastKnownBatteryAt = Date()
            } else {
                battery = nil
            }
            charging = info.charging
            usbPower = info.usbPower
            if info.mouseVID != 0 || info.mousePID != 0 {
                mouseVID = info.mouseVID
                mousePID = info.mousePID
            } else {
                mouseVID = nil
                mousePID = nil
            }
            mouseSerial = info.serial.isEmpty ? nil : info.serial
        } else {
            clearMouseLink()
        }
        lastUpdate = Date()
        lastError = nil
    }

    /// Apply a parsed battery notification (command 0x0E).
    mutating func applyBatteryNotification(_ value: Int) {
        guard (0...100).contains(value) else { return }
        battery = value
        lastKnownBattery = value
        lastKnownBatteryAt = Date()
        if !mouseConnected && !charging && inferredDockCharging {
            inferredDockCharging = (0...99).contains(value)
        }
        lastUpdate = Date()
        lastError = nil
    }

    /// Apply a parsed USB-power / charging notification (command 0x20).
    /// A real charging signal always clears the dock-charging guess.
    mutating func applyPowerNotification(usbPower: Bool, charging: Bool) {
        self.usbPower = usbPower
        self.charging = charging
        if charging || usbPower {
            inferredDockCharging = false
        }
        lastUpdate = Date()
    }

    /// Apply a parsed wireless-link notification (command 0x2A).
    mutating func applyWirelessNotification(connected: Bool) {
        if connected {
            mouseConnected = true
            inferredDockCharging = false
            wirelessDisconnectedAt = nil
            lastUpdate = Date()
        } else {
            clearMouseLink()
            wirelessDisconnectedAt = Date()
            lastUpdate = Date()
        }
    }

    /// The wireless link is down (command 0x2A byte[4] == 0, a blank card, or
    /// another missing-link reply). Clear live fields and recompute the
    /// dock-charging guess from the last known battery.
    mutating func clearMouseLink() {
        mouseConnected = false
        battery = nil
        charging = false
        usbPower = false
        mouseVID = nil
        mousePID = nil
        mouseSerial = nil
        let canInfer = lastKnownBattery.map { (0...99).contains($0) } ?? false
        inferredDockCharging = receiverConnected && canInfer
    }

    /// Restore the persisted last-known battery reading (read on a previous
    /// launch). Recomputes the dock-charging guess from the restored value so
    /// an app relaunched while the mouse is already on the dock still shows
    /// the inferred state.
    mutating func restoreLastKnownBattery(_ value: Int, at readAt: Date) {
        guard (0...100).contains(value) else { return }
        lastKnownBattery = value
        lastKnownBatteryAt = readAt
        if receiverConnected && !mouseConnected {
            inferredDockCharging = (0...99).contains(value)
        }
    }

    /// Drop all per-session mouse/receiver state, including the last known
    /// battery and inferred charging flag. Callers may set receiver identity
    /// and error fields afterwards. The persisted history in `UserDefaults`
    /// is intentionally not touched here.
    mutating func resetReceiverSession() {
        receiverConnected = false
        mouseConnected = false
        battery = nil
        charging = false
        usbPower = false
        mouseVID = nil
        mousePID = nil
        mouseSerial = nil
        lastKnownBattery = nil
        wirelessDisconnectedAt = nil
        lastKnownBatteryAt = nil
        inferredDockCharging = false
        isRefreshing = false
    }
}

// MARK: - Persisted last-known battery history

/// Stores the last valid battery reading (0...100) and the time it was read in
/// `UserDefaults` so the inferred dock-charging state survives app restarts.
/// A reading older than `maxAge` (24 hours) is ignored on load: a day-old
/// percentage should not be presented as a meaningful "上次电量".
struct BatteryHistoryStore {
    static let defaultSuiteName = "dev.scyroxbattery.menubar"
    static let lastKnownBatteryKey = "lastKnownBattery"
    static let lastKnownBatteryAtKey = "lastKnownBatteryAt"
    /// Readings older than this are ignored on load.
    static let maxAge: TimeInterval = 24 * 60 * 60

    struct Snapshot: Equatable {
        let battery: Int
        let readAt: Date
    }

    private let defaults: UserDefaults
    private let now: () -> Date

    init(
        defaults: UserDefaults? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        if let defaults {
            self.defaults = defaults
        } else if Bundle.main.bundleIdentifier == Self.defaultSuiteName {
            // The app's standard defaults already live in the bundle-id domain
            // (dev.scyroxbattery.menubar); passing that id as a suite name is
            // rejected by Foundation with a warning.
            self.defaults = .standard
        } else {
            self.defaults = UserDefaults(suiteName: Self.defaultSuiteName) ?? .standard
        }
        self.now = now
    }

    /// Load the persisted reading, ignoring invalid values and stale entries
    /// older than `maxAge`.
    func load() -> Snapshot? {
        guard let battery = defaults.object(forKey: Self.lastKnownBatteryKey) as? Int,
              (0...100).contains(battery),
              let readAt = defaults.object(forKey: Self.lastKnownBatteryAtKey) as? Date
        else { return nil }
        guard now().timeIntervalSince(readAt) <= Self.maxAge else { return nil }
        return Snapshot(battery: battery, readAt: readAt)
    }

    /// Persist a validated battery reading. Invalid values are ignored.
    func save(battery: Int, at readAt: Date = Date()) {
        guard (0...100).contains(battery) else { return }
        defaults.set(battery, forKey: Self.lastKnownBatteryKey)
        defaults.set(readAt, forKey: Self.lastKnownBatteryAtKey)
    }

    func clear() {
        defaults.removeObject(forKey: Self.lastKnownBatteryKey)
        defaults.removeObject(forKey: Self.lastKnownBatteryAtKey)
    }
}

enum BatteryIcon {
    static func symbolName(percent: Int?, connected: Bool) -> String {
        guard connected, let p = percent else { return "battery.0" }
        switch p {
        case 88...: return "battery.100"
        case 63...: return "battery.75"
        case 38...: return "battery.50"
        case 13...: return "battery.25"
        default: return "battery.0"
        }
    }
}
