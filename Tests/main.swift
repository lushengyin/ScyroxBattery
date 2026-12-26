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

// Battery 100 -> no charging inference, but a quiet "上次 100%" standby state.
var fullByCard = makeLiveState(battery: 100)
applyBlankCard(&fullByCard)
check(fullByCard.lastKnownBattery == 100, "full battery is remembered")
check(!fullByCard.inferredDockCharging && !fullByCard.hasInferredDockCharging, "link down + battery 100 does not infer charging")
check(fullByCard.hasLastKnownFullBattery, "link down + battery 100 shows quiet full standby")
check(fullByCard.displayBattery == 100 && fullByCard.isShowingLastKnownBattery, "full standby displays last known 100% as last-known")
var fullByWireless = makeLiveState(battery: 100)
applyWirelessOff(&fullByWireless)
check(!fullByWireless.hasInferredDockCharging, "2A link down + battery 100 does not infer charging")
check(fullByWireless.hasLastKnownFullBattery && fullByWireless.displayBattery == 100, "2A link down + battery 100 keeps quiet last-known 100%")

// Unknown battery (app launched while docked) -> no inference.
var unknownBattery = DeviceState()
unknownBattery.receiverConnected = true
applyBlankCard(&unknownBattery)
check(unknownBattery.lastKnownBattery == nil, "launched docked has no last known battery")
check(!unknownBattery.inferredDockCharging && !unknownBattery.hasInferredDockCharging, "unknown battery never infers charging")
check(unknownBattery.displayBattery == nil, "unknown battery has no display percentage")

// A battery notification reaching 100 cancels an active inference and moves to
// the quiet full-standby display instead of dropping to "—".
var inferredToFull = makeLiveState(battery: 99)
applyBlankCard(&inferredToFull)
check(inferredToFull.hasInferredDockCharging, "99% infers charging")
inferredToFull.applyBatteryNotification(100)
check(!inferredToFull.hasInferredDockCharging, "reported 100% cancels charging inference")
check(inferredToFull.hasLastKnownFullBattery && inferredToFull.displayBattery == 100, "reported 100% shows quiet last-known 100%")
check(inferredToFull.isShowingLastKnownBattery, "reported 100% is labelled as last known")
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
// MARK: - Persisted last-known battery (BatteryHistoryStore + restore)

let suiteName = "dev.scyroxbattery.menubar.tests.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString)"
let testDefaults = UserDefaults(suiteName: suiteName)!
defer { testDefaults.removePersistentDomain(forName: suiteName) }

let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
var clockNow = fixedNow
let store = BatteryHistoryStore(defaults: testDefaults, now: { clockNow })

check(store.load() == nil, "empty history loads nil")

// Write/restore roundtrip across store instances (simulates relaunch).
let firstReading = fixedNow.addingTimeInterval(-600)
store.save(battery: 73, at: firstReading)
let reopenedStore = BatteryHistoryStore(defaults: testDefaults, now: { clockNow })
let loaded = reopenedStore.load()
check(loaded == BatteryHistoryStore.Snapshot(battery: 73, readAt: firstReading), "persisted battery roundtrips through UserDefaults")
check(testDefaults.integer(forKey: BatteryHistoryStore.lastKnownBatteryKey) == 73, "persisted key stores integer battery")
check((testDefaults.object(forKey: BatteryHistoryStore.lastKnownBatteryAtKey) as? Date) == firstReading, "persisted key stores read date")

// Invalid values are never persisted / loaded.
store.save(battery: 101, at: fixedNow)
store.save(battery: -1, at: fixedNow)
check(store.load()?.battery == 73, "invalid battery values do not overwrite persisted history")
testDefaults.set(150, forKey: BatteryHistoryStore.lastKnownBatteryKey)
check(store.load() == nil, "out-of-range persisted battery is ignored on load")
testDefaults.set(73, forKey: BatteryHistoryStore.lastKnownBatteryKey)

// Updates on every new reading.
store.save(battery: 0, at: fixedNow)
check(store.load() == BatteryHistoryStore.Snapshot(battery: 0, readAt: fixedNow), "new reading updates persisted history (0% valid)")
store.save(battery: 100, at: fixedNow)
check(store.load() == BatteryHistoryStore.Snapshot(battery: 100, readAt: fixedNow), "new reading updates persisted history (100% valid)")

// Staleness: within 24h is restored, older than 24h is ignored.
store.save(battery: 64, at: fixedNow.addingTimeInterval(-23 * 3600))
check(store.load()?.battery == 64, "history within 24h is restored")
store.save(battery: 64, at: fixedNow.addingTimeInterval(-25 * 3600))
check(store.load() == nil, "history older than 24h is ignored")
store.clear()
check(store.load() == nil, "clear removes persisted history")

// Launch while docked with persisted <100 -> inferred dock charging.
// Use a past timestamp because DeviceState stamps live readings with Date().
let persistedDockAt = Date(timeIntervalSince1970: 1_600_000_000)
store.save(battery: 60, at: persistedDockAt)
var relaunchedDocked0 = DeviceState()
relaunchedDocked0.restoreLastKnownBattery(60, at: persistedDockAt)
check(!relaunchedDocked0.hasInferredDockCharging, "no inference before receiver is connected")
check(relaunchedDocked0.displayBattery == nil, "no display before receiver is connected")
relaunchedDocked0.receiverConnected = true
applyBlankCard(&relaunchedDocked0)
check(relaunchedDocked0.hasInferredDockCharging, "relaunch while docked restores inferred dock charging")
check(relaunchedDocked0.displayBattery == 60 && relaunchedDocked0.isShowingLastKnownBattery, "restored inference displays last known battery as last-known")
check(relaunchedDocked0.lastKnownBatteryAt == persistedDockAt, "restored inference keeps persisted read timestamp")
var relaunchedConnected = DeviceState()
relaunchedConnected.receiverConnected = true
relaunchedConnected.restoreLastKnownBattery(60, at: persistedDockAt)
check(relaunchedConnected.hasInferredDockCharging, "restore with receiver online immediately infers (<100)")
check(relaunchedConnected.displayBattery == 60, "restore with receiver online shows last known")

// Launch while docked with persisted 100 -> quiet full standby.
var relaunchedFull = DeviceState()
relaunchedFull.receiverConnected = true
relaunchedFull.restoreLastKnownBattery(100, at: persistedDockAt)
check(!relaunchedFull.hasInferredDockCharging && !relaunchedFull.inferredDockCharging, "persisted 100 does not infer charging")
check(relaunchedFull.hasLastKnownFullBattery, "persisted 100 shows quiet full standby")
check(relaunchedFull.displayBattery == 100 && relaunchedFull.isShowingLastKnownBattery, "persisted 100 displays last-known 100%")
applyBlankCard(&relaunchedFull)
check(!relaunchedFull.hasInferredDockCharging && relaunchedFull.hasLastKnownFullBattery, "blank card keeps persisted 100 in quiet standby")

// Real charging signal still wins over restored inference / full standby.
var restoredCharging = DeviceState()
restoredCharging.receiverConnected = true
restoredCharging.restoreLastKnownBattery(60, at: persistedDockAt)
check(restoredCharging.hasInferredDockCharging, "precondition: restored inference active")
if case .card(let info)? = ProtocolParser.parse(chargingCard) { restoredCharging.applyCard(info) }
check(restoredCharging.charging && restoredCharging.usbPower && restoredCharging.isDefinitiveCharging, "real charging card wins over restored inference")
check(!restoredCharging.hasInferredDockCharging && !restoredCharging.hasLastKnownFullBattery, "real charging clears restored inferred/standby")
check(restoredCharging.displayBattery == 55 && !restoredCharging.isShowingLastKnownBattery, "real charging shows live battery")

var restoredFullCharging = DeviceState()
restoredFullCharging.receiverConnected = true
restoredFullCharging.restoreLastKnownBattery(100, at: persistedDockAt)
restoredFullCharging.applyPowerNotification(usbPower: true, charging: true)
check(restoredFullCharging.charging && restoredFullCharging.isDefinitiveCharging, "real 0x20 charging signal applies over persisted 100")
check(!restoredFullCharging.hasLastKnownFullBattery && !restoredFullCharging.hasInferredDockCharging, "real charging hides quiet full standby")

// Reconnect clears restored inference and updates last-known + timestamp.
var restoredReconnect = DeviceState()
restoredReconnect.receiverConnected = true
restoredReconnect.restoreLastKnownBattery(60, at: persistedDockAt)
applyBlankCard(&restoredReconnect)
check(restoredReconnect.hasInferredDockCharging, "precondition: restored inference active before reconnect")
if case .card(let info)? = ProtocolParser.parse(real55) { restoredReconnect.applyCard(info) }
check(restoredReconnect.mouseConnected && restoredReconnect.hasBatteryReading, "reconnect card restores live reading after restore")
check(!restoredReconnect.hasInferredDockCharging && !restoredReconnect.hasLastKnownFullBattery, "reconnect card clears restored inference")
check(!restoredReconnect.isShowingLastKnownBattery && restoredReconnect.displayBattery == 55, "reconnect shows live battery after restore")
check(restoredReconnect.lastKnownBattery == 55, "reconnect updates last-known battery")
check(restoredReconnect.lastKnownBatteryAt.map { $0 > persistedDockAt } ?? false, "reconnect refreshes last-known timestamp")

