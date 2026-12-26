import SwiftUI
import AppKit

// MARK: - Palette

/// Shared colour tokens for the popover. The hero card keeps the app icon's
/// near-black + acid-lime identity in both appearances; everything around it
/// adapts to the system light/dark material.
private enum Palette {
    static func hex(_ value: UInt32, opacity: Double = 1) -> Color {
        Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: opacity
        )
    }

    static let limeBright = hex(0xD4FF7E)
    static let lime = hex(0xA8F03C)
    static let limeCore = hex(0x74D01E)
    static let limeDeep = hex(0x5EAE16)
    static let green = hex(0x4BE58A)
    static let blue = hex(0x4FA8FF)
    static let teal = hex(0x32C9B5)
    static let amber = hex(0xFFB23F)
    static let red = hex(0xFF5F52)
    static let purple = hex(0x9E90FF)
    static let gray = hex(0x9AA0A8)
}

private extension Color {
    /// System label colour with explicit opacity, adapted to the appearance.
    static func label(_ scheme: ColorScheme, _ opacity: Double) -> Color {
        Color.primary.opacity(scheme == .dark ? opacity : min(1, opacity + 0.06))
    }
}

// MARK: - Root popover

struct PopoverView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    private var state: DeviceState { model.state }
    private var isDark: Bool { colorScheme == .dark }

    private var hasReading: Bool { state.hasBatteryReading }
    private var inferred: Bool { state.hasInferredDockCharging }
    /// Offline with a last known 100%: quiet "可能已充满（推测）" standby.
    private var fullStandby: Bool { state.hasLastKnownFullBattery }
    private var showingLastKnown: Bool { state.isShowingLastKnownBattery }
    private var displayBattery: Int? { state.displayBattery }
    private var hasDisplayBattery: Bool { displayBattery != nil }

    private var batteryNumber: String {
        guard let value = displayBattery else { return "—" }
        return "\(value)"
    }

    private var statusLine: String {
        guard state.receiverConnected else { return "接收器未连接" }
        if state.charging { return "充电中 · USB 供电" }
        if inferred { return "可能正在充电（推测）" }
        if fullStandby { return "可能已充满（推测）" }
        guard state.mouseConnected else { return "鼠标未连接" }
        if state.usbPower { return "USB 供电" }
        return "已连接 · 未充电"
    }

    private var statusTone: StatusPill.Tone {
        guard state.receiverConnected else { return .inactive }
        if state.charging { return .charging }
        if inferred { return .inferred }
        if fullStandby { return .inactive }
        guard state.mouseConnected else { return .inactive }
        if let value = state.battery, value <= 20 { return .low }
        return .connected
    }

    private var heroAccent: Color {
        if hasReading && state.charging { return Palette.green }
        if inferred { return Palette.lime.opacity(0.62) }
        if fullStandby { return Palette.lime.opacity(0.45) }
        guard hasReading else { return Palette.gray }
        if let value = state.battery, value <= 20 { return Palette.red }
        return Palette.lime
    }

    private var batteryRowTint: Color {
        if hasReading {
            if state.charging { return Palette.green }
            if let value = state.battery, value <= 20 { return Palette.red }
            return Palette.lime
        }
        if inferred { return Palette.lime }
        if fullStandby { return Palette.lime.opacity(0.85) }
        return Palette.gray
    }

    private var lastUpdateText: String {
        guard let date = state.lastUpdate else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private var chargingText: String {
        if state.charging { return "充电中" }
        if hasReading { return "未充电" }
        if inferred { return "可能正在充电（推测）" }
        if fullStandby { return "可能已充满（推测）" }
        return "—"
    }

    private var batteryValueText: String {
        guard let value = displayBattery else { return "—" }
        return state.isShowingLastKnownBattery ? "\(value)%（上次）" : "\(value)%"
    }

    private var lastKnownRecordedText: String {
        guard let readAt = state.lastKnownBatteryAt else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return "，记录于 \(formatter.string(from: readAt))"
    }

    private var inferredChargingHint: String? {
        guard inferred else { return nil }
        return "鼠标无线已断开且上次电量未满，可能正在接收器充电座充电（推测）\(lastKnownRecordedText)"
    }

    private var fullStandbyHint: String? {
        guard fullStandby else { return nil }
        return "鼠标无线已断开，上次电量为 100%（已满），可能已充满或正在充电座充电（推测）\(lastKnownRecordedText)"
    }

    private var lastKnownBatteryHelp: String? {
        if inferred { return "无线断开前的最后一次电量读数，并非实时值\(lastKnownRecordedText)" }
        if fullStandby { return "无线断开前的最后一次电量读数（已满），并非实时值\(lastKnownRecordedText)" }
        return nil
    }

    private var usbPowerText: String {
        guard hasReading else { return "—" }
        return state.usbPower ? "已连接" : "未连接"
    }

    private var mouseText: String {
        guard state.receiverConnected else { return "—" }
        return state.mouseConnected ? "已连接" : "未连接"
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.launchAtLogin },
            set: { newValue in model.setLaunchAtLogin(newValue) }
        )
    }

    private func tint(_ color: Color) -> Color {
        // Slightly deepen bright tints for contrast on the light surface.
        if isDark { return color }
        switch color {
        case Palette.lime, Palette.limeBright, Palette.limeCore:
            return Palette.limeDeep
        default:
            return color
        }
    }

    var body: some View {
        ZStack {
            PopoverBackground()
            backgroundTint
            VStack(alignment: .leading, spacing: 10) {
                header
                heroCard
                statusSection
                chargeSection
                deviceSection
                if let error = state.lastError {
                    errorBanner(error)
                }
                loginItem
            }
            .padding(.horizontal, 14)
            .padding(.top, 11)
            .padding(.bottom, 12)
        }
        .frame(width: 340)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: state.mouseConnected)
        .animation(.easeInOut(duration: 0.25), value: state.inferredDockCharging)
        .animation(.easeInOut(duration: 0.25), value: state.receiverConnected)
        .animation(.easeInOut(duration: 0.2), value: state.lastError)
    }

    private var backgroundTint: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Palette.hex(0x1D1F1C).opacity(0.93), Palette.hex(0x131513).opacity(0.94)]
                    : [Palette.hex(0xF4F6F1).opacity(0.94), Palette.hex(0xEDF0EB).opacity(0.92)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Palette.lime.opacity(isDark ? 0.055 : 0.045), .clear],
                center: .init(x: 0.88, y: 0.02),
                startRadius: 0,
                endRadius: 190
            )
        }
        .ignoresSafeArea()
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint(Palette.lime))
            Text("SCYROX")
                .font(.system(size: 11, weight: .heavy))
                .tracking(1.4)
                .foregroundStyle(Color.label(colorScheme, 0.92))
                .accessibilityLabel("SCYROX 鼠标电量")
            Spacer(minLength: 4)
            RefreshButton(isRefreshing: state.isRefreshing, colorScheme: colorScheme) {
                model.refresh()
            }
            QuitButton(colorScheme: colorScheme)
        }
        .frame(height: 24)
    }

    // MARK: Hero

    private var heroCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Palette.hex(0x202A18), Palette.hex(0x0D110A), Palette.hex(0x090B07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            GeometryReader { geo in
                RadialGradient(
                    colors: [heroAccent.opacity(hasReading ? 0.24 : (inferred ? 0.14 : 0.08)), heroAccent.opacity(0)],
                    center: .init(x: 0.14, y: 0.62),
                    startRadius: 0,
                    endRadius: geo.size.width * 0.62
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            RadialGradient(
                colors: [Palette.hex(0x2FD6A0).opacity(0.09), .clear],
                center: .init(x: 0.92, y: 0.0),
                startRadius: 0,
                endRadius: 150
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(showingLastKnown ? "上次电量" : "鼠标电量")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(hasDisplayBattery ? (showingLastKnown ? 0.52 : 0.58) : 0.42))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 6)
                    StatusPill(text: statusLine, tone: statusTone)
                }
                HStack(alignment: .center, spacing: 12) {
                    MouseGlyph(
                        percent: displayBattery,
                        charging: state.charging && hasReading,
                        inferredCharging: inferred,
                        active: hasDisplayBattery
                    )
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                        Text(batteryNumber)
                            .font(.system(size: hasDisplayBattery ? (showingLastKnown ? 36 : 40) : 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        if hasDisplayBattery {
                            Text("%")
                                .font(.system(size: 18, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(showingLastKnown ? 0.36 : 0.52))
                        }
                    }
                    .foregroundStyle(
                        hasDisplayBattery
                            ? (showingLastKnown ? Color.white.opacity(0.74) : Color.white)
                            : Color.white.opacity(0.32)
                    )
                    .contentTransitionCompat()
                    .animation(.easeInOut(duration: 0.3), value: batteryNumber)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.05), Color.white.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .shadow(color: Color.black.opacity(isDark ? 0.35 : 0.14), radius: 10, y: 4)
    }

    // MARK: Sections

    private var statusSection: some View {
        sectionCard(title: "状态") {
            InfoRow(
                icon: BatteryIcon.symbolName(percent: displayBattery, connected: hasDisplayBattery),
                tint: tint(batteryRowTint),
                title: "电池电量",
                value: batteryValueText,
                muted: !hasDisplayBattery,
                helpText: lastKnownBatteryHelp
            )
            InfoRow(
                icon: (hasReading && state.charging) ? "bolt.fill" : (inferred ? "bolt" : "bolt.fill"),
                tint: tint((hasReading && state.charging) ? Palette.lime : (inferred ? Palette.lime : (fullStandby ? Palette.lime.opacity(0.85) : Palette.gray))),
                title: "充电状态",
                value: chargingText,
                muted: !(hasReading || inferred) && !fullStandby,
                helpText: inferredChargingHint ?? fullStandbyHint
            )
            InfoRow(
                icon: "powerplug.fill",
                tint: tint(hasReading && state.usbPower ? Palette.blue : Palette.gray),
                title: "USB 供电",
                value: usbPowerText,
                muted: !hasReading || !state.usbPower
            )
            InfoRow(
                icon: "computermouse.fill",
                tint: tint(state.receiverConnected && state.mouseConnected ? Palette.blue : Palette.gray),
                title: "鼠标连接",
                value: mouseText,
                muted: !state.receiverConnected || !state.mouseConnected
            )
            InfoRow(
                icon: "dot.radiowaves.left.and.right",
                tint: tint(state.receiverConnected ? Palette.teal : Palette.gray),
                title: "接收器",
                value: state.receiverConnected ? "已连接" : "未连接",
                muted: !state.receiverConnected,
                showDivider: false
            )
        }
    }

    private var chargeSection: some View {
        TimelineView(.periodic(from: Date(), by: 30)) { context in
            chargeSectionContent(now: context.date)
        }
    }

    @ViewBuilder
    private func chargeSectionContent(now: Date) -> some View {
        let summary = ChargeSummary.make(
            sessions: model.chargeSessions,
            activity: ChargeActivity.current(for: state),
            currentBattery: state.hasBatteryReading ? state.battery : nil,
            pendingDock: model.pendingChargeInference,
            at: now
        )
        sectionCard(title: "充电与续航") {
            switch summary.phase {
            case .charging:
                chargingChargeRows(summary, now: now)
            case .completed:
                completedChargeRows(summary, now: now)
            case .none:
                InfoRow(
                    icon: "clock",
                    tint: tint(Palette.gray),
                    title: "上次充电",
                    value: "暂无记录",
                    muted: true,
                    showDivider: false,
                    helpText: "完成一次充电（鼠标离开充电座或停止充电）后，会自动记录充电时间、已用时长与续航估算"
                )
            }
        }
    }

    @ViewBuilder
    private func chargingChargeRows(_ summary: ChargeSummary, now: Date) -> some View {
        let isDefinitive = summary.activity?.isDefinitive == true
        let isPending = summary.isPendingInference
        let startText = summary.session.map {
            ChargeFormat.relativeDateTime($0.startedAt, now: now)
        } ?? "—"
        let elapsedText = summary.chargingSeconds.map {
            ChargeFormat.duration($0)
        } ?? "—"
        let sourceText = isPending ? "底座充电（推测，待确认）" : chargeSourceText(summary.activity)
        let startHelp: String = {
            guard let session = summary.session else { return "尚未检测到充电开始时间" }
            let source = isPending ? "底座充电推断（待鼠标唤醒后确认电量上升）" : (session.isDefinitive ? "真实充电信号" : "推测（无线已断开）")
            return "开始于 \(ChargeFormat.absoluteDateTime(session.startedAt))（本地时间）· 来源：\(source)"
        }()
        let chargingTitle: String = {
            if isPending { return "可能正在充电…" }
            return summary.activity == .fullStandby ? "可能已充满…" : "充电中…"
        }()
        let elapsedHelp: String = isPending
            ? "从无线断开开始计时；鼠标无线断开期间无法读取实时电量，唤醒后电量确实上升且时长合理才写入充电记录，休眠/闲置会被丢弃"
            : "从开始充电到现在经过的时间"
        InfoRow(
            icon: isDefinitive ? "bolt.fill" : "bolt",
            tint: tint(isDefinitive ? Palette.green : Palette.lime),
            title: "本次充电",
            value: chargingTitle,
            helpText: startHelp
        )
        InfoRow(
            icon: "clock",
            tint: tint(Palette.purple),
            title: "开始充电",
            value: startText,
            muted: summary.session == nil,
            helpText: summary.session.map { "本次充电开始于 \(ChargeFormat.absoluteDateTime($0.startedAt))" }
        )
        InfoRow(
            icon: "hourglass",
            tint: tint(Palette.teal),
            title: "已充时长",
            value: elapsedText,
            muted: summary.chargingSeconds == nil,
            helpText: elapsedHelp
        )
        InfoRow(
            icon: "powerplug.fill",
            tint: tint(isDefinitive ? Palette.blue : Palette.lime.opacity(0.85)),
            title: "充电方式",
            value: sourceText,
            muted: summary.activity == nil,
            showDivider: false,
            helpText: chargeActivityHelp(summary.activity)
        )
    }

    private func chargeSourceText(_ activity: ChargeActivity?) -> String {
        switch activity {
        case .definitive: return "USB 供电"
        case .inferredDock: return "底座充电（推测）"
        case .fullStandby: return "满电待机（推测）"
        case nil: return "—"
        }
    }

    private func chargeActivityHelp(_ activity: ChargeActivity?) -> String? {
        switch activity {
        case .definitive:
            return "鼠标上报了真实充电信号（设备卡片 byte[5] == 1 或 0x20 通知）"
        case .inferredDock:
            return "鼠标无线已断开且上次电量未满，可能正在接收器充电座充电（推测）；无线断开期间协议不上报实时电量，鼠标重新连接后电量确实上升才会确认本次充电记录"
        case .fullStandby:
            return "鼠标无线已断开且上次电量为 100%，可能已充满或正在充电座充电（推测）"
        case nil:
            return nil
        }
    }

    @ViewBuilder
    private func completedChargeRows(_ summary: ChargeSummary, now: Date) -> some View {
        if let session = summary.session, let endedAt = session.endedAt {
            let lastChargeText = ChargeFormat.relativeDateTime(endedAt, now: now)
            let usedSeconds = summary.usedSeconds ?? 0
            let durationText = ChargeFormat.chargeRange(start: session.startedAt, end: endedAt)
            let source = session.isDefinitive ? "真实充电信号" : "底座充电（推测）"
            let speedHelp = ChargeFormat.chargeSpeedText(
                before: session.batteryBefore,
                after: session.batteryAfter,
                duration: summary.chargeDurationSeconds ?? 0
            )
            let lastChargeHelp = "充电结束于 \(ChargeFormat.absoluteDateTime(endedAt))（本地时间）· 充电时段 \(durationText) · 来源：\(source)" + (speedHelp.map { " · \($0)" } ?? "")
            let changeText = ChargeFormat.batteryChangeDisplay(
                before: session.batteryBefore,
                after: session.batteryAfter,
                current: summary.currentBattery
            )
            let changeHelp: String = {
                if session.batteryAfter == nil {
                    return "尚未收到充电结束后的有效电量读数（唤醒瞬间的 99% 瞬态读数会被忽略）"
                }
                let beforePart = session.batteryBefore.map { "充电前 \($0)% → " } ?? ""
                if let current = summary.currentBattery {
                    return "\(beforePart)充后 \(session.batteryAfter!)%，当前 \(current)%"
                }
                return "\(beforePart)充后 \(session.batteryAfter!)%（当前鼠标未联网，无实时电量）"
            }()
            let estimateText = ChargeFormat.estimateText(summary.estimatedFullRuntimeSeconds)
            let estimateHelp: String = {
                if let runtime = summary.estimatedFullRuntimeSeconds, let drop = summary.dropPercent {
                    return "按已使用 \(ChargeFormat.duration(usedSeconds)) 耗电 \(drop)% 线性估算满电可用约 \(ChargeFormat.roundedDuration(runtime))；仅为粗略估算，实际续航随使用强度变化"
                }
                return ChargeFormat.insufficientEstimateHelp(summary.insufficientReason)
            }()
            InfoRow(
                icon: "clock",
                tint: tint(Palette.lime),
                title: "上次充电",
                value: lastChargeText,
                helpText: lastChargeHelp
            )
            InfoRow(
                icon: "timer",
                tint: tint(Palette.teal),
                title: "充电时长",
                value: durationText,
                helpText: "上次充电从开始到结束的时长（结束时间为鼠标离开充电座或停止充电的时间）" + (speedHelp.map { "；\($0)" } ?? "")
            )
            InfoRow(
                icon: "hourglass",
                tint: tint(Palette.purple),
                title: "已使用",
                value: ChargeFormat.duration(usedSeconds),
                helpText: "自上次充电结束（\(lastChargeText)）起经过的时间"
            )
            InfoRow(
                icon: "battery.75",
                tint: tint(batteryRowTint),
                title: "电量变化",
                value: changeText,
                muted: session.batteryAfter == nil && summary.currentBattery == nil,
                helpText: changeHelp
            )
            InfoRow(
                icon: "speedometer",
                tint: tint(summary.estimatedFullRuntimeSeconds == nil ? Palette.gray : Palette.lime),
                title: "续航估算",
                value: estimateText,
                muted: summary.estimatedFullRuntimeSeconds == nil,
                showDivider: false,
                helpText: estimateHelp
            )
        }
    }

    private var deviceSection: some View {
        let showsMouseDevice = state.mouseConnected && state.mouseVID != nil && state.mousePID != nil
        let serial = state.receiverSerial ?? ""
        let showsSerial = !serial.isEmpty
        return sectionCard(title: "设备信息") {
            InfoRow(
                icon: "clock",
                tint: tint(Palette.purple),
                title: "上次更新",
                value: lastUpdateText,
                muted: state.lastUpdate == nil,
                showDivider: showsMouseDevice || showsSerial
            )
            if showsMouseDevice, let vid = state.mouseVID, let pid = state.mousePID {
                InfoRow(
                    icon: "cpu",
                    tint: tint(Palette.blue),
                    title: "鼠标设备",
                    value: String(format: "0x%04X:0x%04X", vid, pid),
                    monospaced: true,
                    showDivider: showsSerial
                )
            }
            if showsSerial {
                InfoRow(
                    icon: "barcode",
                    tint: tint(Palette.teal),
                    title: "接收器序列号",
                    value: serial,
                    monospaced: true,
                    showDivider: false
                )
            }
        }
    }

    private func sectionCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(Color.label(colorScheme, 0.58))
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.062) : Color.white.opacity(0.86))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isDark ? Color.white.opacity(0.085) : Color.black.opacity(0.06),
                        lineWidth: 0.5
                    )
            )
            .shadow(
                color: Color.black.opacity(isDark ? 0.22 : 0.055),
                radius: 6,
                y: 1.5
            )
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.amber)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(Color.label(colorScheme, 0.82))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.amber.opacity(isDark ? 0.13 : 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Palette.amber.opacity(0.25), lineWidth: 0.5)
        )
    }

    // MARK: Login item

    private var loginItem: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                IconChip(icon: "play.circle", tint: tint(Palette.lime), colorScheme: colorScheme)
                Text("开机自动启动")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.label(colorScheme, 0.88))
                Spacer(minLength: 8)
                Toggle("", isOn: launchAtLoginBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(Palette.limeDeep)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.062) : Color.white.opacity(0.86))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isDark ? Color.white.opacity(0.085) : Color.black.opacity(0.06),
                        lineWidth: 0.5
                    )
            )
            .shadow(color: Color.black.opacity(isDark ? 0.22 : 0.055), radius: 6, y: 1.5)

            if let message = model.launchAtLoginMessage {
                Text(message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.amber)
                    .padding(.leading, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            model.refreshLaunchAtLogin()
        }
    }
}

