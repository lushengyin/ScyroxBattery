import Foundation
import AppKit
import IOKit.hid

/// Owns the IOHIDManager / IOHIDDevice for SCYROX receivers and mice.
/// All callbacks are scheduled on the main run loop, so all state mutation
/// happens on the main thread.
final class HIDController {
    static let vendorIDs: [Int] = [0x395A, 0x2FE3]
    static let pollInterval: TimeInterval = 30
    static let requestTimeout: TimeInterval = 2.0

    private let manager: IOHIDManager
    private var device: IOHIDDevice?
    private var reportBuffer: UnsafeMutablePointer<UInt8>?
    private let reportBufferCapacity = 4096

    private var pollTimer: Timer?
    private var timeoutWorkItem: DispatchWorkItem?
    private var pendingRequestID: Int?
    private var requestCounter = 0
    private var consecutiveTimeouts = 0
    private var wakeObservers: [NSObjectProtocol] = []

    private let debugLogging: Bool

    private(set) var state = DeviceState() {
        didSet {
            if state != oldValue {
                onChange?(state)
            }
        }
    }
    var onChange: ((DeviceState) -> Void)?

    init() {
        debugLogging = ProcessInfo.processInfo.environment["SCYROX_BATTERY_DEBUG"] == "1"
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        var matching: [[String: Any]] = []
        for vendorID in HIDController.vendorIDs {
            for usagePage in [0x0C, 0xFF00] {
                matching.append([
                    kIOHIDVendorIDKey as String: vendorID,
                    kIOHIDPrimaryUsagePageKey as String: usagePage,
                ])
            }
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        IOHIDManagerRegisterDeviceMatchingCallback(
            manager,
            HIDController.matchingCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
        IOHIDManagerRegisterDeviceRemovalCallback(
            manager,
            HIDController.removalCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
        IOHIDManagerScheduleWithRunLoop(
            manager,
            CFRunLoopGetMain(),
            CFRunLoopMode.commonModes.rawValue
        )
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        log("IOHIDManagerOpen -> \(result)")

        startPollTimer()
        registerSystemNotifications()
    }

    deinit {
        stop()
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        for observer in wakeObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        wakeObservers.removeAll()
        closeDevice()
        IOHIDManagerUnscheduleFromRunLoop(
            manager,
            CFRunLoopGetMain(),
            CFRunLoopMode.commonModes.rawValue
        )
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// Public refresh entry point (popover "Refresh" button / popover opening).
    func refreshNow() {
        if device == nil {
            rescanAndOpen()
        } else {
            requestCardInfo(force: true)
        }
    }

    // MARK: - Polling & system notifications

    private func startPollTimer() {
        let timer = Timer(timeInterval: HIDController.pollInterval, repeats: true) { [weak self] _ in
            self?.pollTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func pollTick() {
        if device == nil {
            rescanAndOpen()
        } else {
            requestCardInfo(force: false)
        }
    }

    private func registerSystemNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        let wake = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWake()
        }
        wakeObservers.append(wake)
        let sleep = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.log("system will sleep")
        }
        wakeObservers.append(sleep)
    }

    private func handleWake() {
        log("system did wake; re-enumerating")
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        pendingRequestID = nil
        consecutiveTimeouts = 0
        closeDevice()
        state.receiverConnected = false
        state.mouseConnected = false
        state.battery = nil
        state.charging = false
        state.usbPower = false
        state.isRefreshing = false
        state.lastError = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.rescanAndOpen(retriesLeft: 4)
        }
    }

    // MARK: - Device discovery

    private static let matchingCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        let controller = Unmanaged<HIDController>.fromOpaque(context).takeUnretainedValue()
        controller.deviceMatched(device)
    }

    private static let removalCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        let controller = Unmanaged<HIDController>.fromOpaque(context).takeUnretainedValue()
        controller.deviceRemoved(device)
    }

    private static let inputCallback: IOHIDReportCallback = {
        context, _, _, _, reportID, report, length in
        guard let context else { return }
        let controller = Unmanaged<HIDController>.fromOpaque(context).takeUnretainedValue()
        controller.handleInputReport(reportID: reportID, report: report, length: length)
    }

    private func deviceMatched(_ dev: IOHIDDevice) {
        let vid = intProperty(dev, kIOHIDVendorIDKey) ?? -1
        let pid = intProperty(dev, kIOHIDProductIDKey) ?? -1
        let usagePage = intProperty(dev, kIOHIDPrimaryUsagePageKey) ?? -1
        let usage = intProperty(dev, kIOHIDPrimaryUsageKey) ?? -1
        let maxIn = intProperty(dev, kIOHIDMaxInputReportSizeKey) ?? -1
        let maxOut = intProperty(dev, kIOHIDMaxOutputReportSizeKey) ?? -1
        log(String(format: "matched vid=0x%04X pid=0x%04X usagePage=0x%X usage=0x%X maxIn=%d maxOut=%d",
                   vid, pid, usagePage, usage, maxIn, maxOut))

        guard isVendorInterface(dev) else { return }
        guard !isCurrentDevice(dev) else { return }

        if let current = device {
            let currentPID = intProperty(current, kIOHIDProductIDKey) ?? 0
            // Keep the receiver if it is already open; only replace a wired
            // mouse interface with a receiver.
            if currentPID % 2 == 0 { return }
            if pid % 2 == 1 { return }
        }
        _ = openDevice(dev)
    }

