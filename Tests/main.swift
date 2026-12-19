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

// MARK: - Inferred dock-charging state transitions (DeviceState)

func makeLiveState(battery: Int, charging: Bool = false) -> DeviceState {
    var state = DeviceState()
    state.receiverConnected = true
    state.receiverPID = 8
    state.receiverSerial = "AA26110217193"
    var card = real55
    card[4] = UInt8(battery)
    card[5] = charging ? 1 : 0
    card = fixChecksum(card)
    if case .card(let info)? = ProtocolParser.parse(card) { state.applyCard(info) }
    return state
}

func applyBlankCard(_ state: inout DeviceState) {
    if case .card(let info)? = ProtocolParser.parse(dockedCard) { state.applyCard(info) }
}

func applyWirelessOff(_ state: inout DeviceState) {
    if case .wireless(let connected)? = ProtocolParser.parse(realWirelessOff) {
        state.applyWirelessNotification(connected: connected)
    }
}

func applyWirelessOn(_ state: inout DeviceState) {
    if case .wireless(let connected)? = ProtocolParser.parse(realWirelessOn) {
        state.applyWirelessNotification(connected: connected)
    }
}

// Definitive charging from card byte[5] == 1.
let liveChargingState = makeLiveState(battery: 68, charging: true)
check(liveChargingState.hasBatteryReading, "definitive charging has live reading")
check(liveChargingState.charging && liveChargingState.usbPower, "definitive charging sets charging/usbPower")
check(!liveChargingState.hasInferredDockCharging, "definitive charging is not inferred")
check(liveChargingState.displayBattery == 68 && !liveChargingState.isShowingLastKnownBattery, "definitive charging shows live battery")
check(liveChargingState.isDefinitiveCharging, "definitive charging flag")

// Link down (blank card) + last battery 60 -> inferred dock charging.
var inferredByCard = makeLiveState(battery: 60)
check(inferredByCard.lastKnownBattery == 60, "live card records last known battery")
applyBlankCard(&inferredByCard)
check(!inferredByCard.mouseConnected && !inferredByCard.hasBatteryReading, "blank card drops live link")
check(!inferredByCard.charging && !inferredByCard.usbPower, "blank card clears definitive flags")
check(inferredByCard.inferredDockCharging && inferredByCard.hasInferredDockCharging, "link down + battery<100 infers dock charging")
check(inferredByCard.battery == nil && inferredByCard.lastKnownBattery == 60, "inferred state keeps last known battery separately")
check(inferredByCard.displayBattery == 60 && inferredByCard.isShowingLastKnownBattery, "inferred state displays last known battery")

// Link down via 0x2A notification also infers.
var inferredByWireless = makeLiveState(battery: 64)
applyWirelessOff(&inferredByWireless)
check(inferredByWireless.hasInferredDockCharging, "2A link down + battery<100 infers dock charging")
check(inferredByWireless.displayBattery == 64, "2A inferred state displays last known battery")

// Battery 100 -> no inference.
var fullByCard = makeLiveState(battery: 100)
applyBlankCard(&fullByCard)
check(fullByCard.lastKnownBattery == 100, "full battery is remembered")
check(!fullByCard.inferredDockCharging && !fullByCard.hasInferredDockCharging, "link down + battery 100 does not infer charging")
check(fullByCard.displayBattery == nil, "full disconnected battery has no display percentage")
var fullByWireless = makeLiveState(battery: 100)
applyWirelessOff(&fullByWireless)
check(!fullByWireless.hasInferredDockCharging, "2A link down + battery 100 does not infer charging")

// Unknown battery (app launched while docked) -> no inference.
var unknownBattery = DeviceState()
unknownBattery.receiverConnected = true
applyBlankCard(&unknownBattery)
check(unknownBattery.lastKnownBattery == nil, "launched docked has no last known battery")
check(!unknownBattery.inferredDockCharging && !unknownBattery.hasInferredDockCharging, "unknown battery never infers charging")
check(unknownBattery.displayBattery == nil, "unknown battery has no display percentage")

// A battery notification reaching 100 cancels an active inference.
var inferredToFull = makeLiveState(battery: 99)
applyBlankCard(&inferredToFull)
check(inferredToFull.hasInferredDockCharging, "99% infers charging")
inferredToFull.applyBatteryNotification(100)
check(!inferredToFull.hasInferredDockCharging && inferredToFull.displayBattery == nil, "reported 100% cancels inference")
check(inferredToFull.lastKnownBattery == 100, "reported 100% updates last known battery")

// Reconnecting clears the guess immediately.
var reconnectedCard = makeLiveState(battery: 68)
applyBlankCard(&reconnectedCard)
check(reconnectedCard.hasInferredDockCharging, "precondition: inferred before reconnect")
if case .card(let info)? = ProtocolParser.parse(real55) { reconnectedCard.applyCard(info) }
check(reconnectedCard.mouseConnected && reconnectedCard.hasBatteryReading, "reconnect card restores live reading")
check(!reconnectedCard.inferredDockCharging && !reconnectedCard.hasInferredDockCharging, "reconnect card clears inference")
check(reconnectedCard.battery == 55 && reconnectedCard.lastKnownBattery == 55, "reconnect card updates battery")
check(!reconnectedCard.isShowingLastKnownBattery && reconnectedCard.displayBattery == 55, "reconnect shows live battery")

var reconnectedWireless = makeLiveState(battery: 68)
applyWirelessOff(&reconnectedWireless)
applyWirelessOn(&reconnectedWireless)
check(reconnectedWireless.mouseConnected && !reconnectedWireless.hasInferredDockCharging, "2A reconnect clears inference")

// Real charging signals override an active inference.
var overrideByCard = makeLiveState(battery: 60)
applyBlankCard(&overrideByCard)
if case .card(let info)? = ProtocolParser.parse(chargingCard) { overrideByCard.applyCard(info) }
check(overrideByCard.charging && overrideByCard.usbPower, "charging card overrides inference")
check(!overrideByCard.inferredDockCharging && !overrideByCard.hasInferredDockCharging, "charging card clears inferred flag")
check(overrideByCard.battery == 55 && overrideByCard.displayBattery == 55, "charging card shows live charging battery")
check(overrideByCard.isDefinitiveCharging, "override state is definitive charging")

var overrideByPower = makeLiveState(battery: 60)
applyBlankCard(&overrideByPower)
check(overrideByPower.hasInferredDockCharging, "precondition: inferred before 0x20")
overrideByPower.applyPowerNotification(usbPower: true, charging: true)
check(overrideByPower.charging && overrideByPower.usbPower, "0x20 charging overrides inference")
check(!overrideByPower.inferredDockCharging && !overrideByPower.hasInferredDockCharging, "0x20 charging clears inferred flag")

// Battery notification updates last known while connected.
var notified = makeLiveState(battery: 55)
notified.applyBatteryNotification(61)
check(notified.battery == 61 && notified.lastKnownBattery == 61, "battery notification updates live + last known")

// Receiver session reset (unplug / wake) clears inference + last known battery.
var receiverLost = makeLiveState(battery: 60)
applyBlankCard(&receiverLost)
receiverLost.resetReceiverSession()
check(!receiverLost.receiverConnected, "receiver reset disconnects receiver")
check(!receiverLost.inferredDockCharging && !receiverLost.hasInferredDockCharging, "receiver reset clears inference")
check(receiverLost.lastKnownBattery == nil && receiverLost.displayBattery == nil, "receiver reset clears last known battery")
print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
