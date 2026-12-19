import Foundation

struct DeviceState: Equatable {
    /// The receiver's vendor HID interface is open.
    var receiverConnected = false
    var receiverPID: Int? = nil
    var receiverSerial: String? = nil

    /// The mouse is connected to the receiver (either wirelessly or wired).
    var mouseConnected = false
    var battery: Int? = nil
    var charging = false
    var usbPower = false

    var mouseVID: Int? = nil
    var mousePID: Int? = nil
    var mouseSerial: String? = nil

    var lastUpdate: Date? = nil
    var lastError: String? = nil
    var isRefreshing = false

    var hasBatteryReading: Bool {
        receiverConnected && mouseConnected && battery != nil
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
