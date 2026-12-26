import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var model: AppModel!
    private var cancellables = Set<AnyCancellable>()
    private var toggleSignalSource: DispatchSourceSignal?
    private var snapshotSignalSource: DispatchSourceSignal?
    private var appearanceOverride: NSAppearance?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Debug/verification hook: `SCYROX_BATTERY_APPEARANCE=dark|light`
        // forces the appearance so both popover renderings can be captured.
        if let appearance = ProcessInfo.processInfo.environment["SCYROX_BATTERY_APPEARANCE"]?.lowercased(),
           appearance == "dark" || appearance == "light" {
            let forced = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
            appearanceOverride = forced
            NSApp.appearance = forced
        }

        model = AppModel()

        let hosting = NSHostingController(rootView: PopoverView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        hosting.view.appearance = appearanceOverride
        popover = NSPopover()
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleProportionallyDown
            if let appearanceOverride {
                button.appearance = appearanceOverride
            }
        }

        model.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateMenuBar()
            }
            .store(in: &cancellables)

        updateMenuBar()
        installSignalHandler()
    }

    /// `kill -USR1 <pid>` toggles the popover and `kill -USR2 <pid>` writes a
    /// self-rendered snapshot (status item + popover + state JSON). Both are
    /// handy for screenshots and scripted verification when screen recording
    /// permission is not available to the caller.
    private func installSignalHandler() {
        signal(SIGUSR1, SIG_IGN)
        let toggleSource = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        toggleSource.setEventHandler { [weak self] in
            self?.togglePopover(nil)
        }
        toggleSource.resume()
        toggleSignalSource = toggleSource

        signal(SIGUSR2, SIG_IGN)
        let snapshotSource = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        snapshotSource.setEventHandler { [weak self] in
            self?.writeSnapshot()
        }
        snapshotSource.resume()
        snapshotSignalSource = snapshotSource
    }

    private func writeSnapshot() {
        let env = ProcessInfo.processInfo.environment
        let dir = env["SCYROX_BATTERY_SNAPSHOT_DIR"] ?? "/tmp/scyrox_battery_snapshot"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        if !popover.isShown {
            togglePopover(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.performSnapshot(to: dir)
        }
    }

    private func performSnapshot(to dir: String) {
        var info: [String: Any] = [:]
        let state = model.state
        info["receiverConnected"] = state.receiverConnected
        info["mouseConnected"] = state.mouseConnected
        info["battery"] = state.battery ?? NSNull()
        info["charging"] = state.charging
        info["usbPower"] = state.usbPower
        info["inferredDockCharging"] = state.hasInferredDockCharging
        info["hasLastKnownFullBattery"] = state.hasLastKnownFullBattery
        info["lastKnownBattery"] = state.lastKnownBattery ?? NSNull()
        if let lastKnownBatteryAt = state.lastKnownBatteryAt {
            info["lastKnownBatteryAt"] = ISO8601DateFormatter().string(from: lastKnownBatteryAt)
        } else {
            info["lastKnownBatteryAt"] = NSNull()
        }
        info["displayBattery"] = state.displayBattery ?? NSNull()
        info["isShowingLastKnownBattery"] = state.isShowingLastKnownBattery
        info["receiverPID"] = state.receiverPID ?? NSNull()
        info["receiverSerial"] = state.receiverSerial ?? NSNull()
        info["mouseVID"] = state.mouseVID ?? NSNull()
        info["mousePID"] = state.mousePID ?? NSNull()
        info["mouseSerial"] = state.mouseSerial ?? NSNull()
        info["lastError"] = state.lastError ?? NSNull()
        if let lastUpdate = state.lastUpdate {
            info["lastUpdate"] = ISO8601DateFormatter().string(from: lastUpdate)
        } else {
            info["lastUpdate"] = NSNull()
        }
        info["statusItemTitle"] = statusItem.button?.title ?? ""
        if let window = statusItem.button?.window {
            let f = window.frame
            info["statusItemWindowFrame"] = ["x": f.origin.x, "y": f.origin.y, "width": f.width, "height": f.height]
            info["statusItemWindowVisible"] = window.isVisible
            info["statusItemScreenScale"] = window.backingScaleFactor
        }
        if let frameView = popover.contentViewController?.view.window?.contentView {
            let f = frameView.window?.frame ?? .zero
            info["popoverWindowFrame"] = ["x": f.origin.x, "y": f.origin.y, "width": f.width, "height": f.height]
        }

        let snapshotNow = Date()
        let chargeActivity = ChargeActivity.current(for: state)
        let chargeSummary = ChargeSummary.make(
            sessions: model.chargeSessions,
            activity: chargeActivity,
            currentBattery: state.hasBatteryReading ? state.battery : nil,
            pendingDock: model.pendingChargeInference,
            at: snapshotNow
        )
        let iso = ISO8601DateFormatter()
        switch chargeSummary.phase {
        case .none: info["chargePhase"] = "none"
        case .charging: info["chargePhase"] = "charging"
        case .completed: info["chargePhase"] = "completed"
        }
        switch chargeSummary.activity {
        case .definitive: info["chargeActivity"] = "definitive"
        case .inferredDock: info["chargeActivity"] = "inferredDock"
        case .fullStandby: info["chargeActivity"] = "fullStandby"
        case nil: info["chargeActivity"] = NSNull()
        }
        info["chargeSessionActive"] = chargeSummary.phase == .charging
        info["chargeIsPendingInference"] = chargeSummary.isPendingInference
        info["chargeSessionCount"] = model.chargeSessions.count
        if let pending = model.pendingChargeInference {
            info["chargePendingStartedAt"] = iso.string(from: pending.startedAt)
            info["chargePendingBatteryBefore"] = pending.batteryBefore ?? NSNull()
            info["chargePendingEndedAt"] = pending.endedAt.map { iso.string(from: $0) } ?? NSNull()
        } else {
            info["chargePendingStartedAt"] = NSNull()
            info["chargePendingBatteryBefore"] = NSNull()
            info["chargePendingEndedAt"] = NSNull()
        }
        if let session = chargeSummary.session {
            info["chargeStartedAt"] = iso.string(from: session.startedAt)
            info["chargeEndedAt"] = session.endedAt.map { iso.string(from: $0) } ?? NSNull()
            info["chargeBatteryBefore"] = session.batteryBefore ?? NSNull()
            info["chargeBatteryAfter"] = session.batteryAfter ?? NSNull()
            info["chargeIsDefinitive"] = session.isDefinitive
        } else {
            info["chargeStartedAt"] = NSNull()
            info["chargeEndedAt"] = NSNull()
            info["chargeBatteryBefore"] = NSNull()
            info["chargeBatteryAfter"] = NSNull()
            info["chargeIsDefinitive"] = NSNull()
        }
        info["chargeUsedSeconds"] = chargeSummary.usedSeconds ?? NSNull()
        info["chargeElapsedSinceStartSeconds"] = chargeSummary.chargingSeconds ?? NSNull()
        info["chargeDurationSeconds"] = chargeSummary.chargeDurationSeconds ?? NSNull()
        info["chargeDropPercent"] = chargeSummary.dropPercent ?? NSNull()
        info["chargeEstimatedFullRuntimeSeconds"] = chargeSummary.estimatedFullRuntimeSeconds ?? NSNull()
        if let session = chargeSummary.session, chargeSummary.phase == .completed {
            info["chargeSpeedText"] = ChargeFormat.chargeSpeedText(
                before: session.batteryBefore,
                after: session.batteryAfter,
                duration: chargeSummary.chargeDurationSeconds ?? 0
            ) ?? NSNull()
        } else {
            info["chargeSpeedText"] = NSNull()
        }
        if let session = chargeSummary.session {
            if let endedAt = session.endedAt, chargeSummary.phase == .completed {
                info["chargeLastTimeText"] = ChargeFormat.relativeDateTime(endedAt, now: snapshotNow)
            } else {
                info["chargeLastTimeText"] = NSNull()
            }
            if let chargingSeconds = chargeSummary.chargingSeconds {
                info["chargeElapsedText"] = ChargeFormat.duration(chargingSeconds)
            } else {
                info["chargeElapsedText"] = NSNull()
            }
            if let used = chargeSummary.usedSeconds {
                info["chargeUsedText"] = ChargeFormat.duration(used)
                info["chargeLastDurationText"] = ChargeFormat.chargeRange(start: session.startedAt, end: session.endedAt ?? session.startedAt)
            } else {
                info["chargeUsedText"] = NSNull()
                info["chargeLastDurationText"] = NSNull()
            }
            info["chargeBatteryChangeText"] = ChargeFormat.batteryChangeText(
                after: session.batteryAfter,
                current: chargeSummary.currentBattery
            )
        } else {
            info["chargeLastTimeText"] = NSNull()
            info["chargeElapsedText"] = NSNull()
            info["chargeUsedText"] = NSNull()
            info["chargeLastDurationText"] = NSNull()
            info["chargeBatteryChangeText"] = NSNull()
        }
        info["chargeEstimateText"] = chargeSummary.phase == .completed
            ? ChargeFormat.estimateText(chargeSummary.estimatedFullRuntimeSeconds)
            : NSNull()
        info["chargeHistory"] = model.chargeSessions.map { session -> [String: Any] in
            [
                "startedAt": iso.string(from: session.startedAt),
                "endedAt": session.endedAt.map { iso.string(from: $0) } ?? NSNull(),
                "batteryBefore": session.batteryBefore ?? NSNull(),
                "batteryAfter": session.batteryAfter ?? NSNull(),
                "isDefinitive": session.isDefinitive,
            ]
        }

        if let json = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) {
            try? json.write(to: URL(fileURLWithPath: dir + "/state.json"))
        }

        if let button = statusItem.button, let png = renderPNG(of: button, background: nil) {
            try? png.write(to: URL(fileURLWithPath: dir + "/status-item.png"))
        }

        if let view = popover.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            if let png = renderPNG(of: view, background: nil) {
                try? png.write(to: URL(fileURLWithPath: dir + "/popover-content.png"))
            }
            if let window = view.window, let content = window.contentView,
               let png = renderPNG(of: content, background: nil) {
                try? png.write(to: URL(fileURLWithPath: dir + "/popover-window.png"))
            }
        }

        // Try capturing our own windows through WindowServer (includes the
        // popover chrome). This may be empty when the calling process lacks
        // screen recording permission.
        let captures: [(String, NSWindow?)] = [
            ("capture-status-item.png", statusItem.button?.window),
            ("capture-popover.png", popover.contentViewController?.view.window),
        ]
        for (name, window) in captures {
            guard let window, window.windowNumber > 0 else { continue }
            let wid = CGWindowID(window.windowNumber)
            if let image = CGWindowListCreateImage(
                .null,
                .optionIncludingWindow,
                wid,
                [.boundsIgnoreFraming, .bestResolution]
            ) {
                let rep = NSBitmapImageRep(cgImage: image)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: dir + "/" + name))
                }
            }
        }
    }

    private func renderPNG(of view: NSView, background: NSColor?) -> Data? {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        if let background {
            let image = NSImage(size: bounds.size)
            image.lockFocus()
            background.setFill()
            NSBezierPath(rect: NSRect(origin: .zero, size: bounds.size)).fill()
            rep.draw(in: NSRect(origin: .zero, size: bounds.size))
            image.unlockFocus()
            if let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) {
                return bitmap.representation(using: .png, properties: [:])
            }
        }
        return rep.representation(using: .png, properties: [:])
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            model.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if let appearanceOverride {
                popover.contentViewController?.view.appearance = appearanceOverride
                popover.contentViewController?.view.window?.appearance = appearanceOverride
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func updateMenuBar() {
        guard let button = statusItem.button else { return }
        let state = model.state
        let liveReading = state.hasBatteryReading
        let inferred = state.hasInferredDockCharging
        let fullStandby = state.hasLastKnownFullBattery
        let showsPercent = liveReading || inferred || fullStandby
        let percent = state.displayBattery
        let charging = liveReading && state.charging

        // Custom mouse-shaped template icon (fill = battery level) instead of
        // the system battery symbol, so it cannot be mistaken for the Mac's
        // own battery indicator.
        button.image = MenuBarIcon.image(
            percent: percent,
            charging: charging,
            inferredCharging: inferred,
            active: showsPercent
        )

        let titleText = showsPercent ? "\(percent ?? 0)%" : "—"
        let color: NSColor = liveReading ? .labelColor : .secondaryLabelColor
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        button.attributedTitle = NSAttributedString(
            string: titleText,
            attributes: [.font: font, .foregroundColor: color]
        )

        if inferred {
            button.toolTip = "SCYROX 鼠标可能正在充电（推测，上次电量 \(titleText)；无线已断开且电量未满）"
            button.setAccessibilityLabel("SCYROX 鼠标可能正在充电，上次电量 \(titleText)")
            return
        }
        if fullStandby {
            button.toolTip = "SCYROX 鼠标未连接 · 上次电量 \(titleText)（可能已充满，推测）"
            button.setAccessibilityLabel("SCYROX 鼠标未连接，上次电量 \(titleText)，可能已充满")
            return
        }
        if liveReading {
            let suffix = charging ? "充电中" : "未充电"
            button.toolTip = "SCYROX 鼠标电量 \(titleText) · \(suffix)"
        } else if state.receiverConnected {
            button.toolTip = "SCYROX 接收器已连接，鼠标未连接"
        } else {
            button.toolTip = "SCYROX 接收器未连接"
        }
        button.setAccessibilityLabel("SCYROX 鼠标电量 \(titleText)")
    }
}
