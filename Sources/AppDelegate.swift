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
        info["lastKnownBattery"] = state.lastKnownBattery ?? NSNull()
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
        let showsPercent = liveReading || inferred
        let percent = state.displayBattery
        let charging = liveReading && state.charging

        let symbol = BatteryIcon.symbolName(percent: percent, connected: showsPercent)
        button.image = makeMenuBarImage(
            symbolName: symbol,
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

    /// Draws the battery glyph (plus a bolt when charging) into a template
    /// image. Definitive charging uses a solid bolt; the inferred dock-charging
    /// guess uses an outlined bolt and a slightly dimmed glyph. Dimmed further
    /// when no percentage is available.
    private func makeMenuBarImage(
        symbolName: String,
        charging: Bool,
        inferredCharging: Bool,
        active: Bool
    ) -> NSImage? {
        let batteryConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let battery = NSImage(systemSymbolName: symbolName, accessibilityDescription: "电池")?
            .withSymbolConfiguration(batteryConfig) else {
            return nil
        }

        var bolt: NSImage?
        if charging {
            let boltConfig = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
            bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "充电")?
                .withSymbolConfiguration(boltConfig)
        } else if inferredCharging {
            let boltConfig = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
            bolt = NSImage(systemSymbolName: "bolt", accessibilityDescription: "可能正在充电（推测）")?
                .withSymbolConfiguration(boltConfig)
        }

        let spacing: CGFloat = bolt == nil ? 0 : 0.5
        let width = battery.size.width + spacing + (bolt?.size.width ?? 0)
        let height = max(battery.size.height, bolt?.size.height ?? 0)
        let canvasSize = NSSize(width: ceil(width), height: ceil(height))

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let pixelWidth = max(1, Int(ceil(canvasSize.width * scale)))
        let pixelHeight = max(1, Int(ceil(canvasSize.height * scale)))
        let image: NSImage
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            rep.size = canvasSize
            image = NSImage(size: canvasSize)
            image.addRepresentation(rep)
        } else {
            image = NSImage(size: canvasSize)
        }
        image.lockFocus()
        let batteryAlpha: CGFloat = active ? (inferredCharging ? 0.78 : 1.0) : 0.4
        let boltAlpha: CGFloat = active ? (inferredCharging ? 0.86 : 1.0) : 0.4
        battery.draw(
            at: NSPoint(x: 0, y: (canvasSize.height - battery.size.height) / 2),
            from: .zero,
            operation: .sourceOver,
            fraction: batteryAlpha
        )
        if let bolt {
            bolt.draw(
                at: NSPoint(
                    x: battery.size.width + spacing,
                    y: (canvasSize.height - bolt.size.height) / 2 - 0.5
                ),
                from: .zero,
                operation: .sourceOver,
                fraction: boltAlpha
            )
        }
        image.unlockFocus()
        image.isTemplate = true
        return image
    }
}
