// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation

/// Hybrid external mouse scroll inverter (native `CGEventTap` with `com.local.mouse-scroll-flip`
/// LaunchAgent fallback so scroll flip works without double-inverting or requiring extra TCC prompts),
/// plus `caffeinate -di` anti-sleep toggle and lifecycle coordination for Legion Toolkit extensions.
final class SystemUtilitiesManager: ObservableObject {
    static let shared = SystemUtilitiesManager()
    static let scrollFlipDefaultsKey = "legion.toolkit.scrollFlipEnabled"
    static let mouseScrollFlipLabel = "com.local.mouse-scroll-flip"

    @Published private(set) var scrollFlipRunning = false
    @Published private(set) var launchAgentInstalled = false
    @Published private(set) var launchAgentRunning = false
    @Published var scrollFlipEnabled: Bool {
        didSet {
            UserDefaults.standard.set(scrollFlipEnabled, forKey: Self.scrollFlipDefaultsKey)
        }
    }
    @Published private(set) var caffeinateActive = false
    @Published private(set) var lastStatus: String = ""

    private let lock = NSLock()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var caffeinateProc: Process?
    private var lastOnBattery: Bool?
    private var batteryCancellable: AnyCancellable?

    private init() {
        scrollFlipEnabled = UserDefaults.standard.bool(forKey: Self.scrollFlipDefaultsKey)
    }

    var accessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    var isAnyScrollFlipActive: Bool {
        scrollFlipRunning || launchAgentRunning
    }

    var scrollFlipModeBadge: String {
        if scrollFlipRunning {
            return "Native"
        }
        if launchAgentRunning {
            return "LaunchAgent"
        }
        return "Đã tắt"
    }

    var scrollFlipStatusText: String {
        if scrollFlipRunning {
            return "Đang chạy trực tiếp qua CGEventTap (giữ nguyên trackpad)."
        }
        if launchAgentRunning {
            return "Đang chạy qua LaunchAgent dự phòng (com.local.mouse-scroll-flip)."
        }
        if !accessibilityGranted && launchAgentInstalled {
            return "Sẵn sàng dùng LaunchAgent dự phòng (không cần cấp thêm Accessibility)."
        }
        if !accessibilityGranted {
            return "Cần cấp quyền Accessibility để bật đảo cuộn chuột ngoài."
        }
        return "Đã tắt."
    }