// Receiver lost never infers even with persisted history.
var restoredReceiverLost = DeviceState()
restoredReceiverLost.receiverConnected = true
restoredReceiverLost.restoreLastKnownBattery(60, at: persistedDockAt)
check(restoredReceiverLost.hasInferredDockCharging, "precondition: restored inference active")
restoredReceiverLost.resetReceiverSession()
check(!restoredReceiverLost.receiverConnected, "receiver reset disconnects receiver after restore")
check(!restoredReceiverLost.hasInferredDockCharging && !restoredReceiverLost.hasLastKnownFullBattery, "receiver lost clears restored inference/standby")
check(restoredReceiverLost.displayBattery == nil, "receiver lost shows no percentage")
var restoredFullLost = DeviceState()
restoredFullLost.receiverConnected = true
restoredFullLost.restoreLastKnownBattery(100, at: persistedDockAt)
restoredFullLost.resetReceiverSession()
check(!restoredFullLost.hasLastKnownFullBattery && restoredFullLost.displayBattery == nil, "receiver lost clears quiet full standby")

// Truly first-ever launch with no history still stays unknown.
let emptyDefaults = UserDefaults(suiteName: suiteName + ".empty")!
defer { emptyDefaults.removePersistentDomain(forName: suiteName + ".empty") }
let emptyStore = BatteryHistoryStore(defaults: emptyDefaults, now: { fixedNow })
var firstLaunch = DeviceState()
firstLaunch.receiverConnected = true
if let snapshot = emptyStore.load() { firstLaunch.restoreLastKnownBattery(snapshot.battery, at: snapshot.readAt) }
applyBlankCard(&firstLaunch)
check(firstLaunch.lastKnownBattery == nil, "first-ever launch has no last known battery")
check(!firstLaunch.hasInferredDockCharging && !firstLaunch.hasLastKnownFullBattery && firstLaunch.displayBattery == nil, "first-ever launch with no history shows unknown battery")

// MARK: - Charge sessions (ChargeTracker / ChargeSession / ChargeHistoryStore)

func chargeState(
    receiver: Bool = true,
    mouse: Bool = false,
    battery: Int? = nil,
    lastKnown: Int? = nil,
    inferred: Bool = false,
    charging: Bool = false,
    usbPower: Bool = false,
    lastUpdate: Date? = Date(timeIntervalSince1970: 1_800_000_000)
) -> DeviceState {
    var state = DeviceState()
    state.receiverConnected = receiver
    state.mouseConnected = mouse
    state.battery = battery
    state.lastKnownBattery = lastKnown
    state.inferredDockCharging = inferred
    state.charging = charging
    state.usbPower = usbPower
    state.lastUpdate = lastUpdate
    return state
}

let chargeT0 = Date(timeIntervalSince1970: 1_800_100_000)
let chargeFixedCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}()
func chargeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    chargeFixedCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}

// ChargeActivity classification.
let definitiveLive = chargeState(mouse: true, battery: 68, charging: true, usbPower: true)
check(ChargeActivity.current(for: definitiveLive) == .definitive, "activity: definitive charging")
let inferredDock = chargeState(mouse: false, lastKnown: 60, inferred: true)
check(ChargeActivity.current(for: inferredDock) == .inferredDock, "activity: inferred dock charging")
let fullStandbyState = chargeState(mouse: false, lastKnown: 100)
check(ChargeActivity.current(for: fullStandbyState) == .fullStandby, "activity: full-battery standby")
var notCharging = chargeState(mouse: true, battery: 76)
check(ChargeActivity.current(for: notCharging) == nil, "activity: connected not charging is nil")
var noReceiver = definitiveLive
noReceiver.receiverConnected = false
check(ChargeActivity.current(for: noReceiver) == nil, "activity: receiver offline is nil")

// Definitive charging session: start, continue, stop with live battery after.
var definitiveTracker = ChargeTracker()
check(definitiveTracker.sessions.isEmpty, "fresh tracker has no sessions")
check(definitiveTracker.update(with: definitiveLive, at: chargeT0), "definitive start records a session")
check(definitiveTracker.sessions.count == 1, "definitive start creates one session")
if let s = definitiveTracker.sessions.first {
    check(s.startedAt == chargeT0 && s.endedAt == nil, "definitive session starts at now and is open")
    check(s.batteryBefore == 68 && s.batteryAfter == nil, "definitive session records battery before charge")
    check(s.isDefinitive, "definitive session is marked definitive")
}
let tCont = chargeT0.addingTimeInterval(30)
let liveCharging72 = chargeState(mouse: true, battery: 72, charging: true, usbPower: true, lastUpdate: tCont)
definitiveTracker.update(with: liveCharging72, at: tCont)
check(definitiveTracker.sessions.count == 1, "continuing charging does not create a new session")
check(definitiveTracker.sessions[0].startedAt == chargeT0, "continuing charging keeps original start time")
check(definitiveTracker.sessions[0].lastSeenAt == tCont, "continuing charging refreshes lastSeenAt")
let tStop = chargeT0.addingTimeInterval(60)
let liveStopped75 = chargeState(mouse: true, battery: 75, lastUpdate: tStop)
check(definitiveTracker.update(with: liveStopped75, at: tStop), "charging stop closes the session")
if let s = definitiveTracker.sessions.first {
    check(s.endedAt == tStop, "definitive stop records endedAt")
    check(s.batteryAfter == 75, "definitive stop records live battery as after")
    check(s.batteryBefore == 68, "definitive stop keeps before battery")
    check(!s.endedByReconnect, "definitive stop is not a reconnect end")
    check(s.isDefinitive, "definitive stop keeps definitive flag")
}
// A definitive session that stops reporting 99% right away accepts 99 as after
// (the transient filter only applies after a reconnect/wake).
var definitive99Tracker = ChargeTracker()
definitive99Tracker.update(with: chargeState(mouse: true, battery: 99, charging: true, usbPower: true), at: chargeT0)
definitive99Tracker.update(with: chargeState(mouse: true, battery: 99, lastUpdate: chargeT0.addingTimeInterval(1)), at: chargeT0.addingTimeInterval(1))
check(definitive99Tracker.sessions[0].batteryAfter == 99, "definitive stop accepts 99% immediately (no reconnect)")

// Unobserved gap during definitive charging (system sleep / app quit / no
// data) is never counted: previous session ends at its last seen moment and a
// new session starts when charging is observed again.
var gapTracker = ChargeTracker()
let gapStart = Date(timeIntervalSince1970: 1_800_150_000)
gapTracker.update(with: chargeState(mouse: true, battery: 40, charging: true, usbPower: true, lastUpdate: gapStart), at: gapStart)
let gapPollAt = gapStart.addingTimeInterval(30)
gapTracker.update(with: chargeState(mouse: true, battery: 45, charging: true, usbPower: true, lastUpdate: gapPollAt), at: gapPollAt)
let gapBeforeSleep = gapStart.addingTimeInterval(60)
gapTracker.update(with: chargeState(mouse: true, battery: 45, charging: true, usbPower: true, lastUpdate: gapBeforeSleep), at: gapBeforeSleep)
let gapAfterSleep = gapBeforeSleep.addingTimeInterval(8 * 3600)
check(
    gapTracker.update(with: chargeState(mouse: true, battery: 70, charging: true, usbPower: true, lastUpdate: gapAfterSleep), at: gapAfterSleep),
    "resuming definitive charging after a long gap creates a new session"
)
check(gapTracker.sessions.count == 2, "long no-data gap splits the charging session")
if gapTracker.sessions.count == 2 {
    check(gapTracker.sessions[0].endedAt == gapBeforeSleep, "pre-gap session ends at its last observed moment")
    check(gapTracker.sessions[1].startedAt == gapAfterSleep && gapTracker.sessions[1].endedAt == nil, "post-gap session starts at resume")
    check(gapTracker.sessions[1].batteryBefore == 70, "post-gap session records fresh before battery")
}

// Inferred dock interval: link down is indistinguishable from sleep, so it
// only becomes a session once reconnect proves the battery actually rose.
var dockTracker = ChargeTracker()
let dockStart = Date(timeIntervalSince1970: 1_800_200_000)
let dockLive = chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: dockStart)
check(!dockTracker.update(with: dockLive, at: dockStart), "inferred dock start creates no tracked session")
check(dockTracker.sessions.isEmpty, "inferred dock interval is pending, not a session")
check(dockTracker.hasPendingDockInference, "inferred dock interval is tracked as pending")
let dockPollAt = dockStart.addingTimeInterval(30)
var dockLivePoll = dockLive
dockLivePoll.lastUpdate = dockPollAt
dockTracker.update(with: dockLivePoll, at: dockPollAt)
check(dockTracker.sessions.isEmpty, "repeated dock polls still do not accumulate charging time")
let dockReconnectAt = dockStart.addingTimeInterval(1800)
let reconnectNoBattery = chargeState(mouse: true, battery: nil, lastUpdate: dockReconnectAt)
dockTracker.update(with: reconnectNoBattery, at: dockReconnectAt)
check(dockTracker.sessions.isEmpty && dockTracker.hasPendingDockInference, "reconnect waits for a reading before confirming")
dockTracker.update(
    with: chargeState(mouse: true, battery: 99, lastUpdate: dockReconnectAt.addingTimeInterval(0.1)),
    at: dockReconnectAt.addingTimeInterval(0.1)
)
check(dockTracker.sessions.isEmpty, "transient 99% within wake window is ignored and does not confirm")
dockTracker.update(
    with: chargeState(mouse: true, battery: 65, lastUpdate: dockReconnectAt.addingTimeInterval(0.35)),
    at: dockReconnectAt.addingTimeInterval(0.35)
)
check(dockTracker.sessions.count == 1, "battery gain after reconnect confirms the inferred dock session")
if let s = dockTracker.sessions.first {
    check(s.startedAt == dockStart && s.endedAt == dockReconnectAt, "inferred session spans link-down to reconnect")
    check(s.batteryBefore == 60 && s.batteryAfter == 65, "inferred session records before/after battery")
    check(!s.isDefinitive && s.endedByReconnect, "confirmed inferred session is flagged inferred + reconnect")
}
check(!dockTracker.hasPendingDockInference, "pending cleared after confirmation")