    private func deviceRemoved(_ dev: IOHIDDevice) {
        let pid = intProperty(dev, kIOHIDProductIDKey) ?? -1
        log(String(format: "removed pid=0x%04X", pid))
        guard isCurrentDevice(dev) else { return }
        closeDevice()
        state.receiverConnected = false
        state.mouseConnected = false
        state.battery = nil
        state.charging = false
        state.usbPower = false
        state.receiverPID = nil
        state.receiverSerial = nil
        state.mouseVID = nil
        state.mousePID = nil
        state.mouseSerial = nil
        state.lastError = nil
        state.isRefreshing = false
    }

    private func isVendorInterface(_ dev: IOHIDDevice) -> Bool {
        let maxIn = intProperty(dev, kIOHIDMaxInputReportSizeKey) ?? 0
        let maxOut = intProperty(dev, kIOHIDMaxOutputReportSizeKey) ?? 0
        let usagePage = intProperty(dev, kIOHIDPrimaryUsagePageKey) ?? -1
        // On the V12L Ultra receiver the vendor report interface is exposed as
        // primary usagePage 0x0C (consumer) / usage 1; WebHID sees its vendor
        // collection with usagePage 0xFF00. Accept both shapes and require the
        // 64-byte report endpoints.
        let pageOK = usagePage == 0xFF00 || usagePage == 0x0C
        return pageOK && maxIn >= 63 && maxOut >= 63
    }

    private func isCurrentDevice(_ dev: IOHIDDevice) -> Bool {
        guard let current = device else { return false }
        return CFEqual(current, dev)
    }

    private func currentAttachedDevices() -> [IOHIDDevice] {
        guard let set = IOHIDManagerCopyDevices(manager) else { return [] }
        let count = CFSetGetCount(set)
        guard count > 0 else { return [] }
        var rawPointers = [UnsafeRawPointer?](repeating: nil, count: count)
        CFSetGetValues(set, &rawPointers)
        return rawPointers.compactMap { pointer -> IOHIDDevice? in
            guard let pointer else { return nil }
            return Unmanaged<IOHIDDevice>.fromOpaque(pointer).takeUnretainedValue()
        }
    }