    private func scrollFlipPlistURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(Self.mouseScrollFlipLabel).plist")
    }

    func refreshLaunchAgentStatus() {
        let plistPath = scrollFlipPlistURL().path
        let label = Self.mouseScrollFlipLabel
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let installed = FileManager.default.fileExists(atPath: plistPath)
            let running = self.queryLaunchAgentRunning(label: label)
            DispatchQueue.main.async {
                self.launchAgentInstalled = installed
                self.launchAgentRunning = running
            }
        }
    }

    private func queryLaunchAgentRunning(label: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = ["list", label]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return false
        }
        guard proc.terminationStatus == 0 else { return false }
        let text = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.contains("\"PID\"")
    }

    @discardableResult
    private func runLaunchctl(_ args: [String]) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    func start() {
        refreshLaunchAgentStatus()
        // Sync initial state off the main thread so Process.waitUntilExit() never spins RunLoop during swift_once.
        let label = Self.mouseScrollFlipLabel
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let agentRunning = self.queryLaunchAgentRunning(label: label)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if agentRunning {
                    self.stopScrollFlip()
                    self.launchAgentRunning = true
                    self.scrollFlipEnabled = true
                } else if self.scrollFlipEnabled {
                    self.setScrollFlipEnabled(true)
                }
            }
        }

        DisplayManager.shared.applyBootLoDPIDelayIfNeeded()
        AMDZenPMManager.shared.startPolling()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        batteryCancellable = HardwareManager.shared.$liveBattery
            .compactMap { $0?.externalPower.map { !$0 } }
            .removeDuplicates()
            .sink { [weak self] onBattery in
                guard let self else { return }
                let changed = self.lastOnBattery != nil && self.lastOnBattery != onBattery
                self.lastOnBattery = onBattery
                if changed {
                    DisplayManager.shared.applyBatterySaverIfNeeded(onBattery: onBattery)
                    NvidiaManager.shared.applyAutoEcoIfNeeded(onBattery: onBattery)
                }
            }
    }

    func stop() {
        // Leave LaunchAgent state alone on app quit (only tear down in-process CGEventTap & caffeinate).
        stopScrollFlip()
        stopCaffeinate()
        AMDZenPMManager.shared.stopPolling()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        batteryCancellable?.cancel()
        batteryCancellable = nil
    }

    @objc private func handleWake() {
        DisplayManager.shared.restoreAfterWake()
        AMDZenPMManager.shared.refresh()
        refreshLaunchAgentStatus()
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func toggleScrollFlip() {
        setScrollFlipEnabled(!isAnyScrollFlipActive)
    }

    /// Hybrid enable/disable — never runs both CGEventTap and LaunchAgent at the same time.
    func setScrollFlipEnabled(_ enabled: Bool) {
        let plistURL = scrollFlipPlistURL()
        let plistExists = FileManager.default.fileExists(atPath: plistURL.path)

        if enabled {
            scrollFlipEnabled = true
            if AXIsProcessTrusted() {
                // Prefer native CGEventTap; unload fallback agent first to avoid double-inversion.
                if queryLaunchAgentRunning(label: Self.mouseScrollFlipLabel) {
                    _ = runLaunchctl(["unload", "-w", plistURL.path])
                }
                let ok = startScrollFlip()
                refreshLaunchAgentStatus()
                if ok {
                    lastStatus = "Đã bật đảo cuộn chuột ngoài (Native)."
                    return
                }
            }
            if plistExists {
                stopScrollFlip()
                let loaded = runLaunchctl(["load", "-w", plistURL.path])
                let running = queryLaunchAgentRunning(label: Self.mouseScrollFlipLabel)
                DispatchQueue.main.async {
                    self.launchAgentInstalled = true
                    self.launchAgentRunning = running || loaded
                    self.lastStatus = (running || loaded)
                        ? "Đã bật đảo cuộn qua LaunchAgent dự phòng."
                        : "Không thể nạp com.local.mouse-scroll-flip.plist."
                }
            } else {
                requestAccessibility()
                DispatchQueue.main.async {
                    self.scrollFlipEnabled = false
                    self.lastStatus = "Cần cấp quyền Accessibility để đảo cuộn chuột ngoài."
                }
            }
        } else {
            scrollFlipEnabled = false
            stopScrollFlip()
            if plistExists {
                _ = runLaunchctl(["unload", "-w", plistURL.path])
            }
            refreshLaunchAgentStatus()
            lastStatus = "Đã tắt đảo cuộn chuột ngoài."
        }
    }

    @discardableResult
    func startScrollFlip() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if tap != nil { return true }
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.async {
                self.scrollFlipRunning = false
            }
            return false
        }
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let mgr = Unmanaged<SystemUtilitiesManager>.fromOpaque(userInfo).takeUnretainedValue()
                return mgr.handleScroll(type: type, event: event)
            },
            userInfo: refcon
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0) else {
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
        tap = eventTap
        runLoopSource = source
        DispatchQueue.main.async {
            self.scrollFlipRunning = true
        }
        return true
    }

    func stopScrollFlip() {
        lock.lock()
        let activeTap = tap
        let activeSource = runLoopSource
        tap = nil
        runLoopSource = nil
        lock.unlock()
        if let activeTap {
            CGEvent.tapEnable(tap: activeTap, enable: false)
            CFMachPortInvalidate(activeTap)
        }
        if let activeSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), activeSource, .commonModes)
        }
        DispatchQueue.main.async {
            self.scrollFlipRunning = false
        }
    }

    private func handleScroll(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let activeTap = tap
            lock.unlock()
            if let activeTap { CGEvent.tapEnable(tap: activeTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        // Leave trackpad / Magic Mouse continuous and momentum scrolling untouched.
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 ||
            event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0 ||
            event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
            return Unmanaged.passUnretained(event)
        }
        let lineY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let pointY = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let fixedY = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        if lineY != 0 { event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -lineY) }
        if pointY != 0 { event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -pointY) }
        if fixedY != 0.0 { event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixedY) }
        return Unmanaged.passUnretained(event)
    }

    func toggleCaffeinate() {
        if caffeinateActive {
            stopCaffeinate()
        } else {
            startCaffeinate()
        }
    }

    func startCaffeinate() {
        guard caffeinateProc == nil else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        proc.arguments = ["-di"]
        proc.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.caffeinateProc = nil
                self?.caffeinateActive = false
            }
        }
        do {
            try proc.run()
            caffeinateProc = proc
            caffeinateActive = true
        } catch {
            lastStatus = "Không chạy được caffeinate: \(error.localizedDescription)"
        }
    }

    func stopCaffeinate() {
        if let proc = caffeinateProc, proc.isRunning {
            proc.terminate()
        }
        caffeinateProc = nil
        caffeinateActive = false
    }
}
