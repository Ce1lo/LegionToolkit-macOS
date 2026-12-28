import CoreGraphics
import Darwin
import Foundation

/// Direct SkyLight display mode enumerator/switcher + ColorSync software brightness dimmer.
public final class DisplayBridge: @unchecked Sendable {
    private static let skyLightPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    private static let descByteCount = 256

    private typealias SLSGetNumberOfDisplayModesFn = @convention(c) (UInt32, UnsafeMutablePointer<Int32>) -> Int32
    private typealias SLSGetCurrentDisplayModeFn = @convention(c) (UInt32, UnsafeMutablePointer<Int32>) -> Int32
    private typealias SLSGetDisplayModeDescriptionOfLengthFn = @convention(c) (UInt32, Int32, UnsafeMutableRawPointer, Int32) -> Int32
    private typealias SLSBeginDisplayConfigurationFn = @convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
    private typealias SLSConfigureDisplayModeFn = @convention(c) (UnsafeMutableRawPointer, UInt32, Int32) -> Int32
    private typealias SLSCompleteDisplayConfigurationFn = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32
    private typealias SLSCancelDisplayConfigurationFn = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private let lock = NSLock()
    private let wakeLogLock = NSLock()
    private static let wakeLogPath = "/tmp/legion-display.log"
    private static let wakeLogMaxBytes = 128 * 1024
    private static let wakeLogTrimKeepBytes = 64 * 1024
    private var handle: UnsafeMutableRawPointer?
    private var fnGetNum: SLSGetNumberOfDisplayModesFn?
    private var fnGetCur: SLSGetCurrentDisplayModeFn?
    private var fnGetDesc: SLSGetDisplayModeDescriptionOfLengthFn?
    private var fnBegin: SLSBeginDisplayConfigurationFn?
    private var fnConfig: SLSConfigureDisplayModeFn?
    private var fnComplete: SLSCompleteDisplayConfigurationFn?
    private var fnCancel: SLSCancelDisplayConfigurationFn?

    private var currentBrightness: Double = 1.0
    private var lastError: String?

    public init() {
        _ = loadSkyLight()
    }

    private func loadSkyLight() -> Bool {
        if fnGetNum != nil { return true }
        guard let h = dlopen(Self.skyLightPath, RTLD_LAZY) else {
            lastError = "Không thể mở SkyLight.framework."
            return false
        }
        handle = h

        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(h, name) else { return nil }
            return unsafeBitCast(ptr, to: T.self)
        }

        fnGetNum = sym("SLSGetNumberOfDisplayModes", as: SLSGetNumberOfDisplayModesFn.self)
        fnGetCur = sym("SLSGetCurrentDisplayMode", as: SLSGetCurrentDisplayModeFn.self)
        fnGetDesc = sym("SLSGetDisplayModeDescriptionOfLength", as: SLSGetDisplayModeDescriptionOfLengthFn.self)
        fnBegin = sym("SLSBeginDisplayConfiguration", as: SLSBeginDisplayConfigurationFn.self)
        fnConfig = sym("SLSConfigureDisplayMode", as: SLSConfigureDisplayModeFn.self)
        fnComplete = sym("SLSCompleteDisplayConfiguration", as: SLSCompleteDisplayConfigurationFn.self)
        fnCancel = sym("SLSCancelDisplayConfiguration", as: SLSCancelDisplayConfigurationFn.self)