    private func rescanAndOpen(retriesLeft: Int = 0) {
        guard device == nil else { return }
        let candidates = currentAttachedDevices()
            .filter { isVendorInterface($0) }
            .sorted { lhs, rhs in
                let lp = (intProperty(lhs, kIOHIDProductIDKey) ?? 0) % 2
                let rp = (intProperty(rhs, kIOHIDProductIDKey) ?? 0) % 2
                return lp < rp // even product ID (receiver) first
            }
        if candidates.isEmpty {
            log("rescan: no vendor HID interface attached (retriesLeft=\(retriesLeft))")
        } else {
            for candidate in candidates {
                if openDevice(candidate) {
                    return
                }
            }
        }
        if retriesLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.rescanAndOpen(retriesLeft: retriesLeft - 1)
            }
        }
    }

    // MARK: - Open / close

    @discardableResult
    private func openDevice(_ dev: IOHIDDevice) -> Bool {
        closeDevice()

        let pid = intProperty(dev, kIOHIDProductIDKey)
        let vid = intProperty(dev, kIOHIDVendorIDKey)
        let serial = stringProperty(dev, kIOHIDSerialNumberKey)
        let openResult = IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        log(String(format: "IOHIDDeviceOpen vid=0x%04X pid=%@ -> %d",
                   vid ?? -1, pid.map { String(format: "0x%04X", $0) } ?? "?", openResult))
        guard openResult == kIOReturnSuccess else {
            state.receiverConnected = false
            state.mouseConnected = false
            state.battery = nil
            state.charging = false
            state.usbPower = false
            state.receiverPID = nil
            state.receiverSerial = nil
            state.isRefreshing = false
            state.lastError = "无法打开接收器 HID 接口（错误 \(openResult)）"
            return false
        }

        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: reportBufferCapacity)
        buffer.initialize(repeating: 0, count: reportBufferCapacity)
        reportBuffer = buffer
        device = dev

        IOHIDDeviceRegisterInputReportCallback(
            dev,
            buffer,
            reportBufferCapacity,
            HIDController.inputCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
        IOHIDDeviceScheduleWithRunLoop(
            dev,
            CFRunLoopGetMain(),
            CFRunLoopMode.commonModes.rawValue
        )

        consecutiveTimeouts = 0
        state.receiverConnected = true
        state.receiverPID = pid
        state.receiverSerial = serial
        state.mouseConnected = false
        state.battery = nil
        state.charging = false
        state.usbPower = false
        state.mouseVID = nil
        state.mousePID = nil
        state.mouseSerial = nil
        state.lastError = nil
        state.isRefreshing = false

        requestCardInfo(force: true)
        return true
    }

    private func closeDevice() {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        pendingRequestID = nil

        if let dev = device {
            IOHIDDeviceUnscheduleFromRunLoop(
                dev,
                CFRunLoopGetMain(),
                CFRunLoopMode.commonModes.rawValue
            )
            IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        device = nil
        if let buffer = reportBuffer {
            buffer.deinitialize(count: reportBufferCapacity)
            buffer.deallocate()
        }
        reportBuffer = nil
    }

    // MARK: - Requests

    private func requestCardInfo(force: Bool) {
        guard let dev = device else { return }
        if !force, pendingRequestID != nil { return }

        timeoutWorkItem?.cancel()
        requestCounter += 1
        let requestID = requestCounter
        pendingRequestID = requestID

        let packet = Protocol.cardInfoRequest()
        let result = send(packet, to: dev)
        log("TX card request (id \(requestID)) -> \(result)")
        guard result == kIOReturnSuccess else {
            pendingRequestID = nil
            state.isRefreshing = false
            state.lastError = "发送失败（错误 \(result)）"
            return
        }

        state.isRefreshing = true

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingRequestID == requestID else { return }
            self.pendingRequestID = nil
            self.state.isRefreshing = false
            self.state.lastError = "设备未响应"
            self.consecutiveTimeouts += 1
            self.log("card request timed out (consecutive=\(self.consecutiveTimeouts))")
            if self.consecutiveTimeouts >= 2, self.device != nil {
                // The interface may have gone stale (sleep / re-plug); reopen it.
                self.log("reopening stale HID interface")
                self.closeDevice()
                self.state.receiverConnected = false
                self.state.mouseConnected = false
                self.state.battery = nil
                self.state.charging = false
                self.state.usbPower = false
                self.consecutiveTimeouts = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.rescanAndOpen()
                }
            }
        }
        timeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + HIDController.requestTimeout, execute: work)
    }

    private func send(_ packet: [UInt8], to dev: IOHIDDevice) -> IOReturn {
        let immutable = packet
        return immutable.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return kIOReturnBadArgument }
            return IOHIDDeviceSetReport(
                dev,
                kIOHIDReportTypeOutput,
                CFIndex(packet[0]),
                base,
                packet.count
            )
        }
    }

    // MARK: - Input reports

    private func handleInputReport(reportID: UInt32, report: UnsafePointer<UInt8>, length: CFIndex) {
        let count = Int(length)
        var packet: [UInt8]
        if count >= Protocol.packetSize, report[0] == Protocol.reportID {
            packet = Array(UnsafeBufferPointer(start: report, count: Protocol.packetSize))
        } else if reportID == UInt32(Protocol.reportID), count >= Protocol.packetSize - 1 {
            packet = [Protocol.reportID]
            packet.append(contentsOf: UnsafeBufferPointer(start: report, count: Protocol.packetSize - 1))
        } else {
            return
        }

        log("RX \(Protocol.hexString(packet))")
        guard let parsed = ProtocolParser.parse(packet) else {
            log("ignored report (bad checksum or unsupported)")
            return
        }

        switch parsed {
        case .card(let info):
            completeCardRequest(info)
        case .battery(let value):
            state.battery = value
            state.lastUpdate = Date()
            state.lastError = nil
        case .power(let usbPower, let charging):
            state.usbPower = usbPower
            state.charging = charging
            state.lastUpdate = Date()
        case .wireless(let connected):
            let wasConnected = state.mouseConnected
            state.mouseConnected = connected
            state.lastUpdate = Date()
            if connected {
                if !wasConnected {
                    requestCardInfo(force: true)
                }
            } else {
                state.battery = nil
                state.charging = false
                state.usbPower = false
                state.mouseVID = nil
                state.mousePID = nil
                state.mouseSerial = nil
            }
        }
    }

    private func completeCardRequest(_ info: CardInfo) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        pendingRequestID = nil
        consecutiveTimeouts = 0

        state.isRefreshing = false
        state.mouseConnected = info.connected
        state.charging = info.connected && info.charging
        state.usbPower = info.connected && info.usbPower
        state.battery = (info.connected && (0...100).contains(info.battery)) ? info.battery : nil
        if info.connected && (info.mouseVID != 0 || info.mousePID != 0) {
            state.mouseVID = info.mouseVID
            state.mousePID = info.mousePID
        } else {
            state.mouseVID = nil
            state.mousePID = nil
        }
        state.mouseSerial = (info.connected && !info.serial.isEmpty) ? info.serial : nil
        state.lastUpdate = Date()
        state.lastError = nil
    }

    // MARK: - Helpers

    private func intProperty(_ dev: IOHIDDevice, _ key: String) -> Int? {
        IOHIDDeviceGetProperty(dev, key as CFString) as? Int
    }

    private func stringProperty(_ dev: IOHIDDevice, _ key: String) -> String? {
        IOHIDDeviceGetProperty(dev, key as CFString) as? String
    }

    private func log(_ message: String) {
        guard debugLogging else { return }
        let timestamp = String(format: "%.3f", Date().timeIntervalSince1970)
        let line = "[ScyroxBattery \(timestamp)] \(message)\n"
        if let data = line.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }
}