// If 99% persists past the wake window (e.g. genuinely 99%), it is accepted.
var dock99Tracker = ChargeTracker()
dock99Tracker.update(with: chargeState(mouse: false, lastKnown: 90, inferred: true, lastUpdate: dockStart), at: dockStart)
let end99At = dockStart.addingTimeInterval(600)
dock99Tracker.update(with: chargeState(mouse: true, battery: nil, lastUpdate: end99At), at: end99At)
dock99Tracker.update(
    with: chargeState(mouse: true, battery: 99, lastUpdate: end99At.addingTimeInterval(0.75)),
    at: end99At.addingTimeInterval(0.75)
)
check(dock99Tracker.sessions.count == 1 && dock99Tracker.sessions[0].batteryAfter == 99, "99% accepted after wake window when battery rose")

// Sleep / idle interval: battery unchanged or lower after a long link-down
// period must be discarded and must not become "上次充电".
var sleepTracker = ChargeTracker()
let sleepStart = chargeDate(2026, 12, 22, 18, 5)
sleepTracker.update(with: chargeState(mouse: false, lastKnown: 55, inferred: true, lastUpdate: sleepStart), at: sleepStart)
let sleepReconnect = chargeDate(2026, 12, 23, 18, 42)
// Simulate the app polling blank cards all night while the mouse sleeps.
var sleepPollAt = sleepStart
for _ in 0..<6 {
    sleepPollAt = sleepPollAt.addingTimeInterval(3 * 3600)
    sleepTracker.update(
        with: chargeState(mouse: false, lastKnown: 55, inferred: true, lastUpdate: sleepPollAt),
        at: sleepPollAt
    )
}
sleepTracker.update(with: chargeState(mouse: true, battery: nil, lastUpdate: sleepReconnect), at: sleepReconnect)
sleepTracker.update(
    with: chargeState(mouse: true, battery: 35, lastUpdate: sleepReconnect.addingTimeInterval(0.35)),
    at: sleepReconnect.addingTimeInterval(0.35)
)
check(sleepTracker.sessions.isEmpty, "sleep/idle interval with lower battery is discarded (not a charge)")
check(!sleepTracker.hasPendingDockInference, "discarded sleep interval clears pending inference")

var equalBatteryTracker = ChargeTracker()
equalBatteryTracker.update(with: chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: dockStart), at: dockStart)
equalBatteryTracker.update(with: chargeState(mouse: true, battery: 60, lastUpdate: dockStart.addingTimeInterval(30)), at: dockStart.addingTimeInterval(30))
check(equalBatteryTracker.sessions.isEmpty, "unchanged battery after link-down is discarded")

var unknownDockBeforeTracker = ChargeTracker()
unknownDockBeforeTracker.update(with: chargeState(mouse: false, lastKnown: nil, inferred: true, lastUpdate: dockStart), at: dockStart)
unknownDockBeforeTracker.update(with: chargeState(mouse: true, battery: 70, lastUpdate: dockStart.addingTimeInterval(30)), at: dockStart.addingTimeInterval(30))
check(unknownDockBeforeTracker.sessions.isEmpty, "inferred interval without before battery is discarded")

// An inferred interval exceeding the plausible duration cap is discarded even
// if the battery rose (e.g. a docked mouse left for more than 12 hours).
var longDockTracker = ChargeTracker()
longDockTracker.update(with: chargeState(mouse: false, lastKnown: 20, inferred: true, lastUpdate: dockStart), at: dockStart)
longDockTracker.update(with: chargeState(mouse: true, battery: 90, lastUpdate: dockStart.addingTimeInterval(18 * 3600)), at: dockStart.addingTimeInterval(18 * 3600))
check(longDockTracker.sessions.isEmpty, "inferred interval longer than 12h is discarded as implausible")

// An explicit 0x2A link-down event (placing the mouse on the dock) resets a
// pre-existing idle/sleep blank-card inference so pre-dock idle time is not
// counted as charging time.
var redockFromIdleTracker = ChargeTracker()
let idleStart = Date(timeIntervalSince1970: 1_800_250_000)
redockFromIdleTracker.update(with: chargeState(mouse: false, lastKnown: 50, inferred: true, lastUpdate: idleStart), at: idleStart)
check(redockFromIdleTracker.pendingInference?.startedAt == idleStart, "precondition: idle blank-card inference starts at idle time")
let dockEventAt = idleStart.addingTimeInterval(3600)
let dockObservedAt = dockEventAt.addingTimeInterval(0.2)
var dockPlacedState = chargeState(mouse: false, lastKnown: 50, inferred: true, lastUpdate: dockObservedAt)
dockPlacedState.wirelessDisconnectedAt = dockEventAt
redockFromIdleTracker.update(with: dockPlacedState, at: dockObservedAt)
check(redockFromIdleTracker.pendingInference?.startedAt == dockEventAt, "explicit 0x2A link-down resets pending start to dock placement")
let redockRemovedAt = dockObservedAt.addingTimeInterval(600)
redockFromIdleTracker.update(with: chargeState(mouse: true, battery: 56, lastUpdate: redockRemovedAt), at: redockRemovedAt)
if let s = redockFromIdleTracker.sessions.first {
    check(s.startedAt == dockEventAt && s.endedAt == redockRemovedAt, "dock session excludes pre-dock idle time")
    check(abs(s.endedAt!.timeIntervalSince(s.startedAt) - 600.2) < 0.001, "dock session duration is only post-placement time")
} else { check(false, "dock-placed session exists") }

// DeviceState records explicit wireless disconnect events and clears them on reconnect.
var wirelessEventState = makeLiveState(battery: 60)
check(wirelessEventState.wirelessDisconnectedAt == nil, "wireless disconnect timestamp starts nil")
applyWirelessOff(&wirelessEventState)
check(wirelessEventState.wirelessDisconnectedAt != nil, "0x2A disconnect records explicit timestamp")
applyWirelessOn(&wirelessEventState)
check(wirelessEventState.wirelessDisconnectedAt == nil, "wireless reconnect clears explicit timestamp")
let explicitAt = Date(timeIntervalSince1970: 1_900_000_000)
var explicitDockState = chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: explicitAt.addingTimeInterval(0.2))
explicitDockState.wirelessDisconnectedAt = explicitAt
var explicitDockTracker = ChargeTracker()
explicitDockTracker.update(with: explicitDockState, at: explicitAt.addingTimeInterval(0.2))
check(explicitDockTracker.pendingInference?.startedAt == explicitAt, "fresh pending uses recent explicit disconnect timestamp")

// Cross-midnight dock charge (23:40 -> 00:20) is recorded with correct dates/duration.
var crossDayTracker = ChargeTracker()
let crossStart = chargeDate(2026, 12, 22, 23, 40)
crossDayTracker.update(with: chargeState(mouse: false, lastKnown: 40, inferred: true, lastUpdate: crossStart), at: crossStart)
let crossEnd = chargeDate(2026, 12, 23, 0, 20)
crossDayTracker.update(with: chargeState(mouse: true, battery: 46, lastUpdate: crossEnd), at: crossEnd)
check(crossDayTracker.sessions.count == 1, "cross-midnight dock charge recorded")
if let s = crossDayTracker.sessions.first {
    check(s.startedAt == crossStart && s.endedAt == crossEnd, "cross-midnight session keeps exact timestamps")
    check(s.endedAt!.timeIntervalSince(s.startedAt) == 2400, "cross-midnight session duration is 40 minutes")
    check(s.batteryBefore == 40 && s.batteryAfter == 46, "cross-midnight session battery change")
}

// Full-battery standby (100% last known) is only a guess and never starts a
// charge session. If an inferred interval reaches 100% while offline, the
// pending interval is confirmed with batteryAfter = 100.
var fullTracker = ChargeTracker()
let fullStart = Date(timeIntervalSince1970: 1_800_300_000)
check(!fullTracker.update(with: chargeState(mouse: false, lastKnown: 100, lastUpdate: fullStart), at: fullStart), "full standby starts no session")
check(fullTracker.sessions.isEmpty && !fullTracker.hasPendingDockInference, "full standby is not a pending session")
let fullReconnectAt = fullStart.addingTimeInterval(900)
check(!fullTracker.update(with: chargeState(mouse: true, battery: 100, lastUpdate: fullReconnectAt), at: fullReconnectAt), "full standby reconnect creates no session")
check(fullTracker.sessions.isEmpty, "full standby history stays empty")

var fullReachedTracker = ChargeTracker()
fullReachedTracker.update(with: chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: fullStart), at: fullStart)
var reachedFullState = chargeState(mouse: false, lastKnown: 100, inferred: true, lastUpdate: fullStart.addingTimeInterval(600))
reachedFullState.lastKnownBattery = 100
reachedFullState.inferredDockCharging = false
check(fullReachedTracker.update(with: reachedFullState, at: fullStart.addingTimeInterval(600)), "reaching 100% while offline confirms pending dock interval")
if let s = fullReachedTracker.sessions.first {
    check(s.startedAt == fullStart && s.endedAt == fullStart.addingTimeInterval(600), "reached-100% session timing")
    check(s.batteryBefore == 60 && s.batteryAfter == 100 && !s.isDefinitive, "reached-100% session records 60 -> 100 inferred")
} else { check(false, "reached-100% session exists") }

