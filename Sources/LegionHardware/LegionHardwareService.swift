import AppKit
import Combine
import CoreGraphics
import Foundation

private func legionDisplayReconfigCallback(
    _ display: CGDirectDisplayID,
    _ flags: CGDisplayChangeSummaryFlags,
    _ userInfo: UnsafeMutableRawPointer?
) {
    guard (flags.rawValue & CGDisplayChangeSummaryFlags.beginConfigurationFlag.rawValue) == 0,
          let userInfo else {
        return
    }
    let service = Unmanaged<LegionHardwareService>.fromOpaque(userInfo).takeUnretainedValue()
    let rawFlags = flags.rawValue
    Task { @MainActor [weak service] in
        service?.handleDisplayReconfiguration(displayID: display, rawFlags: rawFlags)
    }
}

/// High-level `@MainActor` facade aggregating all hardware bridges for SwiftUI views.
@MainActor
public final class LegionHardwareService: ObservableObject, LegionHardwareProviding {
    public let ideaVPC: IdeaVPCBridge
    public let zenPM: AMDZenPMBridge
    public let display: DisplayBridge
    public let keyboard: KeyboardLightBridge
    public let system: PowerAndSystemBridge

    @Published public private(set) var snapshot: SystemSnapshot
    @Published public private(set) var lastActionResult: ControlActionResult?

    private var telemetryTimer: Timer?
    private var utilityRefreshCounter = 0
    private var willSleepObserver: NSObjectProtocol?
    private var didWakeObserver: NSObjectProtocol?
    private var screensDidWakeObserver: NSObjectProtocol?
    private var displayReconfigRegistered = false
    private var postWakeGuardUntil: Date?
    private var activeWakeDisplayTarget: (width: Int, height: Int, refreshRate: Int, hiDPI: Bool)?
    private var didPerformWakeBounce = false
    private var isRestoringWakeDisplay = false
    private var wakeRestoreWorkItem: DispatchWorkItem?
    private var wakeVerifyWorkItem: DispatchWorkItem?
    private var keyboardRestoreWorkItem: DispatchWorkItem?
    private var preSleepDisplayTarget: (width: Int, height: Int, refreshRate: Int, hiDPI: Bool)?
    private var preSleepKeyboardState: (mode: KeyboardBacklightMode, zones: [RGBColorValue], brightness: Int)?

    public init(
        ideaVPC: IdeaVPCBridge = IdeaVPCBridge(),
        zenPM: AMDZenPMBridge = AMDZenPMBridge(),
        display: DisplayBridge = DisplayBridge(),
        keyboard: KeyboardLightBridge = KeyboardLightBridge(),
        system: PowerAndSystemBridge = PowerAndSystemBridge()
    ) {
        self.ideaVPC = ideaVPC
        self.zenPM = zenPM
        self.display = display
        self.keyboard = keyboard
        self.system = system

        let automation = system.loadAutomationConfig()
        self.snapshot = SystemSnapshot(
            automation: automation,
            lastUpdated: Date()
        )
    }

    public static let autoHiDPIEnabledKey = "legion.toolkit.autoHiDPI.enabled"
    public static let autoHiDPIWidthKey = "legion.toolkit.autoHiDPI.width"
    public static let autoHiDPIHeightKey = "legion.toolkit.autoHiDPI.height"
    public static let autoHiDPIHzKey = "legion.toolkit.autoHiDPI.hz"
    public static let bootLoDPIThenHiDPIKey = "legion.toolkit.bootLoDPIThenHiDPI"
    public static let batteryLoDPISaverKey = "legion.toolkit.batteryLoDPISaver"