private extension View {
    /// Numeric transition is macOS 14+; on macOS 13 the surrounding
    /// `.animation(...)` cross-fades the value instead.
    @ViewBuilder
    func contentTransitionCompat() -> some View {
        if #available(macOS 14.0, *) {
            self.contentTransition(.numericText())
        } else {
            self
        }
    }

    @ViewBuilder
    func optionalHelp(_ text: String?) -> some View {
        if let text, !text.isEmpty {
            self.help(text)
        } else {
            self
        }
    }
}

// MARK: - Background material

private struct PopoverBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Hero components

private struct StatusPill: View {
    enum Tone {
        case connected, charging, inferred, low, inactive
    }

    let text: String
    let tone: Tone

    private var dotColor: Color {
        switch tone {
        case .connected: return Palette.lime
        case .charging: return Palette.green
        case .inferred: return Palette.lime.opacity(0.78)
        case .low: return Palette.red
        case .inactive: return Palette.gray
        }
    }

    private var textOpacity: Double {
        switch tone {
        case .inactive: return 0.55
        case .inferred: return 0.80
        default: return 0.88
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
                .shadow(color: dotColor.opacity(tone == .inactive ? 0 : 0.85), radius: 3)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(textOpacity))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(Color.white.opacity(tone == .inactive ? 0.055 : (tone == .inferred ? 0.06 : 0.085))))
        .overlay(
            Capsule().strokeBorder(
                tone == .inferred ? Palette.lime.opacity(0.36) : Color.white.opacity(0.10),
                style: StrokeStyle(lineWidth: 0.6, dash: tone == .inferred ? [3, 2.5] : [])
            )
        )
        .animation(.easeInOut(duration: 0.25), value: tone)
        .animation(.easeInOut(duration: 0.2), value: text)
    }
}