// Unknown battery at start: definitive signal with no reading stores nil before.
var unknownStartTracker = ChargeTracker()
unknownStartTracker.update(with: chargeState(mouse: true, battery: nil, charging: true, usbPower: true, lastUpdate: chargeT0), at: chargeT0)
check(unknownStartTracker.sessions.count == 1 && unknownStartTracker.sessions[0].batteryBefore == nil, "unknown battery at charge start is stored as nil")
check(unknownStartTracker.sessions[0].isDefinitive, "definitive unknown-battery session still definitive")
var unknownDockTracker = ChargeTracker()
check(!unknownDockTracker.update(with: chargeState(mouse: false, lastKnown: nil, inferred: false, lastUpdate: chargeT0), at: chargeT0), "unknown battery dock does not start a session")
check(!unknownDockTracker.hasPendingDockInference, "unknown battery dock does not create pending inference")

// Debounce: quick undock/re-dock within 5s merges validated inferred sessions.
var debounceTracker = ChargeTracker()
let d0 = Date(timeIntervalSince1970: 1_800_400_000)
debounceTracker.update(with: chargeState(mouse: false, lastKnown: 50, inferred: true, lastUpdate: d0), at: d0)
let dEnd1 = d0.addingTimeInterval(600)
debounceTracker.update(with: chargeState(mouse: true, battery: 56, lastUpdate: dEnd1), at: dEnd1)
check(debounceTracker.sessions.count == 1 && debounceTracker.sessions[0].endedAt == dEnd1, "precondition: first dock session confirmed")
let dRedock = dEnd1.addingTimeInterval(2)
debounceTracker.update(with: chargeState(mouse: false, lastKnown: 56, inferred: true, lastUpdate: dRedock), at: dRedock)
let dEnd2 = dRedock.addingTimeInterval(300)
check(debounceTracker.update(with: chargeState(mouse: true, battery: 58, lastUpdate: dEnd2), at: dEnd2), "quick re-dock merge mutates existing completed session")
check(debounceTracker.sessions.count == 1, "quick re-dock merges into same session")
if let s = debounceTracker.sessions.first {
    check(s.startedAt == d0 && s.endedAt == dEnd2, "merged session keeps original start and extends end")
    check(s.batteryAfter == 58, "merged session updates after battery")
    check(s.batteryBefore == 50, "merged session keeps original before battery")
}
let dRedockLate = dEnd2.addingTimeInterval(6)
debounceTracker.update(with: chargeState(mouse: false, lastKnown: 58, inferred: true, lastUpdate: dRedockLate), at: dRedockLate)
let dEnd3 = dRedockLate.addingTimeInterval(300)
check(debounceTracker.update(with: chargeState(mouse: true, battery: 62, lastUpdate: dEnd3), at: dEnd3), "re-dock after debounce window creates a new session")
check(debounceTracker.sessions.count == 2, "re-dock after debounce window starts a new session")
if debounceTracker.sessions.count == 2 {
    check(debounceTracker.sessions[0].endedAt == dEnd2, "previous session stays ended")
    check(debounceTracker.sessions[1].startedAt == dRedockLate && debounceTracker.sessions[1].batteryBefore == 58 && debounceTracker.sessions[1].batteryAfter == 62, "new session records its own start/before/after")
}

// Definitive signal appearing after an inferred guess starts a real session
// at the moment the real signal is observed (the unconfirmed guess is dropped).
var upgradeTracker = ChargeTracker()
upgradeTracker.update(with: chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: d0), at: d0)
upgradeTracker.update(with: chargeState(mouse: true, battery: 61, charging: true, usbPower: true, lastUpdate: d0.addingTimeInterval(60)), at: d0.addingTimeInterval(60))
check(upgradeTracker.sessions.count == 1 && upgradeTracker.sessions[0].isDefinitive, "definitive signal starts definitive session")
check(upgradeTracker.sessions[0].startedAt == d0.addingTimeInterval(60) && upgradeTracker.sessions[0].batteryBefore == 61, "definitive session starts when real signal is observed")
check(!upgradeTracker.hasPendingDockInference, "definitive signal clears pending dock guess")

// Provisional restored inference (no fresh lastUpdate) must not create a
// spurious charge session before the first device card reply arrives.
var provisionalTracker = ChargeTracker()
let provisional = chargeState(mouse: false, lastKnown: 95, inferred: true, lastUpdate: nil)
check(!provisionalTracker.update(with: provisional, at: d0), "provisional restored inference starts no session")
check(provisionalTracker.sessions.isEmpty && !provisionalTracker.hasPendingDockInference, "provisional restored inference leaves history and pending empty")
var observedBlank = provisional
observedBlank.lastUpdate = d0.addingTimeInterval(0.2)
check(!provisionalTracker.update(with: observedBlank, at: d0.addingTimeInterval(0.2)), "first observed blank card still creates no tracked session")
check(provisionalTracker.sessions.isEmpty && provisionalTracker.hasPendingDockInference, "observed blank card only starts pending inference")
var provisionalLiveTracker = ChargeTracker()
provisionalLiveTracker.update(with: provisional, at: d0)
let liveObserved = chargeState(mouse: true, battery: 95, lastUpdate: d0.addingTimeInterval(0.1))
check(!provisionalLiveTracker.update(with: liveObserved, at: d0.addingTimeInterval(0.1)), "live card after provisional state creates no session")
check(provisionalLiveTracker.sessions.isEmpty, "no spurious session on relaunch with mouse online")

// App relaunch while definitively charging: a short offline gap continues the
// session; a long gap splits so the unobserved interval is not counted.
let restartT0 = Date(timeIntervalSince1970: 1_800_500_000)
let persistedActive = ChargeSession(
    startedAt: restartT0,
    endedAt: nil,
    batteryBefore: 42,
    batteryAfter: nil,
    isDefinitive: true,
    lastSeenAt: restartT0.addingTimeInterval(600)
)
var restartTracker = ChargeTracker(sessions: [persistedActive])
check(restartTracker.activeSession?.startedAt == restartT0, "restored active session is open")
let restartObserved = restartT0.addingTimeInterval(660)
check(restartTracker.update(with: chargeState(mouse: true, battery: 42, charging: true, usbPower: true, lastUpdate: restartObserved), at: restartObserved), "relaunch observes charging continues")
check(restartTracker.sessions.count == 1, "relaunch mid-charge within gap tolerance does not create a new session")
if let s = restartTracker.sessions.first {
    check(s.startedAt == restartT0, "relaunch mid-charge keeps original start time")
    check(s.endedAt == nil && s.lastSeenAt == restartObserved, "relaunch mid-charge keeps session open and refreshes lastSeen")
    check(s.batteryBefore == 42, "relaunch mid-charge keeps before battery")
}

var restartLongGapTracker = ChargeTracker(sessions: [persistedActive])
let restartLongAt = restartT0.addingTimeInterval(3600)
check(restartLongGapTracker.update(with: chargeState(mouse: true, battery: 42, charging: true, usbPower: true, lastUpdate: restartLongAt), at: restartLongAt), "long relaunch gap splits session")
check(restartLongGapTracker.sessions.count == 2, "long relaunch gap creates new session")
if restartLongGapTracker.sessions.count == 2 {
    check(restartLongGapTracker.sessions[0].endedAt == persistedActive.lastSeenAt, "pre-gap session ends at persisted lastSeenAt")
    check(restartLongGapTracker.sessions[1].startedAt == restartLongAt, "new session starts at relaunch observation")
}

// An open inferred session loaded from disk is never trusted.
let staleInferredActive = ChargeSession(
    startedAt: restartT0,
    endedAt: nil,
    batteryBefore: 55,
    batteryAfter: nil,
    isDefinitive: false,
    lastSeenAt: restartT0.addingTimeInterval(600)
)
let inferredLoadedTracker = ChargeTracker(sessions: [staleInferredActive])
check(inferredLoadedTracker.sessions.isEmpty && inferredLoadedTracker.activeSession == nil, "open inferred session is dropped on load")

// Intermediate unobserved states during restore must not close an active session.
var restartIntermediateTracker = ChargeTracker(sessions: [persistedActive])
check(!restartIntermediateTracker.update(with: chargeState(receiver: false, lastUpdate: nil), at: restartT0.addingTimeInterval(700)), "unobserved intermediate state does not close restored session")
check(restartIntermediateTracker.activeSession != nil, "restored session stays open after unobserved state")

// App relaunch after charging stopped (mouse online): close at lastSeenAt and
// capture the current reading as after battery.
var restartStoppedTracker = ChargeTracker(sessions: [persistedActive])
let relaunchObservedAt = restartT0.addingTimeInterval(3600)
restartStoppedTracker.update(
    with: chargeState(mouse: true, battery: 38, lastUpdate: relaunchObservedAt),
    at: relaunchObservedAt
)
if let s = restartStoppedTracker.sessions.first {
    check(s.endedAt == restartT0.addingTimeInterval(600), "restored active session closes at lastSeenAt when relaunch sees no charging")
    check(s.batteryAfter == 38, "restored session fills batteryAfter from relaunch reading")
    check(!s.endedByReconnect, "restored definitive session closed while linked is not marked reconnect")
} else { check(false, "restored session still exists") }

// Receiver disconnected while charging ends the session at the last observed
// moment; a later live reading fills batteryAfter without moving endedAt.
var receiverLossTracker = ChargeTracker()
let lossStart = Date(timeIntervalSince1970: 1_800_600_000)
receiverLossTracker.update(with: chargeState(mouse: true, battery: 64, charging: true, usbPower: true, lastUpdate: lossStart), at: lossStart)
let lossPollAt = lossStart.addingTimeInterval(30)
receiverLossTracker.update(with: chargeState(mouse: true, battery: 66, charging: true, usbPower: true, lastUpdate: lossPollAt), at: lossPollAt)
let lossAt = lossStart.addingTimeInterval(60)
check(receiverLossTracker.update(with: chargeState(receiver: false, mouse: false, lastKnown: nil, lastUpdate: lossAt), at: lossAt), "receiver disconnect closes active session")
if let s = receiverLossTracker.sessions.first {
    check(s.endedAt == lossAt && s.batteryAfter == nil && !s.endedByReconnect, "receiver disconnect ends at disconnect time")
}
let lossBackAt = lossAt.addingTimeInterval(120)
receiverLossTracker.update(with: chargeState(mouse: true, battery: 72, lastUpdate: lossBackAt), at: lossBackAt)
if let s = receiverLossTracker.sessions.first {
    check(s.batteryAfter == 72, "later live reading fills after battery after receiver loss")
    check(s.endedAt == lossAt, "endedAt is not moved by later reading")
}

