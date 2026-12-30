// SPDX-License-Identifier: GPL-2.0-only
import Combine
import CoreGraphics
import Darwin
import Foundation

struct LegionDisplayMode: Equatable {
    let modeNumber: Int
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Int
    let depth: Int
    let density: Float
    let isHiDPI: Bool
    let flags: UInt32
    let ioFlags: UInt32
    let ioModeID: UInt32

    var badge: String {
        "\(width)×\(height) \(isHiDPI ? "HiDPI" : "LoDPI")"
    }
}

struct LegionDisplayPreset: Identifiable, Equatable {
    var id: String { "\(width)x\(height)-\(isHiDPI ? "hidpi" : "lodpi")" }
    let width: Int
    let height: Int
    let isHiDPI: Bool
    let availableHz: [Int]

    var label: String {
        "\(width)×\(height) \(isHiDPI ? "HiDPI" : "Native")"
    }
}

/// Direct SkyLight display mode enumerator/switcher + wake bounce restore + boot LoDPI→HiDPI delay
/// + opt-in battery LoDPI 60Hz saver. Intentionally omits any software brightness slider.
final class DisplayManager: ObservableObject {
    static let shared = DisplayManager()

    static let autoHiDPIEnabledKey = "legion.toolkit.autoHiDPI.enabled"
    static let autoHiDPIWidthKey = "legion.toolkit.autoHiDPI.width"
    static let autoHiDPIHeightKey = "legion.toolkit.autoHiDPI.height"
    static let autoHiDPIHzKey = "legion.toolkit.autoHiDPI.hz"
    static let bootLoDPIThenHiDPIKey = "legion.toolkit.bootLoDPIThenHiDPI"
    static let batteryLoDPISaverKey = "legion.toolkit.batteryLoDPISaver"

    private static let skyLightPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    private static let descByteCount = 256

    private typealias SLSGetNumFn = @convention(c) (UInt32, UnsafeMutablePointer<Int32>) -> Int32
    private typealias SLSGetCurFn = @convention(c) (UInt32, UnsafeMutablePointer<Int32>) -> Int32
    private typealias SLSGetDescFn = @convention(c) (UInt32, Int32, UnsafeMutableRawPointer, Int32) -> Int32
    private typealias SLSBeginFn = @convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
    private typealias SLSConfigFn = @convention(c) (UnsafeMutableRawPointer, UInt32, Int32) -> Int32
    private typealias SLSCompleteFn = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32
    private typealias SLSCancelFn = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private let lock = NSLock()
    private var handle: UnsafeMutableRawPointer?
    private var fnGetNum: SLSGetNumFn?
    private var fnGetCur: SLSGetCurFn?
    private var fnGetDesc: SLSGetDescFn?
    private var fnBegin: SLSBeginFn?
    private var fnConfig: SLSConfigFn?
    private var fnComplete: SLSCompleteFn?
    private var fnCancel: SLSCancelFn?

    @Published private(set) var currentMode: LegionDisplayMode?
    @Published private(set) var presets: [LegionDisplayPreset] = []
    @Published private(set) var availableRefreshRates: [Int] = []
    @Published private(set) var lastStatus: String = ""
    @Published var bootLoDPIThenHiDPI: Bool {
        didSet { UserDefaults.standard.set(bootLoDPIThenHiDPI, forKey: Self.bootLoDPIThenHiDPIKey) }
    }
    @Published var batteryLoDPISaver: Bool {
        didSet {
            UserDefaults.standard.set(batteryLoDPISaver, forKey: Self.batteryLoDPISaverKey)
            if batteryLoDPISaver {
                applyBatterySaverIfNeeded(onBattery: HardwareManager.shared.liveBattery?.externalPower.map { !$0 } ?? false)
            }
        }
    }