private struct MouseGlyph: View {
    let percent: Int?
    let charging: Bool
    var inferredCharging: Bool = false
    let active: Bool

    private let bodySize = CGSize(
        width: MouseGlyphGeometry.designSize.width,
        height: MouseGlyphGeometry.designSize.height
    )

    private var fraction: CGFloat {
        guard active, let percent else { return 0 }
        return CGFloat(max(0, min(100, percent))) / 100
    }

    private var isLow: Bool {
        active && !inferredCharging && (percent ?? 100) <= 20
    }

    private var fillColors: [Color] {
        if inferredCharging {
            // Muted lime: a guess, not the definitive green charging fill.
            return [Palette.limeBright.opacity(0.62), Palette.lime.opacity(0.62), Palette.limeCore.opacity(0.56)]
        }
        if isLow { return [Palette.hex(0xFFA66E), Palette.red] }
        if charging { return [Palette.hex(0xDEFFA6), Palette.hex(0x74F28A), Palette.hex(0x30D96E)] }
        return [Palette.limeBright, Palette.lime, Palette.limeCore]
    }

    private var boltColor: Color {
        if isLow { return Palette.hex(0xFFC08A) }
        if charging { return Palette.hex(0x6BF58A) }
        return Palette.lime
    }

    private var outlineColor: Color {
        active ? Color.white.opacity(inferredCharging ? 0.30 : 0.38) : Color.white.opacity(0.15)
    }