        let ready = fnGetNum != nil && fnGetCur != nil && fnGetDesc != nil &&
            fnBegin != nil && fnConfig != nil && fnComplete != nil && fnCancel != nil
        if !ready {
            lastError = "Thiếu symbol bắt buộc trong SkyLight.framework."
        }
        return ready
    }

    // Byte offsets matching SLSDisplayModeDesc in legion_display.c (total 256 bytes):
    // 0:   displayModeNumber (UInt32)
    // 4:   flags             (UInt32)
    // 8:   width             (UInt32)
    // 12:  height            (UInt32)
    // 16:  depth             (UInt32)
    // 36:  refreshRate       (UInt32)
    // 184: structSize        (UInt32)
    // 188: reservedHi        (UInt16)
    // 190: freq              (UInt16)
    // 192: ioFlags           (UInt32)
    // 196: ioModeID          (UInt32)
    // 200: pixelWidth        (UInt32)
    // 204: pixelHeight       (UInt32)
    // 208: density           (Float)
    private func parseMode(from raw: UnsafeRawPointer) -> DisplayModeInfo {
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
        let hz = freq != 0 ? Int(freq) : Int(refreshRate)

        return DisplayModeInfo(
            modeNumber: Int(modeNumber),
            width: Int(width),
            height: Int(height),
            pixelWidth: Int(pixelWidth),
            pixelHeight: Int(pixelHeight),
            refreshRate: hz,
            depth: Int(depth),
            density: density,
            isHiDPI: density > 1.0,
            flags: flags,
            ioFlags: ioFlags,
            ioModeID: ioModeID
        )
    }

    private func enumerateModesLocked(displayID: UInt32) -> (current: DisplayModeInfo?, all: [DisplayModeInfo]) {
        guard loadSkyLight(),
              let fnGetNum, let fnGetCur, let fnGetDesc else {
            return (nil, [])
        }
        var count: Int32 = 0
        guard fnGetNum(displayID, &count) == 0, count > 0 else {
            return (nil, [])
        }
        var curIdx: Int32 = -1
        _ = fnGetCur(displayID, &curIdx)

        var buffer = [UInt8](repeating: 0, count: Self.descByteCount)
        var modes: [DisplayModeInfo] = []
        modes.reserveCapacity(Int(count))
        var current: DisplayModeInfo?

        for i in 0..<count {
            buffer.withUnsafeMutableBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                memset(base, 0, Self.descByteCount)
                if fnGetDesc(displayID, i, base, Int32(Self.descByteCount)) == 0 {
                    let info = parseMode(from: base)
                    modes.append(info)
                    if Int32(info.modeNumber) == curIdx {
                        current = info
                    }
                }
            }
        }
        return (current, modes)
    }

    public func resolveInternalDisplayID() -> CGDirectDisplayID {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        if CGGetActiveDisplayList(16, &displays, &count) == .success {
            for i in 0..<Int(count) where CGDisplayIsBuiltin(displays[i]) != 0 {
                return displays[i]
            }
        }
        return CGMainDisplayID()
    }

    public func readSnapshot() -> DisplaySnapshot {
        lock.lock()
        defer { lock.unlock() }

        let displayID = resolveInternalDisplayID()
        let (current, all) = enumerateModesLocked(displayID: displayID)

        // Dynamically build presets from real enumerated modes (all unique HiDPI modes + highest native LoDPI mode).
        var groupedHz: [String: (width: Int, height: Int, isHiDPI: Bool, hz: Set<Int>)] = [:]
        var maxNativeLoDPI: (width: Int, height: Int)?
        for mode in all {
            if !mode.isHiDPI {
                let pixels = mode.width * mode.height
                let bestPixels = maxNativeLoDPI.map { $0.width * $0.height } ?? 0
                if pixels > bestPixels {
                    maxNativeLoDPI = (mode.width, mode.height)
                }
            } else {
                let key = "\(mode.width)x\(mode.height)-hidpi"
                var entry = groupedHz[key] ?? (mode.width, mode.height, true, [])
                if mode.refreshRate > 0 { entry.hz.insert(mode.refreshRate) }
                groupedHz[key] = entry
            }
        }
        if let native = maxNativeLoDPI {
            let key = "\(native.width)x\(native.height)-lodpi"
            let hzSet = Set(all.filter { !$0.isHiDPI && $0.width == native.width && $0.height == native.height && $0.refreshRate > 0 }.map(\.refreshRate))
            groupedHz[key] = (native.width, native.height, false, hzSet)
        }
        var presets: [DisplayPreset] = groupedHz.values
            .sorted { a, b in
                if a.isHiDPI != b.isHiDPI { return a.isHiDPI && !b.isHiDPI }
                if a.width != b.width { return a.width < b.width }
                return a.height < b.height
            }
            .map { entry in
                DisplayPreset(
                    width: entry.width,
                    height: entry.height,
                    isHiDPI: entry.isHiDPI,
                    availableHz: entry.hz.sorted()
                )
            }
        if presets.isEmpty {
            presets = DisplayPreset.standardLegionPresets
        }

        let currentHzSet: [Int]
        if let cur = current {
            let hzForCurrent = Set(
                all.filter { $0.width == cur.width && $0.height == cur.height && $0.isHiDPI == cur.isHiDPI && $0.refreshRate > 0 }
                    .map(\.refreshRate)
            )
            currentHzSet = hzForCurrent.isEmpty ? [cur.refreshRate > 0 ? cur.refreshRate : 60] : hzForCurrent.sorted()
        } else {
            let allHz = Set(all.filter { $0.refreshRate > 0 }.map(\.refreshRate))
            currentHzSet = allHz.isEmpty ? [60] : allHz.sorted()
        }

        let hasDeferred = all.contains { $0.isHiDPI && $0.hasDeferredFlag && $0.ioModeID >= 0x8000_0000 }

        return DisplaySnapshot(
            displayID: displayID,
            currentMode: current,
            availableModes: all,
            presets: presets,
            availableRefreshRates: currentHzSet,
            softwareBrightness: currentBrightness,
            hasDeferredHiDPIFlags: hasDeferred,
            lastError: lastError
        )
    }

    public func switchMode(width: Int, height: Int, refreshRate: Int?, hiDPI: Bool, persist: Bool) -> ControlActionResult {
        lock.lock()
        defer { lock.unlock() }

        guard loadSkyLight(),
              let fnBegin, let fnConfig, let fnComplete, let fnCancel else {
            let msg = lastError ?? "SkyLight chưa sẵn sàng."
            return ControlActionResult(success: false, property: "DisplayMode", message: msg)
        }

        let displayID = resolveInternalDisplayID()
        let (_, all) = enumerateModesLocked(displayID: displayID)

        let candidates = all.filter { mode in
            guard mode.width == width, mode.height == height, mode.isHiDPI == hiDPI else { return false }
            if let wantHz = refreshRate, wantHz > 0 {
                return mode.refreshRate == wantHz
            }
            return true
        }

        guard let best = selectBestMode(from: candidates, preferExactHz: refreshRate != nil) else {
            let hzPart = refreshRate.map { " @\($0)Hz" } ?? ""
            let msg = "Không tìm thấy chế độ \(hiDPI ? "HiDPI" : "LoDPI") \(width)×\(height)\(hzPart)."
            lastError = msg
            return ControlActionResult(success: false, property: "DisplayMode", message: msg)
        }

        func attemptComplete(option: UInt32) -> (stage: String, rc: Int32) {
            var cfgPtr: UnsafeMutableRawPointer?
            let beginRC = fnBegin(&cfgPtr)
            guard beginRC == 0, let cfg = cfgPtr else {
                return ("begin", beginRC)
            }
            let configRC = fnConfig(cfg, displayID, Int32(best.modeNumber))
            guard configRC == 0 else {
                _ = fnCancel(cfg)
                return ("config", configRC)
            }
            let rc = fnComplete(cfg, option)
            return ("complete", rc)
        }

        // HiDPI modes (0x40200000) fail with error 1007 under permanent (2); always use session (0)
        // and persist via ~/Library/LaunchAgents/com.local.legion-display.plist instead.
        let initialOption: UInt32 = (persist && !hiDPI) ? 2 : 0
        var attempt = attemptComplete(option: initialOption)
        if attempt.stage == "complete", attempt.rc == 1007, initialOption == 2, !best.hasDeferredFlag {
            attempt = attemptComplete(option: 0)
        }

        guard attempt.rc == 0 else {
            let msg: String
            switch attempt.stage {
            case "begin":
                msg = "SLSBeginDisplayConfiguration thất bại (\(attempt.rc))."
            case "config":
                msg = "SLSConfigureDisplayMode(#\(best.modeNumber)) thất bại (\(attempt.rc))."
            default:
                if attempt.rc == 1007 && best.hasDeferredFlag {
                    msg = "Chế độ HiDPI \(width)×\(height) @\(best.refreshRate)Hz đang có cờ 0x80000000 (mã lỗi 1007). Cần khởi động lại máy (hoặc nạp lại cấu hình màn hình) để WindowServer kích hoạt chế độ scaled mới."
                } else if attempt.rc == 1007 {
                    msg = "WindowServer từ chối chế độ #\(best.modeNumber) (mã lỗi 1007). Hãy thử tần số quét hoặc độ phân giải khác."
                } else {
                    msg = "SLSCompleteDisplayConfiguration thất bại (\(attempt.rc)) cho chế độ #\(best.modeNumber)."
                }
            }
            lastError = msg
            return ControlActionResult(success: false, property: "DisplayMode", message: msg)
        }

        if persist {
            updateLoginDisplayAgent(width: width, height: height, refreshRate: best.refreshRate, hiDPI: hiDPI)
        }

        lastError = nil
        return ControlActionResult(
            success: true,
            property: "DisplayMode",
            message: "Đã chuyển sang \(best.displayBadge) @\(best.refreshRate)Hz."
        )
    }

    private func updateLoginDisplayAgent(width: Int, height: Int, refreshRate: Int, hiDPI: Bool) {
        let plistURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.local.legion-display.plist")
        guard FileManager.default.fileExists(atPath: plistURL.path),
              let data = try? Data(contentsOf: plistURL),
              var dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else {
            return
        }
        dict["ProgramArguments"] = [
            "/usr/local/bin/legion-display",
            "set",
            String(width),
            String(height),
            String(refreshRate),
            hiDPI ? "--hidpi" : "--lodpi"
        ]
        if let outData = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) {
            try? outData.write(to: plistURL, options: .atomic)
        }
    }

    public func appendWakeLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        guard let lineData = line.data(using: .utf8) else { return }

        wakeLogLock.lock()
        defer { wakeLogLock.unlock() }

        let url = URL(fileURLWithPath: Self.wakeLogPath)
        let fm = FileManager.default
        if !fm.fileExists(atPath: Self.wakeLogPath) {
            try? lineData.write(to: url, options: .atomic)
            return
        }
        if let attrs = try? fm.attributesOfItem(atPath: Self.wakeLogPath),
           let size = attrs[.size] as? Int,
           size > Self.wakeLogMaxBytes,
           let existing = try? Data(contentsOf: url) {
            let suffix = existing.suffix(Self.wakeLogTrimKeepBytes)
            var trimmed = Data(suffix)
            trimmed.append(lineData)
            try? trimmed.write(to: url, options: .atomic)
            return
        }
        if let fh = try? FileHandle(forWritingTo: url) {
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: lineData)
        }
    }

    private func describeMode(_ mode: DisplayModeInfo?) -> String {
        guard let mode else { return "none" }
        return "#\(mode.modeNumber) \(mode.width)x\(mode.height) @\(mode.refreshRate)Hz \(mode.isHiDPI ? "HiDPI" : "LoDPI")"
    }

    public func currentModeMatches(width: Int, height: Int, refreshRate: Int, hiDPI: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let mode = enumerateModesLocked(displayID: resolveInternalDisplayID()).current else {
            return false
        }
        return mode.width == width &&
            mode.height == height &&
            mode.isHiDPI == hiDPI &&
            (refreshRate <= 0 || mode.refreshRate == refreshRate)
    }

    public func restoreModeAfterWake(
        width: Int,
        height: Int,
        refreshRate: Int,
        hiDPI: Bool,
        allowBounceIfAlreadyMatching: Bool = true
    ) -> ControlActionResult {
        func currentInternalMode() -> DisplayModeInfo? {
            lock.lock()
            defer { lock.unlock() }
            return enumerateModesLocked(displayID: resolveInternalDisplayID()).current
        }

        func matchesTarget(_ mode: DisplayModeInfo?) -> Bool {
            guard let mode else { return false }
            return mode.width == width &&
                mode.height == height &&
                mode.isHiDPI == hiDPI &&
                (refreshRate <= 0 || mode.refreshRate == refreshRate)
        }

        let targetHz = refreshRate > 0 ? refreshRate : nil
        let targetDesc = "\(width)x\(height) @\(refreshRate > 0 ? "\(refreshRate)" : "any")Hz \(hiDPI ? "HiDPI" : "LoDPI")"
        let initial = currentInternalMode()
        appendWakeLog("restore start: current=\(describeMode(initial)) target=\(targetDesc) allowBounce=\(allowBounceIfAlreadyMatching)")

        let result: ControlActionResult
        if matchesTarget(initial) {
            if allowBounceIfAlreadyMatching && hiDPI {
                // Case B: WindowServer already reports the HiDPI target after wake,
                // which on NVDriver can leave a corner-squished framebuffer until a FullModeset.
                let nativeLoDPI: (Int, Int) = {
                    lock.lock()
                    defer { lock.unlock() }
                    let modes = enumerateModesLocked(displayID: resolveInternalDisplayID()).all
                    let best = modes.filter { !$0.isHiDPI }.max { ($0.width * $0.height) < ($1.width * $1.height) }
                    return best.map { ($0.width, $0.height) } ?? (width, height)
                }()
                appendWakeLog("restore branch: Case B bounce (\(nativeLoDPI.0)x\(nativeLoDPI.1) LoDPI -> target)")
                _ = switchMode(width: nativeLoDPI.0, height: nativeLoDPI.1, refreshRate: targetHz, hiDPI: false, persist: false)
                Thread.sleep(forTimeInterval: 0.25)
                result = switchMode(width: width, height: height, refreshRate: targetHz, hiDPI: hiDPI, persist: false)
            } else {
                appendWakeLog("restore branch: already-on-target (no-op)")
                return ControlActionResult(
                    success: true,
                    property: "DisplayMode",
                    message: "Đã ở đúng chế độ \(targetDesc)."
                )
            }
        } else {
            // Case A: WindowServer dropped to a different mode (e.g. 1920x1080 LoDPI).
            // Switch directly to avoid an extra intermediate flicker.
            appendWakeLog("restore branch: Case A direct switch")
            result = switchMode(width: width, height: height, refreshRate: targetHz, hiDPI: hiDPI, persist: false)
        }

        Thread.sleep(forTimeInterval: 0.4)
        let afterFirst = currentInternalMode()
        if matchesTarget(afterFirst) {
            appendWakeLog("restore done: final=\(describeMode(afterFirst)) ok=\(result.success) msg=\(result.message)")
            return result
        }

        // One bounded retry in case WindowServer raced and overwrote our mode right after wake.
        appendWakeLog("restore retry: drifted to \(describeMode(afterFirst)), waiting 1.0s")
        Thread.sleep(forTimeInterval: 1.0)
        let retryResult = switchMode(width: width, height: height, refreshRate: targetHz, hiDPI: hiDPI, persist: false)
        let afterRetry = currentInternalMode()
        appendWakeLog("restore retry done: final=\(describeMode(afterRetry)) ok=\(retryResult.success) msg=\(retryResult.message)")
        return retryResult
    }

    public func setRefreshRate(_ hz: Int, persist: Bool) -> ControlActionResult {
        let current: DisplayModeInfo?
        lock.lock()
        current = enumerateModesLocked(displayID: resolveInternalDisplayID()).current
        lock.unlock()

        guard let cur = current else {
            return ControlActionResult(success: false, property: "RefreshRate", message: "Không đọc được chế độ màn hình hiện tại.")
        }
        return switchMode(width: cur.width, height: cur.height, refreshRate: hz, hiDPI: cur.isHiDPI, persist: persist)
    }

    private func selectBestMode(from candidates: [DisplayModeInfo], preferExactHz: Bool) -> DisplayModeInfo? {
        func depthScore(_ d: Int) -> Int {
            if d == 4 { return 2 } // ARGB8888
            if d == 8 { return 1 }
            return 0
        }

        return candidates.max { a, b in
            let da = depthScore(a.depth)
            let db = depthScore(b.depth)
            if da != db { return da < db }

            if !preferExactHz {
                if a.refreshRate != b.refreshRate {
                    return a.refreshRate < b.refreshRate
                }
            }

            let va = (a.ioFlags & 0x1) != 0 ? 1 : 0
            let vb = (b.ioFlags & 0x1) != 0 ? 1 : 0
            return va < vb
        }
    }

    // MARK: - Software Brightness Dimmer (25% .. 100%)

    /// Adjusts display gamma linearly to dim the screen while hardware PWM backlight
    /// is unavailable. At 100% (>= 0.999), calls `CGDisplayRestoreColorSyncSettings()`
    /// so color accuracy is completely untouched.
    public func setSoftwareBrightness(_ value: Double) {
        let clamped = min(1.0, max(0.25, value))
        lock.lock()
        currentBrightness = clamped
        lock.unlock()

        if clamped >= 0.999 {
            CGDisplayRestoreColorSyncSettings()
            return
        }

        let displayID = resolveInternalDisplayID()
        let maxLevel = Float(clamped)
        _ = CGSetDisplayTransferByFormula(
            displayID,
            0.0, maxLevel, 1.0,
            0.0, maxLevel, 1.0,
            0.0, maxLevel, 1.0
        )
    }

    public func restoreColorSync() {
        lock.lock()
        currentBrightness = 1.0
        lock.unlock()
        CGDisplayRestoreColorSyncSettings()
    }
}
