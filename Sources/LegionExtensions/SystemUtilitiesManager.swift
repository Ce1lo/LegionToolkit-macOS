// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation

/// Native discrete-wheel scroll inverter (`CGEventTap`) leaving trackpad / Magic Mouse continuous scroll untouched,
/// plus `caffeinate -di` anti-sleep toggle and lifecycle coordination for all LegionToolkit extensions.
final class SystemUtilitiesManager: ObservableObject {
    static let shared = SystemUtilitiesManager()
    static let scrollFlipDefaultsKey = "legion.toolkit.scrollFlipEnabled"

    @Published private(set) var scrollFlipRunning = false
    @Published var scrollFlipEnabled: Bool {
        didSet {
            UserDefaults.standard.set(scrollFlipEnabled, forKey: Self.scrollFlipDefaultsKey)
            if scrollFlipEnabled {
                _ = startScrollFlip()
            } else {
                stopScrollFlip()
            }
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

    func start() {
        if scrollFlipEnabled {
            _ = startScrollFlip()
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
                }
            }
    }

    func stop() {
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
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func toggleScrollFlip() {
        scrollFlipEnabled.toggle()
    }

    @discardableResult
    func startScrollFlip() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if tap != nil { return true }
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.async {
                self.scrollFlipRunning = false
                self.lastStatus = "Cần cấp quyền Accessibility để đảo cuộn chuột ngoài."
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
            self.lastStatus = "Đang đảo cuộn chuột ngoài."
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