    private var wheelColors: [Color] {
        if !active { return [Color.white.opacity(0.20), Color.white.opacity(0.10)] }
        if inferredCharging { return [Palette.limeBright.opacity(0.75), Palette.lime.opacity(0.62)] }
        if isLow { return [Palette.hex(0xFFC08A), Palette.red] }
        if charging { return [Palette.hex(0xDEFFA6), Palette.hex(0x74F28A)] }
        return [Palette.limeBright, Palette.lime]
    }

    private var glowColor: Color {
        guard active else { return .clear }
        if inferredCharging { return Palette.lime.opacity(0.20) }
        if isLow { return Palette.red.opacity(0.30) }
        if charging { return Palette.green.opacity(0.32) }
        return Palette.lime.opacity(0.30)
    }

    private func scaledX(_ value: CGFloat) -> CGFloat {
        value / MouseGlyphGeometry.designSize.width * bodySize.width
    }

    private func scaledY(_ value: CGFloat) -> CGFloat {
        value / MouseGlyphGeometry.designSize.height * bodySize.height
    }

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            mouseBody
            boltSlot
        }
        .frame(height: bodySize.height, alignment: .top)
        .accessibilityHidden(true)
    }

    private var mouseBody: some View {
        ZStack {
            // Hollow shell interior, so the rising fill reads as a battery gauge.
            MouseBodyShape()
                .fill(Color.black.opacity(0.42))

            // Battery fill rising from the tail (bottom) of the mouse.
            GeometryReader { geo in
                LinearGradient(colors: fillColors, startPoint: .top, endPoint: .bottom)
                    .frame(width: geo.size.width, height: geo.size.height * fraction)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                    .opacity(active ? 1 : 0)
                    .animation(.easeInOut(duration: 0.45), value: fraction)
            }
            .clipShape(MouseBodyShape())

            // Glossy shell sheen.
            MouseBodyShape()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.16), Color.white.opacity(0), Color.black.opacity(0.18)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // Bright surface line at the top of the fill.
            if active && fraction > 0.001 && fraction < 0.999 {
                GeometryReader { geo in
                    ZStack(alignment: .top) {
                        Rectangle()
                            .fill(Color.black.opacity(inferredCharging ? 0.16 : 0.24))
                            .frame(height: 2.2)
                        Rectangle()
                            .fill(Color.white.opacity(inferredCharging ? 0.30 : 0.50))
                            .frame(height: 1.1)
                    }
                    .frame(width: geo.size.width)
                    .offset(y: geo.size.height * (1 - fraction) - 1.1)
                }
                .clipShape(MouseBodyShape())
                .allowsHitTesting(false)
            }

            // Slim side buttons on the left flank.
            ForEach(MouseGlyphGeometry.sideButtons.indices, id: \.self) { index in
                let rect = MouseGlyphGeometry.sideButtons[index]
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(active ? 0.40 : 0.22))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(active ? 0.30 : 0.14), lineWidth: 0.6)
                    )
                    .frame(width: scaledX(rect.width), height: scaledY(rect.height))
                    .position(x: scaledX(rect.midX), y: scaledY(rect.midY))
            }

            // Left/right button split + curved seam, engraved as a dark
            // groove with a light core so it reads over both the bright fill
            // and the dark empty shell.
            MouseSeamShape()
                .stroke(
                    Color.black.opacity(active ? 0.50 : 0.22),
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
                )
            MouseSeamShape()
                .stroke(
                    Color.white.opacity(active ? 0.36 : 0.15),
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round)
                )

            // Scroll-wheel recess and wheel.
            RoundedRectangle(cornerRadius: 4.8, style: .continuous)
                .fill(Color.black.opacity(0.66))
                .overlay(
                    RoundedRectangle(cornerRadius: 4.8, style: .continuous)
                        .strokeBorder(Color.white.opacity(active ? 0.18 : 0.10), lineWidth: 0.7)
                )
                .frame(
                    width: scaledX(MouseGlyphGeometry.wheelRecessSize.width),
                    height: scaledY(MouseGlyphGeometry.wheelRecessSize.height)
                )
                .position(
                    x: scaledX(MouseGlyphGeometry.wheelCenter.x),
                    y: scaledY(MouseGlyphGeometry.wheelCenter.y)
                )

            RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                .fill(
                    LinearGradient(colors: wheelColors, startPoint: .top, endPoint: .bottom)
                )
                .frame(
                    width: scaledX(MouseGlyphGeometry.wheelSize.width),
                    height: scaledY(MouseGlyphGeometry.wheelSize.height)
                )
                .position(
                    x: scaledX(MouseGlyphGeometry.wheelCenter.x),
                    y: scaledY(MouseGlyphGeometry.wheelCenter.y)
                )
                .overlay(
                    // Subtle scroll-wheel ribs.
                    VStack(spacing: scaledY(2.4)) {
                        ForEach(0..<3, id: \.self) { _ in
                            Capsule()
                                .fill(Color.black.opacity(active ? 0.34 : 0.16))
                                .frame(width: scaledX(2.6), height: 0.7)
                        }
                    }
                )
                .shadow(color: charging && active ? wheelColors[0].opacity(0.6) : .clear, radius: 3)

            // Body outline on top.
            MouseBodyShape()
                .stroke(outlineColor, lineWidth: 2)
        }
        .frame(width: bodySize.width, height: bodySize.height)
        .shadow(color: glowColor, radius: 9)
    }

    private var boltSlot: some View {
        ZStack {
            Image(systemName: "bolt.fill")
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(boltColor)
                .shadow(color: boltColor.opacity(0.65), radius: 4.5)
                .opacity(charging ? 1 : 0)
                .scaleEffect(charging ? 1 : 0.6)

            // Outline bolt + dashed halo mark the dock-charging guess as
            // distinct from the solid bolt used for definitive charging.
            Image(systemName: "bolt")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.lime.opacity(0.86))
                .overlay(
                    Circle()
                        .strokeBorder(
                            Palette.lime.opacity(0.30),
                            style: StrokeStyle(lineWidth: 0.8, dash: [2.6, 2.4])
                        )
                        .frame(width: 21, height: 21)
                )
                .opacity(inferredCharging ? 1 : 0)
                .scaleEffect(inferredCharging ? 1 : 0.7)
        }
        .frame(width: 22, height: 24)
        .padding(.top, 7)
        .animation(.easeInOut(duration: 0.25), value: charging)
        .animation(.easeInOut(duration: 0.25), value: inferredCharging)
    }
}