    private init() {
        let ud = UserDefaults.standard
        bootLoDPIThenHiDPI = ud.object(forKey: Self.bootLoDPIThenHiDPIKey) == nil
            ? true : ud.bool(forKey: Self.bootLoDPIThenHiDPIKey)
        batteryLoDPISaver = ud.bool(forKey: Self.batteryLoDPISaverKey)
        _ = loadSkyLight()
        refresh()
    }

    private func loadSkyLight() -> Bool {
        if fnGetNum != nil { return true }
        guard let h = dlopen(Self.skyLightPath, RTLD_LAZY) else { return false }
        handle = h
        func sym<T>(_ name: String, as _: T.Type) -> T? {
            guard let ptr = dlsym(h, name) else { return nil }
            return unsafeBitCast(ptr, to: T.self)
        }
        fnGetNum = sym("SLSGetNumberOfDisplayModes", as: SLSGetNumFn.self)
        fnGetCur = sym("SLSGetCurrentDisplayMode", as: SLSGetCurFn.self)
        fnGetDesc = sym("SLSGetDisplayModeDescriptionOfLength", as: SLSGetDescFn.self)
        fnBegin = sym("SLSBeginDisplayConfiguration", as: SLSBeginFn.self)
        fnConfig = sym("SLSConfigureDisplayMode", as: SLSConfigFn.self)
        fnComplete = sym("SLSCompleteDisplayConfiguration", as: SLSCompleteFn.self)
        fnCancel = sym("SLSCancelDisplayConfiguration", as: SLSCancelFn.self)
        return fnGetNum != nil && fnGetCur != nil && fnGetDesc != nil &&
            fnBegin != nil && fnConfig != nil && fnComplete != nil && fnCancel != nil
    }

    private func resolveInternalDisplayID() -> CGDirectDisplayID {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        if CGGetActiveDisplayList(16, &displays, &count) == .success {
            for i in 0..<Int(count) where CGDisplayIsBuiltin(displays[i]) != 0 {
                return displays[i]
            }
        }
        return CGMainDisplayID()
    }

    private func parseMode(from raw: UnsafeRawPointer) -> LegionDisplayMode {
        let modeNumber = raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
        let flags = raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
        let width = raw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
        let height = raw.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
        let depth = raw.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
        let refreshRate = raw.loadUnaligned(fromByteOffset: 36, as: UInt32.self)
        let freq = raw.loadUnaligned(fromByteOffset: 190, as: UInt16.self)
        let ioFlags = raw.loadUnaligned(fromByteOffset: 192, as: UInt32.self)
        let ioModeID = raw.loadUnaligned(fromByteOffset: 196, as: UInt32.self)
        let pixelWidth = raw.loadUnaligned(fromByteOffset: 200, as: UInt32.self)
        let pixelHeight = raw.loadUnaligned(fromByteOffset: 204, as: UInt32.self)
        let density = raw.loadUnaligned(fromByteOffset: 208, as: Float.self)
        return LegionDisplayMode(
            modeNumber: Int(modeNumber),
            width: Int(width),
            height: Int(height),
            pixelWidth: Int(pixelWidth),
            pixelHeight: Int(pixelHeight),
            refreshRate: freq != 0 ? Int(freq) : Int(refreshRate),
            depth: Int(depth),
            density: density,
            isHiDPI: density > 1.0,
            flags: flags,
            ioFlags: ioFlags,
            ioModeID: ioModeID
        )
    }

