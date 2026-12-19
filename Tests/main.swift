import Foundation

func pkt(cmd: UInt8, payload: [UInt8], byte62: UInt8 = 0) -> [UInt8] {
    var p = [UInt8](repeating: 0, count: 64)
    p[0] = 8; p[1] = cmd; p[3] = UInt8(payload.count)
    for (i, b) in payload.enumerated() { p[4+i] = b }
    p[62] = byte62
    p[63] = p[0..<63].reduce(0, &+)
    return p
}

func hexPkt(_ hex: String) -> [UInt8] {
    let bytes = hex.split(separator: " ").map { UInt8($0, radix: 16)! }
    precondition(bytes.count == 64)
    return bytes
}

func fixChecksum(_ packet: [UInt8]) -> [UInt8] {
    var p = packet
    p[63] = p[0..<63].reduce(0, &+)
    return p
}

var failures = 0
func check(_ cond: Bool, _ msg: String) { print(cond ? "PASS" : "FAIL", msg); if !cond { failures += 1 } }

// Real captured card response, mouse wireless and not charging (16:08 capture, 45%).
let real = hexPkt("08 2E 00 00 2D 00 01 18 00 18 00 0A 5A 39 09 00 41 41 32 36 31 31 30 32 31 37 31 39 33 55 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 42")
if case .card(let info)? = ProtocolParser.parse(real) {
    check(info.battery == 45, "real card battery == 45")
    check(info.connected, "real card connected")
    check(!info.charging && !info.usbPower, "real card not charging")
    check(info.mouseVID == 0x395A, "real card mouse VID 0x395A")
    check(info.mousePID == 9, "real card mouse PID 9")
    check(info.serial == "AA26110217193", "real card serial")
} else { check(false, "real card parsed") }

// Real captured card response while the mouse was charging on the receiver dock
// (16:42 capture; receiver replies with the all-zero "no RF link" card).
let dockedCard = hexPkt("08 2E 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 36")
if case .card(let info)? = ProtocolParser.parse(dockedCard) {
    check(info.battery == 0 && !info.connected, "docked blank card has no mouse link")
    check(!info.charging && !info.usbPower, "docked blank card has no charging bit")
    check(info.serial.isEmpty && info.mouseVID == 0 && info.mousePID == 0, "docked blank card has no identity")
} else { check(false, "docked blank card parsed") }

// Real captured card response right after lifting the mouse off the dock (55%).
let real55 = hexPkt("08 2E 00 00 37 00 01 18 00 18 00 0A 5A 39 09 00 41 41 32 36 31 31 30 32 31 37 31 39 33 55 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 4C")
if case .card(let info)? = ProtocolParser.parse(real55) {
    check(info.battery == 55, "real 55% card battery")
    check(info.connected, "real 55% card connected")
    check(!info.charging && !info.usbPower, "real 55% card: wireless battery, no USB charging bit")
    check(info.serial == "AA26110217193", "real 55% card serial")
} else { check(false, "real 55% card parsed") }

// S-center charging semantics (app.js rt()): usbPower = charging = byte[5] === 1.
// Build the charging variant from the real captured card by setting byte[5] = 1.
var chargingCard = real55
chargingCard[5] = 1
chargingCard = fixChecksum(chargingCard)
if case .card(let info)? = ProtocolParser.parse(chargingCard) {
    check(info.battery == 55 && info.connected, "charging card keeps battery/connected")
    check(info.charging && info.usbPower, "card byte[5] == 1 means USB power / charging (matches S-center)")
} else { check(false, "charging card parsed") }

// S-center uses strict equality (=== 1), so a different byte[5] value is not "charging".
var otherByte5 = real55
otherByte5[5] = 2
otherByte5 = fixChecksum(otherByte5)
if case .card(let info)? = ProtocolParser.parse(otherByte5) {
    check(!info.charging && !info.usbPower, "card byte[5] == 2 is not charging (strict === 1)")
} else { check(false, "byte[5] == 2 card parsed") }

if case .battery(let b)? = ProtocolParser.parse(pkt(cmd: 14, payload: [76])) { check(b == 76, "battery notification 76") } else { check(false, "battery notification parsed") }
if case .battery? = ProtocolParser.parse(pkt(cmd: 14, payload: [150])) { check(false, "invalid battery 150 rejected") } else { check(true, "invalid battery 150 rejected") }

// Real captured battery notifications while charging on the dock / undocking:
// 0x0E byte[4] = 0x37 (55%) and the transient 0x63 (99) first value reported on wake.
let realBattery55 = hexPkt("08 0E 00 01 37 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 4E")
if case .battery(let b)? = ProtocolParser.parse(realBattery55) { check(b == 55, "real battery notification 55%") } else { check(false, "real battery notification parsed") }
let realBattery999 = hexPkt("08 0E 00 01 63 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 7A")
if case .battery(let b)? = ProtocolParser.parse(realBattery999) { check(b == 99, "transient wake battery notification 99% parses") } else { check(false, "transient wake battery notification parsed") }

if case .power(let u, let c)? = ProtocolParser.parse(pkt(cmd: 32, payload: [1])) { check(u && c, "power notification on") } else { check(false, "power notification parsed") }
if case .power(let u, _)? = ProtocolParser.parse(pkt(cmd: 32, payload: [0])) { check(!u, "power notification off") } else { check(false, "power notification off parsed") }
if case .power(let u, let c)? = ProtocolParser.parse(pkt(cmd: 32, payload: [2])) { check(!u && !c, "power notification byte[4] == 2 is off (strict === 1)") } else { check(false, "power notification byte 2 parsed") }

// Real captured wireless notifications at the dock transitions (0x2A byte[4] 1 -> 0).
let realWirelessOn = hexPkt("08 2A 00 01 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 34")
let realWirelessOff = hexPkt("08 2A 00 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 33")
if case .wireless(let w)? = ProtocolParser.parse(realWirelessOn) { check(w, "real wireless notification connected on undock") } else { check(false, "real wireless on parsed") }
if case .wireless(let w)? = ProtocolParser.parse(realWirelessOff) { check(!w, "real wireless notification disconnected on dock") } else { check(false, "real wireless off parsed") }

if case .wireless(let w)? = ProtocolParser.parse(pkt(cmd: 42, payload: [0])) { check(!w, "wireless notification disconnected") } else { check(false, "wireless notification parsed") }
if case .wireless(let w)? = ProtocolParser.parse(pkt(cmd: 42, payload: [1])) { check(w, "wireless notification connected") } else { check(false, "wireless connected parsed") }
if case .wireless? = ProtocolParser.parse(pkt(cmd: 42, payload: [1], byte62: 1)) { check(false, "wireless rejected when status != 0") } else { check(true, "wireless rejected when status != 0") }
var bad = real; bad[63] ^= 0xFF
check(ProtocolParser.parse(bad) == nil, "bad checksum rejected")
var rejected = real; rejected[62] = 1; rejected[63] = rejected[0..<63].reduce(0, &+)
check(ProtocolParser.parse(rejected) == nil, "card with status != 0 rejected")
let req = Protocol.cardInfoRequest()
check(Protocol.isValid(req) && req[1] == 46 && req[63] == 0x36, "card request packet matches protocol")
print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