private struct MouseBodyShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(MouseGlyphGeometry.bodyPath(in: rect, flipped: true))
    }
}

private struct MouseSeamShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(MouseGlyphGeometry.seamPath(in: rect, flipped: true))
    }
}

// MARK: - Header buttons

private struct RefreshButton: View {
    let isRefreshing: Bool
    let colorScheme: ColorScheme
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isRefreshing)) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 0.9) / 0.9
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .rotationEffect(.degrees(isRefreshing ? phase * 360 : 0))
                }
                .frame(width: 12, height: 12)
                Text("刷新")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(
                isRefreshing
                    ? Color.label(colorScheme, 0.9)
                    : Color.label(colorScheme, hovering ? 0.92 : 0.66)
            )
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(hovering || isRefreshing ? 0.085 : 0.04))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { hovering = $0 }
        .help("刷新 (⌘R)")
        .keyboardShortcut("r", modifiers: .command)
    }
}

private struct QuitButton: View {
    let colorScheme: ColorScheme
    @State private var hovering = false

    var body: some View {
        Button {
            NSApp.terminate(nil)
        } label: {
            Image(systemName: "power")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(
                    hovering
                        ? Palette.red
                        : Color.label(colorScheme, 0.58)
                )
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(
                            hovering
                                ? Palette.red.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                : Color.primary.opacity(0.04)
                        )
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            hovering ? Palette.red.opacity(0.25) : Color.primary.opacity(0.07),
                            lineWidth: 0.5
                        )
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { hovering = $0 }
        .help("退出 (⌘Q)")
        .keyboardShortcut("q", modifiers: .command)
    }
}

private struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.68 : 1)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Cards & rows

private struct IconChip: View {
    let icon: String
    let tint: Color
    let colorScheme: ColorScheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(tint.opacity(colorScheme == .dark ? 0.20 : 0.15))
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 22, height: 22)
    }
}

private struct InfoRow: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String
    var muted: Bool = false
    var monospaced: Bool = false
    var showDivider: Bool = true
    var helpText: String? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var valueFont: Font {
        if monospaced {
            return .system(size: 12, weight: .medium, design: .monospaced)
        }
        return .system(size: 12.5, weight: .medium)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                IconChip(icon: icon, tint: tint, colorScheme: colorScheme)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.label(colorScheme, 0.58))
                Spacer(minLength: 8)
                Text(value)
                    .font(valueFont)
                    .monospacedDigit()
                    .foregroundStyle(
                        muted
                            ? Color.label(colorScheme, 0.36)
                            : Color.label(colorScheme, 0.90)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .truncationMode(.middle)
                    .animation(.easeInOut(duration: 0.2), value: value)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .optionalHelp(helpText)

            if showDivider {
                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.075 : 0.06))
                    .frame(height: 0.5)
                    .padding(.leading, 42)
                    .padding(.trailing, 10)
            }
        }
    }
}
