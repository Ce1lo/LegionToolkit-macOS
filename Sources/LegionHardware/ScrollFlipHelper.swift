import ApplicationServices
import CoreGraphics
import Foundation

/// Native discrete-wheel scroll inverter (`CGEventTap`) matching `mouse-scroll-flip`.
/// Leaves trackpad / Magic Mouse continuous and momentum scrolling untouched.
public final class ScrollFlipHelper: @unchecked Sendable {
    public static let enabledDefaultsKey = "legion.toolkit.scrollFlipEnabled"

    private let lock = NSLock()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var running: Bool = false

    public init() {}

    deinit {
        stop()
    }

    public var isPermissionGranted: Bool {
        AXIsProcessTrusted()
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    public var isEnabledPreference: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledDefaultsKey) }
    }

    public func requestAccessibilityPrompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    public func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if running { return true }
        guard AXIsProcessTrusted() else {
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
                let helper = Unmanaged<ScrollFlipHelper>.fromOpaque(userInfo).takeUnretainedValue()
                return helper.handleEvent(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0) else {
            CFMachPortInvalidate(eventTap)
            return false
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)

        tap = eventTap
        runLoopSource = source
        running = true
        return true
    }

    public func stop() {
        lock.lock()
        let activeTap = tap
        let activeSource = runLoopSource
        tap = nil
        runLoopSource = nil
        running = false
        lock.unlock()

        if let activeTap {
            CGEvent.tapEnable(tap: activeTap, enable: false)
            CFMachPortInvalidate(activeTap)
        }
        if let activeSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), activeSource, .commonModes)
        }
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let activeTap = tap
            lock.unlock()
            if let activeTap {
                CGEvent.tapEnable(tap: activeTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else {
            return Unmanaged.passUnretained(event)
        }

        // Leave trackpad / Magic Mouse continuous and momentum scrolling untouched.
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 {
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0 ||
            event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
            return Unmanaged.passUnretained(event)
        }

        let lineY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let pointY = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let fixedY = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)

        if lineY != 0 {
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -lineY)
        }
        if pointY != 0 {
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -pointY)
        }
        if fixedY != 0.0 {
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixedY)
        }
        return Unmanaged.passUnretained(event)
    }
}