// Receiver disconnect while an inferred dock interval is only pending discards it.
var pendingLossTracker = ChargeTracker()
pendingLossTracker.update(with: chargeState(mouse: false, lastKnown: 64, inferred: true, lastUpdate: lossStart), at: lossStart)
check(pendingLossTracker.hasPendingDockInference, "precondition: pending dock inference active")
check(!pendingLossTracker.update(with: chargeState(receiver: false, mouse: false, lastKnown: nil, lastUpdate: lossAt), at: lossAt), "receiver disconnect discards pending inference without a session")
check(pendingLossTracker.sessions.isEmpty && !pendingLossTracker.hasPendingDockInference, "no phantom session on receiver loss")

// Touch active on quit updates lastSeenAt for restored-active logic.
var touchTracker = ChargeTracker()
let touchStart = Date(timeIntervalSince1970: 1_800_700_000)
touchTracker.update(with: chargeState(mouse: true, battery: 70, charging: true, usbPower: true, lastUpdate: touchStart), at: touchStart)
check(touchTracker.touchActive(at: touchStart.addingTimeInterval(45)), "touchActive updates lastSeenAt")
check(touchTracker.sessions[0].lastSeenAt == touchStart.addingTimeInterval(45), "touchActive stored timestamp")
check(!touchTracker.touchActive(at: touchStart.addingTimeInterval(45)), "touchActive with same time reports no change")
var noActiveTouch = ChargeTracker()
check(!noActiveTouch.touchActive(at: touchStart), "touchActive without active session is no-op")

// System sleep: the active session is pinned at the sleep moment and the
// asleep interval is excluded when the receiver comes back after wake.
var sleepSystemTracker = ChargeTracker()
sleepSystemTracker.update(with: chargeState(mouse: true, battery: 70, charging: true, usbPower: true, lastUpdate: touchStart), at: touchStart)
let sleepAt = touchStart.addingTimeInterval(3600)
check(sleepSystemTracker.suspendForSystemSleep(at: sleepAt), "system sleep pins active session to sleep time")
check(sleepSystemTracker.sessions[0].lastSeenAt == sleepAt, "system sleep updates lastSeenAt")
let wakeAt = sleepAt.addingTimeInterval(8 * 3600)
sleepSystemTracker.update(with: chargeState(receiver: false, mouse: false, lastKnown: nil, lastUpdate: wakeAt), at: wakeAt)
if let s = sleepSystemTracker.sessions.first {
    check(s.endedAt == sleepAt, "system sleep interval is not counted; session ends at sleep time")
    check(s.endedAt!.timeIntervalSince(s.startedAt) == 3600, "sleep session duration is only observed charging time")
} else { check(false, "sleep session exists") }

// A pending dock inference is dropped on system sleep (cannot be verified).
var pendingSleepTracker = ChargeTracker()
pendingSleepTracker.update(with: chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: touchStart), at: touchStart)
check(pendingSleepTracker.hasPendingDockInference, "precondition: pending inference before system sleep")
pendingSleepTracker.suspendForSystemSleep(at: touchStart.addingTimeInterval(600))
check(!pendingSleepTracker.hasPendingDockInference && pendingSleepTracker.sessions.isEmpty, "system sleep drops unconfirmed pending inference")

// Real-capture integration: live 50% -> dock blank card -> wireless on ->
// transient 99 notification ignored -> real 55% notification confirms dock charge.
let integrationBase = Date(timeIntervalSince1970: 1_800_800_000)
var integrationState = makeLiveState(battery: 50)
integrationState.lastUpdate = integrationBase
var integrationTracker = ChargeTracker()
integrationTracker.update(with: integrationState, at: integrationBase)
check(integrationTracker.sessions.isEmpty, "integration: live non-charging state starts no session")
applyBlankCard(&integrationState)
let integrationDock = integrationBase.addingTimeInterval(60)
integrationState.lastUpdate = integrationDock
check(!integrationTracker.update(with: integrationState, at: integrationDock), "integration: blank card only starts pending inference")
check(integrationTracker.sessions.isEmpty && integrationTracker.hasPendingDockInference, "integration: pending dock inference active")
let integrationReconnect = integrationBase.addingTimeInterval(1200)
applyWirelessOn(&integrationState)
integrationState.lastUpdate = integrationReconnect
integrationTracker.update(with: integrationState, at: integrationReconnect)
check(integrationTracker.sessions.isEmpty, "integration: wireless on ends pending but waits for reading")
integrationState.applyBatteryNotification(99)
integrationState.lastUpdate = integrationReconnect.addingTimeInterval(0.1)
integrationTracker.update(with: integrationState, at: integrationReconnect.addingTimeInterval(0.1))
check(integrationTracker.sessions.isEmpty, "integration: transient 0x0E 99 ignored")
integrationState.applyBatteryNotification(55)
integrationState.lastUpdate = integrationReconnect.addingTimeInterval(0.35)
integrationTracker.update(with: integrationState, at: integrationReconnect.addingTimeInterval(0.35))
check(integrationTracker.sessions.count == 1 && integrationTracker.sessions[0].batteryAfter == 55, "integration: real 0x0E 55 confirms and records after")
if let s = integrationTracker.sessions.first {
    check(s.batteryBefore == 50 && s.startedAt == integrationDock && s.endedAt == integrationReconnect, "integration: session spans blank-card dock to wireless reconnect")
}

// Persistence roundtrip / sanitize / cap / clear.
let chargeSuiteName = "dev.scyroxbattery.menubar.charge-tests.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString)"
let chargeDefaults = UserDefaults(suiteName: chargeSuiteName)!
defer { chargeDefaults.removePersistentDomain(forName: chargeSuiteName) }
let chargeStore = ChargeHistoryStore(defaults: chargeDefaults)
check(chargeStore.load().isEmpty, "empty charge history loads empty")

let completedA = ChargeSession(
    startedAt: chargeDate(2026, 12, 19, 18, 30),
    endedAt: chargeDate(2026, 12, 19, 18, 52),
    batteryBefore: 12,
    batteryAfter: 100,
    isDefinitive: false
)
let activeB = ChargeSession(
    startedAt: chargeDate(2026, 12, 20, 9, 0),
    endedAt: nil,
    batteryBefore: 40,
    batteryAfter: nil,
    isDefinitive: true,
    lastSeenAt: chargeDate(2026, 12, 20, 9, 10)
)
chargeStore.save([completedA, activeB])
let reopenedChargeStore = ChargeHistoryStore(defaults: chargeDefaults)
let reopenedSessions = reopenedChargeStore.load()
check(reopenedSessions == [completedA, activeB], "charge sessions roundtrip through UserDefaults")
check(chargeDefaults.data(forKey: ChargeHistoryStore.sessionsKey) != nil, "charge sessions stored under expected key")
check(reopenedSessions.last?.endedAt == nil && reopenedSessions.last?.lastSeenAt == activeB.lastSeenAt, "active session and lastSeenAt persist across relaunch")
check(reopenedSessions.first?.startedAt == completedA.startedAt && reopenedSessions.first?.endedAt == completedA.endedAt, "session timestamps persist across relaunch")

// Loaded active session continues in a fresh tracker.
var relaunchedTracker = ChargeTracker(sessions: reopenedChargeStore.load())
let relaunchNow = chargeDate(2026, 12, 20, 9, 12)
relaunchedTracker.update(with: chargeState(mouse: true, battery: 44, charging: true, usbPower: true, lastUpdate: relaunchNow), at: relaunchNow)
check(relaunchedTracker.sessions.count == 2, "tracker loaded from store continues active session")
check(relaunchedTracker.sessions.last?.startedAt == activeB.startedAt, "continued session keeps persisted start time")
check(relaunchedTracker.sessions.last?.isDefinitive == true, "continued definitive session stays definitive")

// Cap at 10 most recent sessions.
let manySessions: [ChargeSession] = (0..<12).map { index in
    let start = Date(timeIntervalSince1970: 1_801_000_000 + Double(index) * 3600)
    return ChargeSession(
        startedAt: start,
        endedAt: start.addingTimeInterval(600),
        batteryBefore: 20,
        batteryAfter: 100,
        isDefinitive: index % 2 == 0
    )
}
chargeStore.save(manySessions)
let capped = chargeStore.load()
check(capped.count == 10, "charge history capped at 10 sessions")
check(capped.first?.startedAt == manySessions[2].startedAt && capped.last?.startedAt == manySessions[11].startedAt, "cap keeps the 10 most recent sessions")

// Sanitize: invalid batteries, older open sessions, unconfirmed/sleep inferred
// sessions, absurd durations and open inferred sessions are cleaned up.
let messy = ChargeSession(
    startedAt: chargeDate(2026, 12, 20, 10, 0),
    endedAt: nil,
    batteryBefore: 150,
    batteryAfter: -5,
    isDefinitive: false
)
let later = ChargeSession(
    startedAt: chargeDate(2026, 12, 20, 10, 30),
    endedAt: nil,
    batteryBefore: 50,
    batteryAfter: nil,
    isDefinitive: true
)
chargeStore.save([messy, later])
let sanitizedLoaded = chargeStore.load()
check(sanitizedLoaded.count == 1, "sanitize drops unconfirmed invalid inferred session")
check(sanitizedLoaded[0].startedAt == later.startedAt && sanitizedLoaded[0].endedAt == nil, "valid definitive active session survives sanitize")
check(sanitizedLoaded[0].batteryBefore == 50, "valid persisted battery survives sanitize")