    public func startMonitoring() {
        display.restoreColorSync()
        migrateAndApplyAutoHiDPIOnLaunch()
        if system.scrollFlip.isEnabledPreference && system.scrollFlip.isPermissionGranted {
            _ = system.scrollFlip.start()
        }
        refreshAll()
        system.startPowerWatcher { [weak self] onAC in
            Task { @MainActor [weak self] in
                self?.handlePowerTransition(onAC: onAC)
            }
        }

        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollFastTelemetry()
            }
        }
        if let telemetryTimer {
            RunLoop.main.add(telemetryTimer, forMode: .common)
        }

        registerSleepWakeObservers()
    }

    public func stopMonitoring() {
        unregisterSleepWakeObservers()
        telemetryTimer?.invalidate()
        telemetryTimer = nil
        system.stopPowerWatcher()
        system.scrollFlip.stop()
        display.restoreColorSync()
        system.setCaffeinateEnabled(false)
    }

    private func registerSleepWakeObservers() {
        unregisterSleepWakeObservers()
        let nc = NSWorkspace.shared.notificationCenter
        willSleepObserver = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWillSleep()
            }
        }
        didWakeObserver = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWakeEvent(source: "didWake")
            }
        }
        screensDidWakeObserver = nc.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWakeEvent(source: "screensDidWake")
            }
        }
        let regErr = CGDisplayRegisterReconfigurationCallback(
            legionDisplayReconfigCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
        displayReconfigRegistered = (regErr == .success)
    }

    private func unregisterSleepWakeObservers() {
        cancelWakeDisplayWorkItems()
        keyboardRestoreWorkItem?.cancel()
        keyboardRestoreWorkItem = nil
        if displayReconfigRegistered {
            CGDisplayRemoveReconfigurationCallback(
                legionDisplayReconfigCallback,
                Unmanaged.passUnretained(self).toOpaque()
            )
            displayReconfigRegistered = false
        }
        let nc = NSWorkspace.shared.notificationCenter
        if let willSleepObserver {
            nc.removeObserver(willSleepObserver)
            self.willSleepObserver = nil
        }
        if let didWakeObserver {
            nc.removeObserver(didWakeObserver)
            self.didWakeObserver = nil
        }
        if let screensDidWakeObserver {
            nc.removeObserver(screensDidWakeObserver)
            self.screensDidWakeObserver = nil
        }
    }

    private func cancelWakeDisplayWorkItems() {
        wakeRestoreWorkItem?.cancel()
        wakeRestoreWorkItem = nil
        wakeVerifyWorkItem?.cancel()
        wakeVerifyWorkItem = nil
    }

    private func clearWakeDisplayGuard() {
        postWakeGuardUntil = nil
        activeWakeDisplayTarget = nil
        cancelWakeDisplayWorkItems()
    }

    private func loadPreferredHiDPITargetFromDefaults() -> (width: Int, height: Int, refreshRate: Int, hiDPI: Bool)? {
        let ud = UserDefaults.standard
        guard ud.bool(forKey: Self.autoHiDPIEnabledKey) else { return nil }
        let w = ud.integer(forKey: Self.autoHiDPIWidthKey)
        let h = ud.integer(forKey: Self.autoHiDPIHeightKey)
        guard w > 0, h > 0 else { return nil }
        let hz = ud.integer(forKey: Self.autoHiDPIHzKey)
        return (w, h, hz, true)
    }

    private func savePreferredHiDPITarget(width: Int, height: Int, refreshRate: Int, enabled: Bool) {
        let ud = UserDefaults.standard
        ud.set(enabled, forKey: Self.autoHiDPIEnabledKey)
        ud.set(width, forKey: Self.autoHiDPIWidthKey)
        ud.set(height, forKey: Self.autoHiDPIHeightKey)
        ud.set(refreshRate, forKey: Self.autoHiDPIHzKey)
    }

    private func migrateAndApplyAutoHiDPIOnLaunch() {
        let ud = UserDefaults.standard
        if ud.object(forKey: Self.autoHiDPIEnabledKey) == nil,
           let migrated = loadPreferredHiDPITargetFromLaunchAgent() {
            savePreferredHiDPITarget(
                width: migrated.width,
                height: migrated.height,
                refreshRate: migrated.refreshRate,
                enabled: true
            )
            display.appendWakeLog("autoHiDPI: migrated \(migrated.width)x\(migrated.height) @\(migrated.refreshRate)Hz from LaunchAgent")
        }
        guard let target = loadPreferredHiDPITargetFromDefaults() else { return }
        let snap = display.readSnapshot()
        if let cur = snap.currentMode,
           cur.isHiDPI,
           cur.width == target.width,
           cur.height == target.height,
           (target.refreshRate == 0 || cur.refreshRate == target.refreshRate) {
            return
        }
        let batterySaver = ud.bool(forKey: Self.batteryLoDPISaverKey)
        if batterySaver, !system.readBatterySnapshot().externalConnected {
            display.appendWakeLog("autoHiDPI: on battery + batteryLoDPISaver enabled, staying LoDPI")
            return
        }

        let bootLoDPIDelay = ud.object(forKey: Self.bootLoDPIThenHiDPIKey) == nil
            ? true
            : ud.bool(forKey: Self.bootLoDPIThenHiDPIKey)
        if bootLoDPIDelay {
            display.appendWakeLog("autoHiDPI: deferring switch to \(target.width)x\(target.height) @\(target.refreshRate)Hz HiDPI by 1.5s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                let nowAC = self.system.readBatterySnapshot().externalConnected
                if UserDefaults.standard.bool(forKey: Self.batteryLoDPISaverKey), !nowAC {
                    return
                }
                _ = self.display.switchMode(
                    width: target.width,
                    height: target.height,
                    refreshRate: target.refreshRate > 0 ? target.refreshRate : nil,
                    hiDPI: true,
                    persist: false
                )
            }
            return
        }

        _ = display.switchMode(
            width: target.width,
            height: target.height,
            refreshRate: target.refreshRate > 0 ? target.refreshRate : nil,
            hiDPI: true,
            persist: false
        )
    }

    private func loadPreferredHiDPITargetFromLaunchAgent() -> (width: Int, height: Int, refreshRate: Int, hiDPI: Bool)? {
        let plistURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.local.legion-display.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let args = dict["ProgramArguments"] as? [String],
              let setIdx = args.firstIndex(of: "set"),
              args.count > setIdx + 2,
              let w = Int(args[setIdx + 1]),
              let h = Int(args[setIdx + 2]) else {
            return nil
        }
        let isHiDPI = args.contains("--hidpi")
        guard isHiDPI else { return nil }
        let hz = (args.count > setIdx + 3 ? Int(args[setIdx + 3]) : nil) ?? 0
        return (w, h, hz, true)
    }

    private func handleWillSleep() {
        cancelWakeDisplayWorkItems()
        keyboardRestoreWorkItem?.cancel()
        keyboardRestoreWorkItem = nil
        postWakeGuardUntil = nil
        activeWakeDisplayTarget = nil
        didPerformWakeBounce = false

        let dispSnap = display.readSnapshot()
        if let cur = dispSnap.currentMode, cur.isHiDPI {
            preSleepDisplayTarget = (cur.width, cur.height, cur.refreshRate, true)
        } else {
            preSleepDisplayTarget = loadPreferredHiDPITargetFromDefaults() ?? loadPreferredHiDPITargetFromLaunchAgent()
        }
        if let t = preSleepDisplayTarget {
            display.appendWakeLog("willSleep: saved target \(t.width)x\(t.height) @\(t.refreshRate)Hz HiDPI=\(t.hiDPI)")
        }

        let kb = keyboard.probeState()
        snapshot.keyboard = kb
        if kb.canOpenHID && kb.mode != .off && kb.brightness > 0 {
            preSleepKeyboardState = (kb.mode, kb.zones, kb.brightness)
            let (_, updatedKB) = keyboard.setBrightness(0)
            snapshot.keyboard = updatedKB
        } else {
            preSleepKeyboardState = nil
        }
    }

    private func handleWakeEvent(source: String) {
        postWakeGuardUntil = Date().addingTimeInterval(15.0)
        guard let target = preSleepDisplayTarget
            ?? activeWakeDisplayTarget
            ?? loadPreferredHiDPITargetFromDefaults()
            ?? loadPreferredHiDPITargetFromLaunchAgent() else {
            preSleepDisplayTarget = nil
            return
        }
        activeWakeDisplayTarget = target
        preSleepDisplayTarget = nil

        display.appendWakeLog("wakeEvent(\(source)): guard=15s target=\(target.width)x\(target.height) @\(target.refreshRate)Hz HiDPI=\(target.hiDPI)")

        if let savedKB = preSleepKeyboardState {
            preSleepKeyboardState = nil
            keyboardRestoreWorkItem?.cancel()
            let kbItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let (_, updatedKB) = self.keyboard.apply(
                    mode: savedKB.mode,
                    zones: savedKB.zones,
                    brightness: savedKB.brightness
                )
                self.snapshot.keyboard = updatedKB
            }
            keyboardRestoreWorkItem = kbItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: kbItem)
        }

        scheduleDebouncedWakeDisplayRestore(delay: 2.5, verifyDelay: 5.5, reason: source)
    }

    fileprivate func handleDisplayReconfiguration(displayID: CGDirectDisplayID, rawFlags: UInt32) {
        guard let until = postWakeGuardUntil, Date() < until else {
            return
        }
        guard !isRestoringWakeDisplay, displayID == display.resolveInternalDisplayID() else {
            return
        }
        guard let target = activeWakeDisplayTarget else {
            return
        }
        if !display.currentModeMatches(
            width: target.width,
            height: target.height,
            refreshRate: target.refreshRate,
            hiDPI: target.hiDPI
        ) {
            display.appendWakeLog(
                String(format: "reconfig drift during wake guard (flags=0x%x): scheduling restore", rawFlags)
            )
            scheduleDebouncedWakeDisplayRestore(delay: 1.2, verifyDelay: 3.5, reason: "reconfig")
        }
    }

    private func scheduleDebouncedWakeDisplayRestore(delay: TimeInterval, verifyDelay: TimeInterval, reason: String) {
        cancelWakeDisplayWorkItems()

        let restoreItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let target = self.activeWakeDisplayTarget,
                  let until = self.postWakeGuardUntil,
                  Date() < until else {
                return
            }
            guard !self.isRestoringWakeDisplay else { return }
            self.isRestoringWakeDisplay = true
            let allowBounce = !self.didPerformWakeBounce
            self.didPerformWakeBounce = true
            let displayBridge = self.display
            displayBridge.appendWakeLog("scheduled restore (\(reason)) running allowBounce=\(allowBounce)")

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                _ = displayBridge.restoreModeAfterWake(
                    width: target.width,
                    height: target.height,
                    refreshRate: target.refreshRate,
                    hiDPI: target.hiDPI,
                    allowBounceIfAlreadyMatching: allowBounce
                )
                let updatedDisplay = displayBridge.readSnapshot()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.snapshot.display = updatedDisplay
                    self.snapshot.lastUpdated = Date()
                    self.isRestoringWakeDisplay = false
                }
            }
        }
        wakeRestoreWorkItem = restoreItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: restoreItem)

        let verifyItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let target = self.activeWakeDisplayTarget,
                  let until = self.postWakeGuardUntil,
                  Date() < until,
                  !self.isRestoringWakeDisplay else {
                return
            }
            if self.display.currentModeMatches(
                width: target.width,
                height: target.height,
                refreshRate: target.refreshRate,
                hiDPI: target.hiDPI
            ) {
                self.display.appendWakeLog("verify(\(reason)): mode OK")
                return
            }
            self.isRestoringWakeDisplay = true
            let displayBridge = self.display
            displayBridge.appendWakeLog("verify(\(reason)): mode still off-target, direct restore")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                _ = displayBridge.restoreModeAfterWake(
                    width: target.width,
                    height: target.height,
                    refreshRate: target.refreshRate,
                    hiDPI: target.hiDPI,
                    allowBounceIfAlreadyMatching: false
                )
                let updatedDisplay = displayBridge.readSnapshot()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.snapshot.display = updatedDisplay
                    self.snapshot.lastUpdated = Date()
                    self.isRestoringWakeDisplay = false
                }
            }
        }
        wakeVerifyWorkItem = verifyItem
        DispatchQueue.main.asyncAfter(deadline: .now() + verifyDelay, execute: verifyItem)
    }

    public func refreshAll() {
        let vpc = ideaVPC.readSnapshot()
        let zen = zenPM.readSnapshot()
        let battery = system.readBatterySnapshot()
        let disp = display.readSnapshot()
        let kb = keyboard.probeState()
        let gpu = system.readGPUStatus()
        let utils = system.readUtilityStatus()
        let automation = system.loadAutomationConfig()

        snapshot = SystemSnapshot(
            ideaVPC: vpc,
            zenPM: zen,
            battery: battery,
            display: disp,
            keyboard: kb,
            gpu: gpu,
            utilities: utils,
            automation: automation,
            lastUpdated: Date()
        )
    }

    private func pollFastTelemetry() {
        let vpc = ideaVPC.readSnapshot()
        let zen = zenPM.readSnapshot()
        let battery = system.readBatterySnapshot()
        snapshot.ideaVPC = vpc
        snapshot.zenPM = zen
        snapshot.battery = battery
        snapshot.lastUpdated = Date()

        utilityRefreshCounter += 1
        if utilityRefreshCounter >= 5 {
            utilityRefreshCounter = 0
            snapshot.utilities = system.readUtilityStatus()
            snapshot.display = display.readSnapshot()
        }
    }

    private func handlePowerTransition(onAC: Bool) {
        snapshot.battery = system.readBatterySnapshot()
        snapshot.lastUpdated = Date()

        let config = snapshot.automation
        guard config.enabled else { return }

        let rule = onAC ? config.onAC : config.onBattery
        _ = setSmartFanMode(rule.smartFanMode)
        let targetHz = rule.refreshRate > 0 ? rule.refreshRate : (snapshot.display.availableRefreshRates.max() ?? 0)
        if targetHz > 0 {
            _ = setRefreshRate(targetHz, persist: false)
        }
        if rule.applyPowerLimits {
            _ = setCPUPowerLimits(sustained: rule.sustainedWatts, boost: rule.boostWatts)
        }
        applyBatteryLoDPISaverIfNeeded(onAC: onAC)
    }

    private func applyBatteryLoDPISaverIfNeeded(onAC: Bool) {
        let ud = UserDefaults.standard
        guard ud.bool(forKey: Self.batteryLoDPISaverKey) else { return }
        if !onAC {
            // Prefer lightweight 1600x900 @60Hz LoDPI; fallback to 2560x1440 @60Hz LoDPI.
            let res1 = display.switchMode(width: 1600, height: 900, refreshRate: 60, hiDPI: false, persist: false)
            if !res1.success {
                _ = display.switchMode(width: 2560, height: 1440, refreshRate: 60, hiDPI: false, persist: false)
            }
            display.appendWakeLog("batteryLoDPISaver: switched to LoDPI 60Hz on battery")
        } else if let target = loadPreferredHiDPITargetFromDefaults() {
            _ = display.switchMode(
                width: target.width,
                height: target.height,
                refreshRate: target.refreshRate > 0 ? target.refreshRate : nil,
                hiDPI: true,
                persist: false
            )
            display.appendWakeLog("batteryLoDPISaver: restored \(target.width)x\(target.height) @\(target.refreshRate)Hz HiDPI on AC")
        }
    }

    private func record(_ result: ControlActionResult, updatedVPC: IdeaVPCSnapshot? = nil) -> ControlActionResult {
        if let updatedVPC {
            snapshot.ideaVPC = updatedVPC
        }
        snapshot.lastUpdated = Date()
        lastActionResult = result
        return result
    }

    // MARK: - IdeaVPC Controls

    @discardableResult
    public func setSmartFanMode(_ mode: SmartFanMode) -> ControlActionResult {
        let (res, snap) = ideaVPC.setSmartFanMode(mode)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setConservationMode(_ enabled: Bool) -> ControlActionResult {
        let (res, snap) = ideaVPC.setConservationMode(enabled)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setRapidChargeMode(_ enabled: Bool) -> ControlActionResult {
        let (res, snap) = ideaVPC.setRapidChargeMode(enabled)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setAlwaysOnUSBState(_ state: AlwaysOnUSBState) -> ControlActionResult {
        let (res, snap) = ideaVPC.setAlwaysOnUSBState(state)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setFnLock(_ enabled: Bool) -> ControlActionResult {
        let (res, snap) = ideaVPC.setFnLock(enabled)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setDisplayOverDrive(_ enabled: Bool) -> ControlActionResult {
        let (res, snap) = ideaVPC.setDisplayOverDrive(enabled)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setWinKeyLock(_ enabled: Bool) -> ControlActionResult {
        let (res, snap) = ideaVPC.setWinKeyLock(enabled)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setTouchpadLock(_ enabled: Bool) -> ControlActionResult {
        let (res, snap) = ideaVPC.setTouchpadLock(enabled)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setCPUPowerLimits(sustained: Int?, boost: Int?) -> ControlActionResult {
        let ranges = snapshot.ideaVPC.powerLimits
        var messages: [String] = []
        var allOK = true
        var latestSnap: IdeaVPCSnapshot?

        if let sustained {
            let clamped = ranges.sustainedRange.clamped(sustained)
            let (res, snap) = ideaVPC.setCPUSustainedPower(clamped)
            allOK = allOK && res.success
            messages.append(res.message)
            latestSnap = snap ?? latestSnap
        }
        if let boost {
            let clamped = ranges.boostRange.clamped(boost)
            let (res, snap) = ideaVPC.setCPUBoostPower(clamped)
            allOK = allOK && res.success
            messages.append(res.message)
            latestSnap = snap ?? latestSnap
        }

        let summary = messages.isEmpty ? "Không có thay đổi giới hạn công suất." : messages.joined(separator: " ")
        return record(
            ControlActionResult(success: allOK, property: "CPUPowerLimits", message: summary),
            updatedVPC: latestSnap
        )
    }

    @discardableResult
    public func setPowerLimit(key: String, value: Int) -> ControlActionResult {
        let clamped: Int
        if let range = snapshot.ideaVPC.powerLimits.extendedRanges[key] {
            clamped = range.clamped(value)
        } else {
            clamped = value
        }
        let (res, snap) = ideaVPC.setPowerLimit(key: key, value: clamped)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func resetCPUPowerLimits() -> ControlActionResult {
        let (res, snap) = ideaVPC.resetCPUPowerLimits()
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setFanFullSpeed(_ enabled: Bool) -> ControlActionResult {
        let (res, snap) = ideaVPC.setFanFullSpeed(enabled)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setCustomFanCurve(_ levels: [Int]) -> ControlActionResult {
        let (res, snap) = ideaVPC.setCustomFanCurve(levels)
        return record(res, updatedVPC: snap)
    }

    @discardableResult
    public func setZenPM(boost: Bool?, epp: Int?) -> ControlActionResult {
        let (res, zen) = zenPM.apply(boost: boost, epp: epp)
        snapshot.zenPM = zen
        snapshot.lastUpdated = Date()
        lastActionResult = res
        return res
    }

    // MARK: - Display Controls

    @discardableResult
    public func setDisplayPreset(_ preset: DisplayPreset, refreshRate: Int? = nil, persist: Bool = false) -> ControlActionResult {
        clearWakeDisplayGuard()
        let targetHz = refreshRate ?? snapshot.display.currentMode?.refreshRate
        let res = display.switchMode(
            width: preset.width,
            height: preset.height,
            refreshRate: targetHz,
            hiDPI: preset.isHiDPI,
            persist: persist
        )
        if res.success && preset.isHiDPI && persist {
            savePreferredHiDPITarget(
                width: preset.width,
                height: preset.height,
                refreshRate: targetHz ?? 0,
                enabled: true
            )
            snapshot.utilities = system.readUtilityStatus()
        }
        snapshot.display = display.readSnapshot()
        return record(res)
    }

    @discardableResult
    public func setRefreshRate(_ hz: Int, persist: Bool = false) -> ControlActionResult {
        clearWakeDisplayGuard()
        let res = display.setRefreshRate(hz, persist: persist)
        snapshot.display = display.readSnapshot()
        return record(res)
    }

    public func setSoftwareBrightness(_ value: Double) {
        display.setSoftwareBrightness(value)
        snapshot.display.softwareBrightness = min(1.0, max(0.25, value))
    }

    // MARK: - Keyboard Backlight Controls

    public func refreshKeyboardBacklight() {
        snapshot.keyboard = keyboard.probeState()
        snapshot.lastUpdated = Date()
    }

    @discardableResult
    public func setKeyboardBrightness(_ level: Int) -> ControlActionResult {
        let clamped = min(2, max(0, level))
        // Route white-only / 0xC102 keyboards through IdeaVPC BacklightLevel (WMI Lighting / ACPI KBLC).
        if snapshot.ideaVPC.isAvailable("BacklightLevel"),
           (!snapshot.keyboard.deviceDetected || snapshot.keyboard.isWhiteOnlyFallback) {
            let (res, vpcSnap) = ideaVPC.setKeyboardBacklightLevel(clamped)
            return record(res, updatedVPC: vpcSnap)
        }
        let (res, kb) = keyboard.setBrightness(clamped)
        snapshot.keyboard = kb
        return record(res)
    }

    @discardableResult
    public func setKeyboardMode(
        _ mode: KeyboardBacklightMode,
        zones: [RGBColorValue]? = nil,
        brightness: Int? = nil
    ) -> ControlActionResult {
        let (res, kb) = keyboard.apply(mode: mode, zones: zones, brightness: brightness)
        snapshot.keyboard = kb
        return record(res)
    }

    public func openInputMonitoringSettings() {
        keyboard.openInputMonitoringSettings()
    }

    // MARK: - System Utilities & Automation

    @discardableResult
    public func setMouseScrollFlipEnabled(_ enabled: Bool) -> ControlActionResult {
        system.scrollFlip.isEnabledPreference = enabled
        if enabled {
            if system.scrollFlip.isPermissionGranted && system.scrollFlip.start() {
                // Built-in active; disable standalone LaunchAgent if present to avoid double-inversion.
                if snapshot.utilities.mouseScrollFlipInstalled {
                    _ = system.setLaunchAgentEnabled(label: PowerAndSystemBridge.mouseScrollFlipLabel, enabled: false)
                }
                snapshot.utilities = system.readUtilityStatus()
                return record(ControlActionResult(success: true, property: "MouseScrollFlip", message: "Đã bật đảo cuộn chuột tích hợp."))
            }
            // Fall back to existing standalone LaunchAgent if Accessibility hasn't been granted to LegionToolkit yet.
            if snapshot.utilities.mouseScrollFlipInstalled {
                let res = system.setLaunchAgentEnabled(label: PowerAndSystemBridge.mouseScrollFlipLabel, enabled: true)
                snapshot.utilities = system.readUtilityStatus()
                return record(res)
            }
            system.scrollFlip.requestAccessibilityPrompt()
            snapshot.utilities = system.readUtilityStatus()
            return record(ControlActionResult(success: false, property: "MouseScrollFlip", message: "Cần cấp quyền Accessibility cho Legion Toolkit."))
        } else {
            system.scrollFlip.stop()
            if snapshot.utilities.mouseScrollFlipInstalled {
                _ = system.setLaunchAgentEnabled(label: PowerAndSystemBridge.mouseScrollFlipLabel, enabled: false)
            }
            snapshot.utilities = system.readUtilityStatus()
            return record(ControlActionResult(success: true, property: "MouseScrollFlip", message: "Đã tắt đảo cuộn chuột."))
        }
    }

    @discardableResult
    public func setAutoHiDPIEnabled(_ enabled: Bool) -> ControlActionResult {
        if enabled, let cur = snapshot.display.currentMode, cur.isHiDPI {
            savePreferredHiDPITarget(width: cur.width, height: cur.height, refreshRate: cur.refreshRate, enabled: true)
        } else {
            UserDefaults.standard.set(enabled, forKey: Self.autoHiDPIEnabledKey)
        }
        snapshot.utilities = system.readUtilityStatus()
        return record(ControlActionResult(
            success: true,
            property: "AutoHiDPI",
            message: enabled ? "Đã bật tự áp dụng HiDPI tích hợp khi đăng nhập & wake." : "Đã tắt tự áp dụng HiDPI tích hợp."
        ))
    }

    @discardableResult
    public func setBootLoDPIThenHiDPI(_ enabled: Bool) -> ControlActionResult {
        UserDefaults.standard.set(enabled, forKey: Self.bootLoDPIThenHiDPIKey)
        snapshot.utilities = system.readUtilityStatus()
        return record(ControlActionResult(
            success: true,
            property: "BootLoDPIThenHiDPI",
            message: enabled
                ? "Đăng nhập nhẹ ở LoDPI rồi tự chuyển sang HiDPI sau 1.5s."
                : "Đã tắt trễ LoDPI→HiDPI khi đăng nhập."
        ))
    }

    @discardableResult
    public func setBatteryLoDPISaver(_ enabled: Bool) -> ControlActionResult {
        UserDefaults.standard.set(enabled, forKey: Self.batteryLoDPISaverKey)
        snapshot.utilities = system.readUtilityStatus()
        if enabled {
            applyBatteryLoDPISaverIfNeeded(onAC: snapshot.battery.externalConnected)
        }
        return record(ControlActionResult(
            success: true,
            property: "BatteryLoDPISaver",
            message: enabled
                ? "Đã bật: dùng pin tự về LoDPI 60Hz, cắm sạc tự về HiDPI."
                : "Đã tắt chế độ màn nhẹ khi dùng pin."
        ))
    }

    @discardableResult
    public func setLegionDisplayAgentEnabled(_ enabled: Bool) -> ControlActionResult {
        let res = system.setLaunchAgentEnabled(label: PowerAndSystemBridge.legionDisplayLabel, enabled: enabled)
        snapshot.utilities = system.readUtilityStatus()
        return record(res)
    }

    public func setCaffeinateEnabled(_ enabled: Bool) {
        system.setCaffeinateEnabled(enabled)
        snapshot.utilities.caffeinateActive = system.isCaffeinateActive
        snapshot.lastUpdated = Date()
    }

    public func updateAutomationConfig(_ config: PowerAutomationConfig) {
        system.saveAutomationConfig(config)
        snapshot.automation = config
        snapshot.lastUpdated = Date()
    }
}
