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
    /// dock-charging state; cleared when the receiver session ends.
    var lastKnownBattery: Int? = nil
    /// Heuristic latch for "mouse is probably charging on the receiver dock":
    /// the receiver is up, the mouse's wireless link is down, and the last
    /// known battery was below 100. The mouse turns off its 2.4G radio while
    /// docked, so no real charging field exists in that state.
    var inferredDockCharging = false

    var mouseVID: Int? = nil
    var mousePID: Int? = nil
    var mouseSerial: String? = nil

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

    /// Percentage shown in the UI: the live reading when online, otherwise the
    /// last known reading while the inferred dock-charging guess is active.
    var displayBattery: Int? {
        if hasBatteryReading { return battery }
        if hasInferredDockCharging { return lastKnownBattery }
        return nil
    }

    /// The displayed percentage is a stale last-known value, not a live reading.
    var isShowingLastKnownBattery: Bool {
        !hasBatteryReading && hasInferredDockCharging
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
            if (0...100).contains(info.battery) {
                battery = info.battery
                lastKnownBattery = info.battery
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
            lastUpdate = Date()
        } else {
            clearMouseLink()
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

    /// Drop all per-session mouse/receiver state, including the last known
    /// battery and inferred charging flag. Callers may set receiver identity
    /// and error fields afterwards.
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
        inferredDockCharging = false
        isRefreshing = false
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