// Old-version sleep artifacts: an inferred session with a battery drop, a
// multi-day inferred session with no battery gain, and an 18h inferred
// session must all be dropped so "上次充电" no longer points at yesterday.
let realOldCharge = ChargeSession(
    startedAt: chargeDate(2026, 12, 18, 22, 0),
    endedAt: chargeDate(2026, 12, 18, 22, 40),
    batteryBefore: 15,
    batteryAfter: 100,
    isDefinitive: true
)
let sleepArtifact = ChargeSession(
    startedAt: chargeDate(2026, 12, 22, 18, 5),
    endedAt: chargeDate(2026, 12, 23, 18, 42),
    batteryBefore: 55,
    batteryAfter: 35,
    isDefinitive: false
)
let multiDayArtifact = ChargeSession(
    startedAt: chargeDate(2026, 12, 15, 9, 0),
    endedAt: chargeDate(2026, 12, 17, 9, 0),
    batteryBefore: 40,
    batteryAfter: 80,
    isDefinitive: false
)
let absurdDefinitive = ChargeSession(
    startedAt: chargeDate(2026, 12, 17, 9, 0),
    endedAt: chargeDate(2026, 12, 19, 9, 0),
    batteryBefore: 10,
    batteryAfter: 100,
    isDefinitive: true
)
let inferredActiveArtifact = ChargeSession(
    startedAt: chargeDate(2026, 12, 23, 18, 0),
    endedAt: nil,
    batteryBefore: 55,
    batteryAfter: nil,
    isDefinitive: false,
    lastSeenAt: chargeDate(2026, 12, 24, 9, 0)
)
chargeStore.save([realOldCharge, sleepArtifact, multiDayArtifact, absurdDefinitive, inferredActiveArtifact])
let cleaned = chargeStore.load()
check(cleaned == [realOldCharge], "sanitize drops sleep artifacts / absurd sessions and keeps the last real charge")
check(cleaned.last?.endedAt == realOldCharge.endedAt, "last charge after cleanup is the real historical charge")

// Sleep artifact that spans less than 12h but still shows a battery drop is dropped.
let shortSleepArtifact = ChargeSession(
    startedAt: chargeDate(2026, 12, 23, 2, 0),
    endedAt: chargeDate(2026, 12, 23, 7, 0),
    batteryBefore: 55,
    batteryAfter: 54,
    isDefinitive: false
)
check(ChargeTracker.sanitize([shortSleepArtifact]).isEmpty, "short sleep with lower battery is dropped")

chargeDefaults.set(Data("not json".utf8), forKey: ChargeHistoryStore.sessionsKey)
check(chargeStore.load().isEmpty, "corrupt persisted charge data loads empty")
chargeStore.clear()
check(chargeStore.load().isEmpty, "clear removes persisted charge sessions")

// Pending dock inference persistence and recovery across app restarts.
let pendingStoreNow = Date(timeIntervalSince1970: 1_800_900_000)
let pendingStore = ChargeHistoryStore(defaults: chargeDefaults, now: { pendingStoreNow })
check(pendingStore.loadPending() == nil, "empty pending inference loads nil")
let pendingBase = ChargePendingInference(
    startedAt: pendingStoreNow.addingTimeInterval(-600),
    batteryBefore: 60,
    endedAt: nil,
    batteryAfter: nil,
    endedByReconnect: false,
    lastSeenAt: pendingStoreNow.addingTimeInterval(-30),
    mergeWithLast: false
)
pendingStore.savePending(pendingBase)
check(pendingStore.loadPending() == pendingBase, "pending inference roundtrips through UserDefaults")
check(pendingStore.loadPending()?.startedAt == pendingBase.startedAt && pendingStore.loadPending()?.batteryBefore == 60, "pending inference keeps start time and before battery")
pendingStore.savePending(nil)
check(pendingStore.loadPending() == nil, "savePending(nil) clears persisted pending inference")
pendingStore.savePending(pendingBase)
pendingStore.clear()
check(pendingStore.loadPending() == nil, "clear removes persisted pending inference")

// Pending sanitize: drop missing before battery, stale (>12h) intervals, reversals normalized.
let stalePending = ChargePendingInference(
    startedAt: pendingStoreNow.addingTimeInterval(-13 * 3600),
    batteryBefore: 60,
    endedAt: nil,
    batteryAfter: nil,
    endedByReconnect: false,
    lastSeenAt: pendingStoreNow.addingTimeInterval(-13 * 3600),
    mergeWithLast: false
)
check(ChargeTracker.sanitizePending(stalePending, now: pendingStoreNow) == nil, "pending inference older than 12h is dropped")
var missingBeforePending = pendingBase
missingBeforePending.batteryBefore = nil
check(ChargeTracker.sanitizePending(missingBeforePending, now: pendingStoreNow) == nil, "pending inference without before battery is dropped")
var reversedPending = pendingBase
reversedPending.startedAt = pendingStoreNow
reversedPending.endedAt = pendingStoreNow.addingTimeInterval(-60)
let normalizedPending = ChargeTracker.sanitizePending(reversedPending, now: pendingStoreNow)
check(normalizedPending?.endedAt == reversedPending.startedAt, "pending sanitize clamps reversed end to start")

// Restored pending inference while still docked continues with original start.
let restoredPendingBase = ChargePendingInference(
    startedAt: chargeT0,
    batteryBefore: 60,
    endedAt: nil,
    batteryAfter: nil,
    endedByReconnect: false,
    lastSeenAt: chargeT0.addingTimeInterval(120),
    mergeWithLast: false
)
var restoredPendingTracker = ChargeTracker(
    sessions: [],
    pendingInference: restoredPendingBase,
    now: chargeT0.addingTimeInterval(180)
)
check(restoredPendingTracker.hasPendingDockInference, "pending inference restored on launch")
check(restoredPendingTracker.pendingInference?.startedAt == chargeT0, "restored pending keeps original start")
restoredPendingTracker.update(
    with: chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: chargeT0.addingTimeInterval(180)),
    at: chargeT0.addingTimeInterval(180)
)
check(restoredPendingTracker.sessions.isEmpty && restoredPendingTracker.hasPendingDockInference, "still-docked relaunch keeps pending open")
let restoredWakeAt = chargeT0.addingTimeInterval(1800)
restoredPendingTracker.update(
    with: chargeState(mouse: true, battery: 70, lastUpdate: restoredWakeAt),
    at: restoredWakeAt
)
check(restoredPendingTracker.sessions.count == 1, "restored pending confirms after battery gain")
if let s = restoredPendingTracker.sessions.first {
    check(s.startedAt == chargeT0 && s.endedAt == restoredWakeAt, "restored pending session keeps original start and wake end")
    check(s.batteryBefore == 60 && s.batteryAfter == 70, "restored pending session records before/after")
} else { check(false, "restored pending session exists") }

// Restored pending where the mouse was removed while the app was closed:
// end at last observed docked moment, not relaunch time (gap excluded).
var removedWhileClosedTracker = ChargeTracker(
    sessions: [],
    pendingInference: restoredPendingBase,
    now: chargeT0.addingTimeInterval(3600)
)
let relaunchAfterRemovalAt = chargeT0.addingTimeInterval(3600)
removedWhileClosedTracker.update(
    with: chargeState(mouse: true, battery: 70, lastUpdate: relaunchAfterRemovalAt),
    at: relaunchAfterRemovalAt
)
check(removedWhileClosedTracker.sessions.count == 1, "restored pending confirms when relaunch sees a battery gain")
if let s = removedWhileClosedTracker.sessions.first {
    check(s.endedAt == restoredPendingBase.lastSeenAt, "restored pending ends at last observed docked time, excluding app-off gap")
    check(s.endedAt!.timeIntervalSince(s.startedAt) == 120, "restored pending duration is only observed dock time")
    check(s.batteryAfter == 70, "restored pending captures relaunch battery reading")
} else { check(false, "removed-while-closed session exists") }

// Restored pending where battery fell while away is discarded (sleep/idle).
var restoredSleepTracker = ChargeTracker(
    sessions: [],
    pendingInference: restoredPendingBase,
    now: chargeT0.addingTimeInterval(3600)
)
restoredSleepTracker.update(
    with: chargeState(mouse: true, battery: 55, lastUpdate: chargeT0.addingTimeInterval(3600)),
    at: chargeT0.addingTimeInterval(3600)
)
check(restoredSleepTracker.sessions.isEmpty, "restored pending with lower relaunch battery is discarded")

// Restored pending that ended waiting for a post-reconnect reading keeps its saved end.
var endedPending = restoredPendingBase
endedPending.endedAt = chargeT0.addingTimeInterval(1200)
endedPending.endedByReconnect = true
endedPending.lastSeenAt = endedPending.endedAt!
var endedPendingTracker = ChargeTracker(
    sessions: [],
    pendingInference: endedPending,
    now: chargeT0.addingTimeInterval(1800)
)
endedPendingTracker.update(
    with: chargeState(mouse: true, battery: 68, lastUpdate: chargeT0.addingTimeInterval(1800)),
    at: chargeT0.addingTimeInterval(1800)
)
check(endedPendingTracker.sessions.count == 1, "restored ended pending finalizes with saved end")
if let s = endedPendingTracker.sessions.first {
    check(s.endedAt == endedPending.endedAt, "restored ended pending keeps saved end time")
    check(s.batteryAfter == 68, "restored ended pending records post-reconnect battery")
} else { check(false, "restored ended pending session exists") }

