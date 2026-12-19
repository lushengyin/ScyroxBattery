import SwiftUI

struct PopoverView: View {
    @ObservedObject var model: AppModel

    private var state: DeviceState { model.state }

    private var displaySymbol: String {
        if state.charging && state.hasBatteryReading {
            return "battery.100.bolt"
        }
        return BatteryIcon.symbolName(percent: state.battery, connected: state.hasBatteryReading)
    }

    private var displayBattery: String {
        guard state.hasBatteryReading, let value = state.battery else { return "—" }
        return "\(value)%"
    }

    private var accentColor: Color {
        guard state.hasBatteryReading, let value = state.battery else { return .secondary }
        if state.charging { return .green }
        if value <= 20 { return .red }
        return .primary
    }

    private var statusLine: String {
        guard state.receiverConnected else { return "接收器未连接" }
        guard state.mouseConnected else { return "鼠标未连接" }
        if state.charging { return "充电中 · USB 供电" }
        if state.usbPower { return "USB 供电" }
        return "已连接 · 未充电"
    }

    private var lastUpdateText: String {
        guard let date = state.lastUpdate else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.launchAtLogin },
            set: { newValue in model.setLaunchAtLogin(newValue) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            details
            if let error = state.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Divider()
            controls
            loginItem
        }
        .padding(16)
        .frame(width: 310)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: displaySymbol)
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(accentColor)
                .frame(width: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayBattery)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(state.hasBatteryReading ? Color.primary : Color.secondary)
                Text(statusLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var details: some View {
        VStack(spacing: 7) {
            infoRow("电池电量", displayBattery)
            infoRow("充电状态", chargingText)
            infoRow("USB 供电", usbPowerText)
            infoRow("鼠标连接", state.receiverConnected ? (state.mouseConnected ? "已连接" : "未连接") : "—")
            infoRow("接收器", state.receiverConnected ? "已连接" : "未连接")
            infoRow("上次更新", lastUpdateText)
            if let vid = state.mouseVID, let pid = state.mousePID, state.mouseConnected {
                infoRow("鼠标设备", String(format: "0x%04X:0x%04X", vid, pid))
            }
            if let serial = state.receiverSerial, !serial.isEmpty {
                infoRow("接收器序列号", serial)
            }
        }
    }

    private var chargingText: String {
        guard state.hasBatteryReading else { return "—" }
        return state.charging ? "充电中" : "未充电"
    }

    private var usbPowerText: String {
        guard state.hasBatteryReading else { return "—" }
        return state.usbPower ? "已连接" : "未连接"
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .monospacedDigit()
        }
        .font(.system(size: 13))
    }

    private var controls: some View {
        HStack {
            Button {
                model.refresh()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)

            Spacer()

            Button("退出") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .controlSize(.regular)
    }

    private var loginItem: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("开机自动启动", isOn: launchAtLoginBinding)
                .font(.system(size: 13))
                .onAppear {
                    model.refreshLaunchAtLogin()
                }
            if let message = model.launchAtLoginMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}
