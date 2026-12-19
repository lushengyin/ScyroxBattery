import Foundation
import AppKit
import ServiceManagement

final class AppModel: ObservableObject {
    @Published var state = DeviceState()
    @Published var launchAtLogin = false
    @Published var launchAtLoginMessage: String?

    let hid: HIDController
    /// Debug/verification hook: `SCYROX_BATTERY_DEMO_STATE=connected|charging|docked|disconnected|low|refreshing|receiver-off`
    /// renders a fixed state without a mouse attached (used for preview screenshots).
    private let demoStateName: String?

    init() {
        let demo = ProcessInfo.processInfo.environment["SCYROX_BATTERY_DEMO_STATE"]
        demoStateName = demo
        hid = HIDController()
        hid.onChange = { [weak self] newState in
            guard let self, self.demoStateName == nil else { return }
            self.state = newState
        }
        if let demo, let demoState = AppModel.makeDemoState(demo) {
            state = demoState
        }
        refreshLaunchAtLogin()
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
