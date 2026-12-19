import Foundation

func pkt(cmd: UInt8, payload: [UInt8], byte62: UInt8 = 0) -> [UInt8] {
    var p = [UInt8](repeating: 0, count: 64)
    p[0] = 8; p[1] = cmd; p[3] = UInt8(payload.count)
    for (i, b) in payload.enumerated() { p[4+i] = b }
    p[62] = byte62
    p[63] = p[0..<63].reduce(0, &+)
    return p
}
var failures = 0
func check(_ cond: Bool, _ msg: String) { print(cond ? "PASS" : "FAIL", msg); if !cond { failures += 1 } }

// Real captured card response
let hex = "08 2E 00 00 2D 00 01 18 00 18 00 0A 5A 39 09 00 41 41 32 36 31 31 30 32 31 37 31 39 33 55 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 42"
let real = hex.split(separator: " ").map { UInt8($0, radix: 16)! }
if case .card(let info)? = ProtocolParser.parse(real) {
    check(info.battery == 45, "real card battery == 45")
    check(info.connected, "real card connected")
    check(!info.charging && !info.usbPower, "real card not charging")
    check(info.mouseVID == 0x395A, "real card mouse VID 0x395A")
    check(info.mousePID == 9, "real card mouse PID 9")
    check(info.serial == "AA26110217193", "real card serial")
} else { check(false, "real card parsed") }

if case .battery(let b)? = ProtocolParser.parse(pkt(cmd: 14, payload: [76])) { check(b == 76, "battery notification 76") } else { check(false, "battery notification parsed") }
if case .battery? = ProtocolParser.parse(pkt(cmd: 14, payload: [150])) { check(false, "invalid battery 150 rejected") } else { check(true, "invalid battery 150 rejected") }
if case .power(let u, let c)? = ProtocolParser.parse(pkt(cmd: 32, payload: [1])) { check(u && c, "power notification on") } else { check(false, "power notification parsed") }
if case .power(let u, _)? = ProtocolParser.parse(pkt(cmd: 32, payload: [0])) { check(!u, "power notification off") } else { check(false, "power notification off parsed") }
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
