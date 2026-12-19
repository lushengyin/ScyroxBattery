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

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
