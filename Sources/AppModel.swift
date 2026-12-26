import Foundation
import AppKit
import ServiceManagement

final class AppModel: ObservableObject {
    @Published var state = DeviceState()
    @Published var chargeSessions: [ChargeSession] = []
    @Published var pendingChargeInference: ChargePendingInference?
    @Published var launchAtLogin = false
    @Published var launchAtLoginMessage: String?

    let hid: HIDController
    /// Debug/verification hook: `SCYROX_BATTERY_DEMO_STATE=connected|charging|docked|inferred|full|disconnected|low|refreshing|receiver-off`
    /// renders a fixed state (with deterministic demo charge history) without
    /// a mouse attached; used for preview screenshots.
    private let demoStateName: String?

    init() {
        let demo = ProcessInfo.processInfo.environment["SCYROX_BATTERY_DEMO_STATE"]
        let demoState = demo.flatMap { AppModel.makeDemoState($0) }
        demoStateName = demoState == nil ? nil : demo
        // Demo renders must not pollute the real persisted charge history.
        hid = HIDController(chargeTrackingEnabled: demoState == nil)
        hid.onChange = { [weak self] newState in
            guard let self, self.demoStateName == nil else { return }
            self.state = newState
        }
        hid.onChargeChange = { [weak self] sessions, pending in
            guard let self, self.demoStateName == nil else { return }
            self.chargeSessions = sessions
            self.pendingChargeInference = pending
        }
        if let demo, let demoState {
            state = demoState
            chargeSessions = AppModel.makeDemoChargeSessions(demo, now: Date())
            pendingChargeInference = nil
        } else {
            chargeSessions = hid.chargeSessions
            pendingChargeInference = hid.chargePendingInference
        }
        refreshLaunchAtLogin()
    }

    /// Deterministic demo charge history relative to `now` so preview
    /// screenshots show populated (and deterministic) 充电与续航 states.
    private static func makeDemoChargeSessions(_ name: String, now: Date) -> [ChargeSession] {
        switch name.lowercased() {
        case "connected", "refreshing":
            let ended = now.addingTimeInterval(-(5 * 3600 + 20 * 60))
            let started = ended.addingTimeInterval(-(22 * 60))
            return [
                ChargeSession(
                    startedAt: started,
                    endedAt: ended,
                    batteryBefore: 12,
                    batteryAfter: 100,
                    isDefinitive: false,
                    lastSeenAt: ended
                )
            ]
        case "low":
            let ended = now.addingTimeInterval(-(9 * 3600 + 40 * 60))
            let started = ended.addingTimeInterval(-(25 * 60))
            return [
                ChargeSession(
                    startedAt: started,
                    endedAt: ended,
                    batteryBefore: 8,
                    batteryAfter: 100,
                    isDefinitive: false,
                    lastSeenAt: ended
                )
            ]
        case "charging":
            let started = now.addingTimeInterval(-(18 * 60))
            return [
                ChargeSession(
                    startedAt: started,
                    endedAt: nil,
                    batteryBefore: 55,
                    batteryAfter: nil,
                    isDefinitive: true,
                    lastSeenAt: now
                )
            ]
        case "docked", "inferred":
            let started = now.addingTimeInterval(-(25 * 60))
            return [
                ChargeSession(
                    startedAt: started,
                    endedAt: nil,
                    batteryBefore: 60,
                    batteryAfter: nil,
                    isDefinitive: false,
                    lastSeenAt: now
                )
            ]
        case "full", "dock-full", "full-standby":
            let started = now.addingTimeInterval(-(35 * 60))
            return [
                ChargeSession(
                    startedAt: started,
                    endedAt: nil,
                    batteryBefore: 100,
                    batteryAfter: nil,
                    isDefinitive: false,
                    lastSeenAt: now
                )
            ]
        case "disconnected":
            let ended = now.addingTimeInterval(-(22 * 3600 + 15 * 60))
            let started = ended.addingTimeInterval(-(38 * 60))
            return [
                ChargeSession(
                    startedAt: started,
                    endedAt: ended,
                    batteryBefore: 15,
                    batteryAfter: 100,
                    isDefinitive: false,
                    lastSeenAt: ended
                )
            ]
        default:
            return []
        }
    }

    private static func makeDemoState(_ name: String) -> DeviceState? {
        var state = DeviceState()
        state.receiverConnected = true
        state.receiverPID = 8
        state.receiverSerial = "AA26110217193"
        state.lastUpdate = Date()
        switch name.lowercased() {
        case "connected":
            state.mouseConnected = true
            state.battery = 76
            state.mouseVID = 0x395A
            state.mousePID = 0x0009
        case "charging":
            state.mouseConnected = true
            state.battery = 68
            state.charging = true
            state.usbPower = true
            state.mouseVID = 0x395A
            state.mousePID = 0x0009
        case "docked", "inferred":
            // Inferred dock charging: wireless link down, last known battery
            // below 100, real charging signal unavailable.
            state.mouseConnected = false
            state.lastKnownBattery = 60
            state.inferredDockCharging = true
        case "full", "dock-full", "full-standby":
            // Quiet full-battery standby on the dock: wireless link down and
            // last known battery 100 (counts as an inferred charge session).
            state.mouseConnected = false
            state.lastKnownBattery = 100
            state.inferredDockCharging = false
        case "disconnected":
            state.mouseConnected = false
        case "low":
            state.mouseConnected = true
            state.battery = 12
            state.mouseVID = 0x395A
            state.mousePID = 0x0009
        case "refreshing":
            state.mouseConnected = true
            state.battery = 45
            state.mouseVID = 0x395A
            state.mousePID = 0x0009
            state.isRefreshing = true
        case "receiver-off":
            state = DeviceState()
        default:
            return nil
        }
        return state
    }

    func refresh() {
        if demoStateName != nil {
            guard !state.isRefreshing else { return }
            state.isRefreshing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.state.isRefreshing = false
            }
            return
        }
        hid.refreshNow()
    }

    func stop() {
        hid.stop()
    }

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            launchAtLogin = true
            launchAtLoginMessage = nil
        case .requiresApproval:
            launchAtLogin = false
            launchAtLoginMessage = "需要在“系统设置 → 通用 → 登录项”中允许"
        default:
            launchAtLogin = false
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginMessage = nil
        } catch {
            launchAtLoginMessage = "设置失败：\(error.localizedDescription)"
        }
        refreshLaunchAtLogin()
    }
}
