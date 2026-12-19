import Foundation

/// Wire protocol used by the SCYROX S-center web app (WebHID) for V12L Ultra
/// and sibling models. A packet is always 64 bytes:
///
///   [0]      report ID (always 8)
///   [1]      command / opcode
///   [2]      index
///   [3]      payload length
///   [4..61]  payload (up to 58 bytes)
///   [62]     device status on responses (0 = OK)
///   [63]     checksum = sum(bytes[0..<63]) & 0xFF
///
/// Over WebHID the 64-byte packet is split as `reportId = 8` + 63 bytes of
/// data. On macOS IOKit's input report buffer includes byte 0 (the report ID)
/// and `IOHIDDeviceSetReport` also expects the full packet including byte 0,
/// so the same 64-byte layout is used everywhere in this app.
enum Protocol {
    static let reportID: UInt8 = 8
    static let packetSize = 64
    static let commandCardInfo: UInt8 = 46

    static let notifyBattery: UInt8 = 14
    static let notifyPower: UInt8 = 32
    static let notifyWireless: UInt8 = 42

    static func checksum(_ packet: [UInt8]) -> UInt8 {
        var sum: UInt8 = 0
        for i in 0..<min(63, packet.count) {
            sum = sum &+ packet[i]
        }
        return sum
    }

    static func makePacket(_ command: UInt8, index: UInt8 = 0, payload: [UInt8] = []) -> [UInt8] {
        var packet = [UInt8](repeating: 0, count: packetSize)
        packet[0] = reportID
        packet[1] = command
        packet[2] = index
        let count = min(payload.count, 58)
        packet[3] = UInt8(count)
        for i in 0..<count {
            packet[4 + i] = payload[i]
        }
        packet[63] = checksum(packet)
        return packet
    }

    static func cardInfoRequest() -> [UInt8] {
        makePacket(commandCardInfo)
    }

    static func isValid(_ packet: [UInt8]) -> Bool {
        guard packet.count == packetSize else { return false }
        guard packet[0] == reportID else { return false }
        return packet[63] == checksum(packet)
    }

    static func u16le(_ packet: [UInt8], _ offset: Int) -> Int {
        guard offset + 1 < packet.count else { return 0 }
        return Int(packet[offset]) | (Int(packet[offset + 1]) << 8)
    }

    static func hexString(_ packet: [UInt8]) -> String {
        packet.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

/// Parsed reply to command 46 ("device card"). Field offsets mirror `rt()` in
/// the S-center web app (https://gaming.scyrox.net/app.js):
///
///     battery: e[4], usbPower: e[5] === 1, charging: e[5] === 1, connected: e[6] === 1
///
/// `usbPower` / `charging` are reported by the mouse over its 2.4G link and
/// are only meaningful while `connected` is true. When the V12L Ultra sits on
/// the receiver's charging dock, the mouse drops its wireless link (0x2A with
/// payload 0) and the receiver answers command 46 with an all-zero card, so the
/// docked charging state is not observable over HID (the official S-center
/// behaves the same way). See README「底座充电（实测）」.
struct CardInfo: Equatable {
    let battery: Int
    let usbPower: Bool
    let charging: Bool
    let connected: Bool
    let mouseVID: Int
    let mousePID: Int
    let serial: String

    init?(packet: [UInt8]) {
        guard Protocol.isValid(packet) else { return nil }
        guard packet[1] == Protocol.commandCardInfo, packet[62] == 0 else { return nil }
        battery = Int(packet[4])
        usbPower = packet[5] == 1
        charging = packet[5] == 1
        connected = packet[6] == 1
        mouseVID = Protocol.u16le(packet, 12)
        mousePID = Protocol.u16le(packet, 14)
        let rawSerial = packet[16..<29].filter { $0 >= 0x20 && $0 <= 0x7E }
        serial = String(bytes: rawSerial, encoding: .ascii) ?? ""
    }
}

enum ReceiverReport {
    case card(CardInfo)
    case battery(Int)
    case power(usbPower: Bool, charging: Bool)
    case wireless(connected: Bool)
}

enum ProtocolParser {
    /// Parse a validated 64-byte report (including report ID at index 0).
    static func parse(_ packet: [UInt8]) -> ReceiverReport? {
        guard Protocol.isValid(packet) else { return nil }
        switch packet[1] {
        case Protocol.commandCardInfo:
            guard let info = CardInfo(packet: packet) else { return nil }
            return .card(info)
        case Protocol.notifyBattery:
            let value = Int(packet[4])
            guard (0...100).contains(value) else { return nil }
            return .battery(value)
        case Protocol.notifyPower:
            // S-center app.js: r[1] === 32 -> usbPower = charging = (r[4] === 1).
            // Strict equality: only 1 means "USB power present / charging".
            let on = packet[4] == 1
            return .power(usbPower: on, charging: on)
        case Protocol.notifyWireless:
            guard packet[62] == 0, packet[4] == 0 || packet[4] == 1 else { return nil }
            return .wireless(connected: packet[4] == 1)
        default:
            return nil
        }
    }
}