// touchActive pins pending lastSeen for a clean app quit.
var pendingTouchTracker = ChargeTracker()
pendingTouchTracker.update(with: chargeState(mouse: false, lastKnown: 60, inferred: true, lastUpdate: chargeT0), at: chargeT0)
check(pendingTouchTracker.touchActive(at: chargeT0.addingTimeInterval(90)), "touchActive updates pending lastSeenAt")
check(pendingTouchTracker.pendingInference?.lastSeenAt == chargeT0.addingTimeInterval(90), "pending lastSeenAt stored on quit")
check(!pendingTouchTracker.touchActive(at: chargeT0.addingTimeInterval(90)), "pending touchActive with same time reports no change")


// MARK: - Charge summary, estimate math and formatting

let fmtEnd = chargeDate(2026, 12, 20, 18, 52)
let fmtSession = ChargeSession(
    startedAt: chargeDate(2026, 12, 20, 18, 30),
    endedAt: fmtEnd,
    batteryBefore: 12,
    batteryAfter: 100,
    isDefinitive: false
)
let fiveHours20 = TimeInterval(5 * 3600 + 20 * 60)
let estimateOK = ChargeMath.estimate(after: fmtSession, currentBattery: 76, at: fmtEnd.addingTimeInterval(fiveHours20))
check(estimateOK.usedSeconds == fiveHours20, "estimate used seconds")
check(estimateOK.dropPercent == 24, "estimate drop percent 100-76")
check(estimateOK.fullRuntimeSeconds == 80000, "estimate full runtime = used * 100 / drop")
check(estimateOK.reason == nil && estimateOK.isAvailable, "estimate available with valid data")

let estimateShort = ChargeMath.estimate(after: fmtSession, currentBattery: 76, at: fmtEnd.addingTimeInterval(4 * 60))
check(estimateShort.fullRuntimeSeconds == nil && estimateShort.reason == .tooShort, "estimate insufficient under 5 minutes")
let estimateNoDrop = ChargeMath.estimate(after: fmtSession, currentBattery: 100, at: fmtEnd.addingTimeInterval(fiveHours20))
check(estimateNoDrop.fullRuntimeSeconds == nil && estimateNoDrop.reason == .noDrop && estimateNoDrop.dropPercent == 0, "estimate insufficient with 0% drop")
let estimateRise = ChargeMath.estimate(
    after: ChargeSession(startedAt: fmtSession.startedAt, endedAt: fmtEnd, batteryBefore: 12, batteryAfter: 50, isDefinitive: false),
    currentBattery: 60,
    at: fmtEnd.addingTimeInterval(fiveHours20)
)
check(estimateRise.fullRuntimeSeconds == nil && estimateRise.reason == .noDrop && estimateRise.dropPercent == -10, "estimate insufficient when battery went up")
let estimateNoAfter = ChargeMath.estimate(
    after: ChargeSession(startedAt: fmtSession.startedAt, endedAt: fmtEnd, batteryBefore: 12, batteryAfter: nil, isDefinitive: false),
    currentBattery: 76,
    at: fmtEnd.addingTimeInterval(fiveHours20)
)
check(estimateNoAfter.fullRuntimeSeconds == nil && estimateNoAfter.reason == .noPostChargeBattery, "estimate insufficient without post-charge battery")
let estimateNoCurrent = ChargeMath.estimate(after: fmtSession, currentBattery: nil, at: fmtEnd.addingTimeInterval(fiveHours20))
check(estimateNoCurrent.fullRuntimeSeconds == nil && estimateNoCurrent.reason == .noCurrentBattery, "estimate insufficient without current battery")
let estimateOld = ChargeMath.estimate(after: fmtSession, currentBattery: 20, at: fmtEnd.addingTimeInterval(15 * 24 * 3600))
check(estimateOld.fullRuntimeSeconds == nil && estimateOld.reason == .tooLong, "estimate insufficient after 14 days")
let estimateActive = ChargeMath.estimate(
    after: ChargeSession(startedAt: fmtEnd, endedAt: nil, batteryBefore: 50, batteryAfter: nil, isDefinitive: true),
    currentBattery: 50,
    at: fmtEnd.addingTimeInterval(600)
)
check(estimateActive.fullRuntimeSeconds == nil && estimateActive.reason == .noCompletedCharge, "estimate rejects active session")

// ChargeSummary phases.
let summaryNone = ChargeSummary.make(sessions: [], activity: nil, currentBattery: 76, at: fmtEnd)
check(summaryNone.phase == .none && summaryNone.insufficientReason == .noCompletedCharge, "summary: no charge history -> none")
let summaryCharging = ChargeSummary.make(
    sessions: [ChargeSession(startedAt: fmtEnd.addingTimeInterval(-1080), endedAt: nil, batteryBefore: 55, batteryAfter: nil, isDefinitive: true)],
    activity: .definitive,
    currentBattery: 55,
    at: fmtEnd
)
check(summaryCharging.phase == .charging && summaryCharging.activity == .definitive, "summary: charging phase + activity")
check(summaryCharging.chargingSeconds == 1080, "summary: charging elapsed seconds since start")
check(summaryCharging.startBattery == 55 && summaryCharging.usedSeconds == nil, "summary: charging start battery and no usage")
let summaryCompleted = ChargeSummary.make(sessions: [fmtSession], activity: nil, currentBattery: 76, at: fmtEnd.addingTimeInterval(fiveHours20))
check(summaryCompleted.phase == .completed, "summary: completed phase")
check(summaryCompleted.usedSeconds == fiveHours20, "summary: used seconds since charge end")
check(summaryCompleted.chargeDurationSeconds == 22 * 60, "summary: charge duration 22 minutes")
check(summaryCompleted.startBattery == 100 && summaryCompleted.dropPercent == 24, "summary: post-charge battery and drop")
check(summaryCompleted.estimatedFullRuntimeSeconds == 80000, "summary: estimated full runtime")
// A stale persisted active session is ignored while no charging is observed.
let staleActive = ChargeSession(startedAt: fmtEnd, endedAt: nil, batteryBefore: 10, batteryAfter: nil, isDefinitive: true)
let summaryStale = ChargeSummary.make(sessions: [fmtSession, staleActive], activity: nil, currentBattery: 76, at: fmtEnd.addingTimeInterval(fiveHours20))
check(summaryStale.phase == .completed && summaryStale.session?.startedAt == fmtSession.startedAt, "summary: stale active session ignored when not charging")
// Inferred dock / full standby without a confirmed tracked session must not
// show an accumulating charging phase: show the last real completed charge.
let summaryInferred = ChargeSummary.make(
    sessions: [fmtSession],
    activity: .inferredDock,
    currentBattery: 76,
    at: fmtEnd.addingTimeInterval(fiveHours20)
)
check(summaryInferred.phase == .completed && summaryInferred.activity == nil, "summary: inferred dock shows last real charge, not charging phase")
check(summaryInferred.session?.startedAt == fmtSession.startedAt && summaryInferred.chargingSeconds == nil, "summary: inferred dock has no fabricated charging elapsed")
let summaryFullStandby = ChargeSummary.make(
    sessions: [fmtSession],
    activity: .fullStandby,
    currentBattery: 76,
    at: fmtEnd.addingTimeInterval(fiveHours20)
)
check(summaryFullStandby.phase == .completed, "summary: full standby shows last real charge")
let summaryInferredEmpty = ChargeSummary.make(sessions: [], activity: .inferredDock, currentBattery: 76, at: fmtEnd.addingTimeInterval(fiveHours20))
check(summaryInferredEmpty.phase == .none, "summary: inferred dock with no history shows no record")
// A live pending dock inference is surfaced as a clearly-marked charging phase
// (start time + elapsed) instead of showing the previous session's usage.
let pendingDockSummaryEntry = ChargePendingInference(
    startedAt: fmtEnd.addingTimeInterval(-600),
    batteryBefore: 60,
    endedAt: nil,
    batteryAfter: nil,
    endedByReconnect: false,
    lastSeenAt: fmtEnd.addingTimeInterval(-5),
    mergeWithLast: false
)
let summaryPending = ChargeSummary.make(
    sessions: [fmtSession],
    activity: .inferredDock,
    currentBattery: nil,
    pendingDock: pendingDockSummaryEntry,
    at: fmtEnd
)
check(summaryPending.phase == .charging && summaryPending.activity == .inferredDock, "summary: pending dock inference shows charging phase")
check(summaryPending.isPendingInference, "summary: pending dock inference is flagged pending")
check(summaryPending.session?.startedAt == fmtEnd.addingTimeInterval(-600) && summaryPending.session?.batteryBefore == 60, "summary: pending session carries start and before battery")
check(summaryPending.chargingSeconds == 600 && summaryPending.usedSeconds == nil, "summary: pending session shows elapsed since link down, not previous usage")
check(summaryPending.startBattery == 60, "summary: pending session start battery is last known before")
var endedPendingEntry = pendingDockSummaryEntry
endedPendingEntry.endedAt = fmtEnd.addingTimeInterval(-5)
let summaryPendingEnded = ChargeSummary.make(
    sessions: [fmtSession],
    activity: .inferredDock,
    currentBattery: nil,
    pendingDock: endedPendingEntry,
    at: fmtEnd
)
check(summaryPendingEnded.phase == .completed && !summaryPendingEnded.isPendingInference, "summary: ended pending (waiting for battery reading) falls back to last real charge")