    private func enumerateLocked(displayID: UInt32) -> (LegionDisplayMode?, [LegionDisplayMode]) {
        guard loadSkyLight(), let fnGetNum, let fnGetCur, let fnGetDesc else { return (nil, []) }
        var count: Int32 = 0
        guard fnGetNum(displayID, &count) == 0, count > 0 else { return (nil, []) }
        var curIdx: Int32 = -1
        _ = fnGetCur(displayID, &curIdx)

        var buffer = [UInt8](repeating: 0, count: Self.descByteCount)
        var modes: [LegionDisplayMode] = []
        var current: LegionDisplayMode?
        for i in 0..<count {
            buffer.withUnsafeMutableBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                memset(base, 0, Self.descByteCount)
                if fnGetDesc(displayID, i, base, Int32(Self.descByteCount)) == 0 {
                    let info = parseMode(from: base)
                    modes.append(info)
                    if Int32(info.modeNumber) == curIdx { current = info }
                }
            }
        }
        return (current, modes)
    }

    func refresh() {
        lock.lock()
        let (cur, all) = enumerateLocked(displayID: resolveInternalDisplayID())
        lock.unlock()

        var grouped: [String: (Int, Int, Bool, Set<Int>)] = [:]
        var maxNative: (Int, Int)?
        for mode in all {
            if !mode.isHiDPI {
                if mode.width * mode.height > (maxNative.map { $0.0 * $0.1 } ?? 0) {
                    maxNative = (mode.width, mode.height)
                }
            } else {
                let key = "\(mode.width)x\(mode.height)-hidpi"
                var entry = grouped[key] ?? (mode.width, mode.height, true, [])
                if mode.refreshRate > 0 { entry.3.insert(mode.refreshRate) }
                grouped[key] = entry
            }
        }
        if let native = maxNative {
            let hz = Set(all.filter { !$0.isHiDPI && $0.width == native.0 && $0.height == native.1 && $0.refreshRate > 0 }.map(\.refreshRate))
            grouped["\(native.0)x\(native.1)-lodpi"] = (native.0, native.1, false, hz)
        }
        let sortedPresets = grouped.values
            .sorted { a, b in
                if a.2 != b.2 { return a.2 && !b.2 }
                return a.0 != b.0 ? a.0 < b.0 : a.1 < b.1
            }
            .map { LegionDisplayPreset(width: $0.0, height: $0.1, isHiDPI: $0.2, availableHz: $0.3.sorted()) }

        let hzList: [Int]
        if let cur {
            let matching = Set(all.filter { $0.width == cur.width && $0.height == cur.height && $0.isHiDPI == cur.isHiDPI && $0.refreshRate > 0 }.map(\.refreshRate))
            hzList = matching.isEmpty ? [max(60, cur.refreshRate)] : matching.sorted()
        } else {
            hzList = Array(Set(all.filter { $0.refreshRate > 0 }.map(\.refreshRate))).sorted()
        }

        DispatchQueue.main.async {
            self.currentMode = cur
            self.presets = sortedPresets
            self.availableRefreshRates = hzList
        }
    }

    @discardableResult
    func switchMode(width: Int, height: Int, refreshRate: Int?, hiDPI: Bool, persistTarget: Bool = true) -> (Bool, String) {
        lock.lock()
        guard loadSkyLight(), let fnBegin, let fnConfig, let fnComplete, let fnCancel else {
            lock.unlock()
            return (false, "SkyLight chưa sẵn sàng.")
        }
        let displayID = resolveInternalDisplayID()
        let (_, all) = enumerateLocked(displayID: displayID)
        let candidates = all.filter { m in
            m.width == width && m.height == height && m.isHiDPI == hiDPI &&
                (refreshRate == nil || refreshRate == 0 || m.refreshRate == refreshRate)
        }
        guard let best = candidates.max(by: { a, b in
            let da = a.depth == 4 ? 2 : (a.depth == 8 ? 1 : 0)
            let db = b.depth == 4 ? 2 : (b.depth == 8 ? 1 : 0)
            if da != db { return da < db }
            if refreshRate == nil && a.refreshRate != b.refreshRate { return a.refreshRate < b.refreshRate }
            return ((a.ioFlags & 1) != 0 ? 1 : 0) < ((b.ioFlags & 1) != 0 ? 1 : 0)
        }) else {
            lock.unlock()
            let msg = "Không tìm thấy \(width)×\(height) \(hiDPI ? "HiDPI" : "LoDPI")."
            DispatchQueue.main.async { self.lastStatus = msg }
            return (false, msg)
        }

        var cfgPtr: UnsafeMutableRawPointer?
        guard fnBegin(&cfgPtr) == 0, let cfg = cfgPtr else {
            lock.unlock()
            return (false, "SLSBeginDisplayConfiguration thất bại.")
        }
        guard fnConfig(cfg, displayID, Int32(best.modeNumber)) == 0 else {
            _ = fnCancel(cfg)
            lock.unlock()
            return (false, "SLSConfigureDisplayMode thất bại.")
        }
        let rc = fnComplete(cfg, (persistTarget && !hiDPI) ? 2 : 0)
        lock.unlock()

        if rc != 0 {
            let msg = "Chuyển chế độ thất bại (mã \(rc))."
            DispatchQueue.main.async { self.lastStatus = msg }
            return (false, msg)
        }

        if persistTarget && hiDPI {
            let ud = UserDefaults.standard
            ud.set(true, forKey: Self.autoHiDPIEnabledKey)
            ud.set(width, forKey: Self.autoHiDPIWidthKey)
            ud.set(height, forKey: Self.autoHiDPIHeightKey)
            ud.set(best.refreshRate, forKey: Self.autoHiDPIHzKey)
        }
        let msg = "Đã chuyển: \(best.badge) @\(best.refreshRate)Hz"
        DispatchQueue.main.async {
            self.lastStatus = msg
            self.refresh()
        }
        return (true, msg)
    }

    @discardableResult
    func setRefreshRate(_ hz: Int) -> (Bool, String) {
        guard let cur = currentMode else { return (false, "Không đọc được mode hiện tại.") }
        return switchMode(width: cur.width, height: cur.height, refreshRate: hz, hiDPI: cur.isHiDPI)
    }

    func savedHiDPITarget() -> (width: Int, height: Int, hz: Int)? {
        let ud = UserDefaults.standard
        guard ud.bool(forKey: Self.autoHiDPIEnabledKey) else { return nil }
        let w = ud.integer(forKey: Self.autoHiDPIWidthKey)
        let h = ud.integer(forKey: Self.autoHiDPIHeightKey)
        let hz = ud.integer(forKey: Self.autoHiDPIHzKey)
        return (w > 0 && h > 0) ? (w, h, hz) : nil
    }

    func applyBootLoDPIDelayIfNeeded() {
        guard let target = savedHiDPITarget() else { return }
        if batteryLoDPISaver, HardwareManager.shared.liveBattery?.externalPower == false {
            return
        }
        let delay: TimeInterval = bootLoDPIThenHiDPI ? 1.5 : 0.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            if self.batteryLoDPISaver, HardwareManager.shared.liveBattery?.externalPower == false {
                return
            }
            _ = self.switchMode(
                width: target.width,
                height: target.height,
                refreshRate: target.hz > 0 ? target.hz : nil,
                hiDPI: true,
                persistTarget: false
            )
        }
    }

    func restoreAfterWake() {
        guard let target = savedHiDPITarget() else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            if self.batteryLoDPISaver, HardwareManager.shared.liveBattery?.externalPower == false {
                return
            }
            _ = self.switchMode(
                width: target.width,
                height: target.height,
                refreshRate: target.hz > 0 ? target.hz : nil,
                hiDPI: true,
                persistTarget: false
            )
        }
    }

    func applyBatterySaverIfNeeded(onBattery: Bool) {
        guard batteryLoDPISaver else { return }
        if onBattery {
            let (ok, _) = switchMode(width: 1600, height: 900, refreshRate: 60, hiDPI: false, persistTarget: false)
            if !ok {
                _ = switchMode(width: 2560, height: 1440, refreshRate: 60, hiDPI: false, persistTarget: false)
            }
        } else if let target = savedHiDPITarget() {
            _ = switchMode(
                width: target.width,
                height: target.height,
                refreshRate: target.hz > 0 ? target.hz : nil,
                hiDPI: true,
                persistTarget: false
            )
        }
    }
}
