import Foundation
import AppKit
import ServiceManagement

final class AppModel: ObservableObject {
    @Published var state = DeviceState()
    @Published var launchAtLogin = false
    @Published var launchAtLoginMessage: String?

    let hid: HIDController

    init() {
        hid = HIDController()
        hid.onChange = { [weak self] newState in
            self?.state = newState
        }
        refreshLaunchAtLogin()
    }

    func refresh() {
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