// End-to-end: sleep artifact is discarded, leaving the real last charge of
// several days ago; usage / battery change / estimate reflect that session
// (not "yesterday" / 18h36m).
let realEnd = chargeDate(2026, 12, 21, 22, 40)
let realSession = ChargeSession(
    startedAt: realEnd.addingTimeInterval(-40 * 60),
    endedAt: realEnd,
    batteryBefore: 15,
    batteryAfter: 100,
    isDefinitive: true
)
let artifact = ChargeSession(
    startedAt: chargeDate(2026, 12, 22, 18, 5),
    endedAt: chargeDate(2026, 12, 23, 18, 42),
    batteryBefore: 55,
    batteryAfter: 35,
    isDefinitive: false
)
let nowAfterCleanup = chargeDate(2026, 12, 24, 16, 42)
let cleanedSummary = ChargeSummary.make(
    sessions: ChargeTracker.sanitize([realSession, artifact]),
    activity: nil,
    currentBattery: 60,
    at: nowAfterCleanup
)
check(cleanedSummary.phase == .completed, "e2e: real charge summary shown after cleanup")
check(cleanedSummary.session?.startedAt == realSession.startedAt && cleanedSummary.session?.endedAt == realEnd, "e2e: last charge is the real session (not yesterday)")
check(cleanedSummary.chargeDurationSeconds == 40 * 60, "e2e: charge duration is the real 40 minutes")
let usedSinceReal = nowAfterCleanup.timeIntervalSince(realEnd)
check(cleanedSummary.usedSeconds == usedSinceReal, "e2e: used time measured from real charge end")
check(cleanedSummary.startBattery == 100 && cleanedSummary.dropPercent == 40, "e2e: battery change 100% -> 60%")
// 3 days / 40% drop => 7.5 days full runtime (within 14-day window).
check(cleanedSummary.estimatedFullRuntimeSeconds == usedSinceReal * 100 / 40, "e2e: estimate derived from real session data")
check(ChargeFormat.relativeDateTime(realEnd, now: nowAfterCleanup, calendar: chargeFixedCalendar) == "12月21日 22:40", "e2e: last charge formats as real date, not yesterday")

// Real-user scenario: dock charge 15% -> 55% over ~24 minutes; right after
// removal the display should show the charge gain (not 55% -> 55%), and the
// used time / estimate should be measured from the confirmed end time.
let realWorldStart = chargeDate(2026, 12, 26, 19, 37, 19)
let realWorldEnd = chargeDate(2026, 12, 26, 20, 1, 24)
let realWorldSession = ChargeSession(
    startedAt: realWorldStart,
    endedAt: realWorldEnd,
    batteryBefore: 15,
    batteryAfter: 55,
    isDefinitive: false,
    lastSeenAt: realWorldEnd,
    endedByReconnect: true
)
let realWorldNow = chargeDate(2026, 12, 26, 20, 4, 24)
let realWorldSummary = ChargeSummary.make(
    sessions: [realWorldSession],
    activity: nil,
    currentBattery: 55,
    at: realWorldNow
)
check(realWorldSummary.phase == .completed, "real-world: completed after dock removal")
check(realWorldSummary.chargeDurationSeconds == 1445, "real-world: charge duration 19:37:19–20:01:24 = 24m05s")
check(realWorldSummary.usedSeconds == 180, "real-world: used time measured from removal")
check(ChargeFormat.batteryChangeDisplay(before: realWorldSummary.session?.batteryBefore, after: realWorldSummary.startBattery, current: realWorldSummary.currentBattery) == "15% → 55%", "real-world: battery change shows 15% → 55% with no post-charge drop")
check(realWorldSummary.dropPercent == 0 && realWorldSummary.estimatedFullRuntimeSeconds == nil, "real-world: no endurance estimate until battery drops")
check(ChargeFormat.chargeSpeedText(before: 15, after: 55, duration: realWorldSummary.chargeDurationSeconds ?? 0) == "15% → 55%（+40%），平均约 100%/小时", "real-world: average charge speed ~100%/hour")
let realWorldLaterNow = chargeDate(2026, 12, 27, 20, 1, 24)
let realWorldLater = ChargeSummary.make(
    sessions: [realWorldSession],
    activity: nil,
    currentBattery: 35,
    at: realWorldLaterNow
)
check(realWorldLater.usedSeconds == 24 * 3600, "real-world: used time after one day")
check(realWorldLater.dropPercent == 20, "real-world: drop 55 -> 35 = 20%")
check(realWorldLater.estimatedFullRuntimeSeconds == 5 * 24 * 3600, "real-world: full-equivalent estimate = 5 days at 20%/day")
check(ChargeFormat.batteryChangeDisplay(before: 15, after: 55, current: 35) == "55% → 35%", "real-world: after drop shows 55% → 35%")

// Formatting (zh_CN, fixed Asia/Shanghai calendar).
let nowForFormat = chargeDate(2026, 12, 20, 20, 0)
check(ChargeFormat.relativeDateTime(chargeDate(2026, 12, 20, 18, 30), now: nowForFormat, calendar: chargeFixedCalendar) == "今天 18:30", "format: today 18:30")
check(ChargeFormat.relativeDateTime(chargeDate(2026, 12, 19, 18, 30), now: nowForFormat, calendar: chargeFixedCalendar) == "昨天 18:30", "format: yesterday 18:30")
check(ChargeFormat.relativeDateTime(chargeDate(2026, 12, 18, 18, 30), now: nowForFormat, calendar: chargeFixedCalendar) == "12月18日 18:30", "format: same-year date")
check(ChargeFormat.relativeDateTime(chargeDate(2025, 12, 18, 18, 30), now: nowForFormat, calendar: chargeFixedCalendar) == "2025年12月18日 18:30", "format: previous-year date")
check(ChargeFormat.absoluteDateTime(chargeDate(2026, 12, 20, 18, 30, 5), calendar: chargeFixedCalendar) == "2026年12月20日 18:30:05", "format: absolute timestamp")
check(ChargeFormat.duration(0) == "不足 1 分钟", "format: <1 minute")
check(ChargeFormat.duration(59) == "不足 1 分钟", "format: 59 seconds rounds down")
check(ChargeFormat.duration(60) == "1 分钟", "format: 1 minute")
check(ChargeFormat.duration(fiveHours20) == "5 小时 20 分", "format: 5 小时 20 分")
check(ChargeFormat.duration(3600) == "1 小时", "format: whole hour")
check(ChargeFormat.duration(25 * 3600) == "1 天 1 小时", "format: days + hours")
check(ChargeFormat.duration(48 * 3600) == "2 天", "format: whole days")
check(ChargeFormat.roundedDuration(80000) == "22 小时 13 分", "format: rounded estimate duration")
check(ChargeFormat.chargeRange(start: chargeDate(2026, 12, 20, 18, 30), end: chargeDate(2026, 12, 20, 18, 52), calendar: chargeFixedCalendar) == "18:30–18:52，共 22 分钟", "format: same-day charge range")
check(ChargeFormat.chargeRange(start: chargeDate(2026, 12, 19, 23, 50), end: chargeDate(2026, 12, 20, 0, 20), calendar: chargeFixedCalendar) == "12月19日 23:50–12月20日 00:20，共 30 分钟", "format: cross-midnight charge range")
check(ChargeFormat.batteryChangeText(after: 100, current: 76) == "100% → 76%", "format: battery change both")
check(ChargeFormat.batteryChangeText(after: 100, current: nil) == "充后 100%", "format: battery change after only")
check(ChargeFormat.batteryChangeText(after: nil, current: 76) == "当前 76%", "format: battery change current only")
check(ChargeFormat.batteryChangeText(after: nil, current: nil) == "—", "format: battery change none")
check(ChargeFormat.batteryChangeDisplay(before: 15, after: 55, current: 55) == "15% → 55%", "format: no post-charge drop shows charge gain")
check(ChargeFormat.batteryChangeDisplay(before: 15, after: 55, current: nil) == "15% → 55%", "format: no live current shows charge gain")
check(ChargeFormat.batteryChangeDisplay(before: 15, after: 55, current: 48) == "55% → 48%", "format: after drop uses post-charge to current")
check(ChargeFormat.batteryChangeDisplay(before: 12, after: 100, current: 76) == "100% → 76%", "format: display keeps after→current for usage")
check(ChargeFormat.batteryChangeDisplay(before: 12, after: 100, current: 100) == "12% → 100%", "format: full charge with no drop shows 12→100")
check(ChargeFormat.batteryChangeDisplay(before: nil, after: 100, current: 100) == "充后 100%", "format: equal after/current without before shows 充后")
check(ChargeFormat.batteryChangeDisplay(before: 100, after: 100, current: 100) == "充后 100%", "format: unchanged battery shows 充后")
check(ChargeFormat.batteryChangeDisplay(before: nil, after: nil, current: 76) == "当前 76%", "format: display falls back to current")
check(ChargeFormat.batteryChangeDisplay(before: nil, after: nil, current: nil) == "—", "format: display falls back to dash")
check(ChargeFormat.chargeSpeedText(before: 15, after: 55, duration: 24 * 60) == "15% → 55%（+40%），平均约 100%/小时", "format: charge speed text +40% in 24 min")
check(ChargeFormat.chargeSpeedText(before: 50, after: 51, duration: 3600) == "50% → 51%（+1%），平均约 1.0%/小时", "format: sub-10 charge speed keeps one decimal")
check(ChargeFormat.chargeSpeedText(before: nil, after: 55, duration: 600) == nil, "format: no speed without before battery")
check(ChargeFormat.chargeSpeedText(before: 55, after: 55, duration: 600) == nil, "format: no speed without gain")
check(ChargeFormat.chargeSpeedText(before: 15, after: 55, duration: 0) == nil, "format: no speed with zero duration")
check(ChargeFormat.estimateText(nil) == "数据不足", "format: no estimate -> 数据不足")
check(ChargeFormat.estimateText(80000) == "约 22 小时 13 分（估算）", "format: estimate text")

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
