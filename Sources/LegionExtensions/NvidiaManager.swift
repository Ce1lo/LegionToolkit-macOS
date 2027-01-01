// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Combine
import Darwin
import Foundation
import IOKit

struct NvidiaTelemetrySnapshot: Equatable {
    var available: Bool = false
    var chipName: String = "NVIDIA GPU"
    var vramTotalMB: Int = 0
    var bar1LengthGB: Double = 0
    var bar1StaticGB: Double = 0
    var gspActive: Bool = false
    var pmResumeGen: Int = 0
    var rtCoreCount: Int = 0
    var tpcCount: Int = 0
    var hasTensorCores: Bool = false

    var totalPowerW: Double = 0
    var powerLimitW: Double = 0
    var temperatureC: Int = 0
    var pState: Int = -1
    var coreClockMHz: Int = 0
    var memClockMHz: Int = 0
    var gpuUtilPct: Int = 0
    var memUtilPct: Int = 0
    var nvdecUtilPct: Int = 0
    var nvencUtilPct: Int = 0
    var vramUsedBytes: UInt64 = 0
    var vramFreeBytes: UInt64 = 0
    var throttleReasons: UInt32 = 0

    var vramTotalBytes: UInt64 {
        let sum = vramUsedBytes &+ vramFreeBytes
        if sum > 0 { return sum }
        return UInt64(max(0, vramTotalMB)) * 1_048_576
    }

    var vramUsedFraction: Double {
        guard vramTotalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(vramUsedBytes) / Double(vramTotalBytes)))
    }

    var throttleLabels: [String] {
        guard throttleReasons != 0 else { return [] }
        var out: [String] = []
        if (throttleReasons & 0x001) != 0 { out.append("Idle") }
        if (throttleReasons & 0x002) != 0 { out.append("App Clocks") }
        if (throttleReasons & 0x004) != 0 { out.append("SW Power Cap") }
        if (throttleReasons & 0x008) != 0 { out.append("HW Slowdown") }
        if (throttleReasons & 0x010) != 0 { out.append("Sync Boost") }
        if (throttleReasons & 0x020) != 0 { out.append("SW Thermal") }
        if (throttleReasons & 0x040) != 0 { out.append("HW Thermal") }
        if (throttleReasons & 0x080) != 0 { out.append("HW Power Brake") }
        if (throttleReasons & 0x100) != 0 { out.append("Display Clock") }
        if out.isEmpty { out.append(String(format: "0x%x", throttleReasons)) }
        return out
    }
}

enum NvidiaBoostMode: Int, CaseIterable, Identifiable {
    case eco = 0
    case always = 1
    case appsOnly = 2

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .eco: return "Eco (Off)"
        case .always: return "Always"
        case .appsOnly: return "Apps Only"
        }
    }
    var subtitle: String {
        switch self {
        case .eco: return "Lowest idle draw on battery"
        case .always: return "Boost all GPU workloads"
        case .appsOnly: return "Boost non-system apps only"
        }
    }
}

enum NvidiaD3Mode: Int, CaseIterable, Identifiable {
    case off = 0
    case d3Hot = 1
    case d3Cold = 2

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .d3Hot: return "D3hot"
        case .d3Cold: return "D3cold"
        }
    }
}

/// Reads live NVAccelerator/NVRMOpen telemetry and manages runtime debug.nvrm.* sysctls
/// plus automatic Eco-mode switching when running on battery.
final class NvidiaManager: ObservableObject {
    static let shared = NvidiaManager()

    static let autoEcoOnBatteryKey = "legion.toolkit.nvidia.autoEcoOnBattery"
    private static let boostSysctl = "debug.nvrm.boost_mode"
    private static let d3Sysctl = "debug.nvrm.d3_mode"

    @Published private(set) var telemetry = NvidiaTelemetrySnapshot()
    @Published private(set) var boostMode: NvidiaBoostMode = .appsOnly
    @Published private(set) var d3Mode: NvidiaD3Mode = .off
    @Published private(set) var boostSysctlAvailable: Bool = false
    @Published private(set) var d3SysctlAvailable: Bool = false
    var sysctlAvailable: Bool { boostSysctlAvailable || d3SysctlAvailable }
    @Published private(set) var activeBootGpuMode: String = "rtx3060"
    @Published private(set) var dgpuOffStatus: String = ""
    @Published private(set) var lastStatus: String = ""
    @Published var autoEcoOnBattery: Bool {
        didSet {
            UserDefaults.standard.set(autoEcoOnBattery, forKey: Self.autoEcoOnBatteryKey)
        }
    }

    private var timer: Timer?
    private var pollTick = 0
    private var savedAcBoostMode: NvidiaBoostMode?
    private var savedAcRefreshHz: Int?
    private var savedAcSubProfileID: String?

    private init() {
        let ud = UserDefaults.standard
        autoEcoOnBattery = ud.object(forKey: Self.autoEcoOnBatteryKey) == nil
            ? true : ud.bool(forKey: Self.autoEcoOnBatteryKey)
        refreshControls()
        refreshTelemetry()
    }

    func startPolling() {
        if timer != nil { return }
        refreshControls()
        refreshTelemetry()
        let t = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.pollTick &+= 1
            let onBattery = HardwareManager.shared.liveBattery?.externalPower.map { !$0 } ?? false
            if onBattery && self.pollTick % 2 != 0 { return }
            self.refreshTelemetry()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refreshAll() {
        refreshControls()
        refreshTelemetry()
    }

    func refreshControls() {
        let bootArgs = readBootArgs()
        let tokens = Set(bootArgs.split(separator: " ").map(String.init))
        activeBootGpuMode = (tokens.contains("-nvrmoff") && !tokens.contains("-rbgpuoff")) ? "660m" : "rtx3060"
        dgpuOffStatus = Self.readDGPUOffStatus()

        if let b = readSysctlInt(Self.boostSysctl) {
            boostSysctlAvailable = true
            boostMode = NvidiaBoostMode(rawValue: max(0, min(2, b))) ?? .appsOnly
        } else {
            boostSysctlAvailable = false
            boostMode = parseBootBoostMode(from: bootArgs)
        }

        if let d = readSysctlInt(Self.d3Sysctl) {
            d3SysctlAvailable = true
            d3Mode = NvidiaD3Mode(rawValue: max(0, min(2, d))) ?? .off
        } else {
            d3SysctlAvailable = false
            d3Mode = parseBootD3Mode(from: bootArgs)
        }
    }

    func switchBootGpuMode(_ mode: String) {
        let helper = FileManager.default.isExecutableFile(atPath: "/usr/local/bin/legion-gpu-mode")
            ? "/usr/local/bin/legion-gpu-mode"
            : "/Users/orywt/.gemini/antigravity/scratch/LegionToolkit/scripts/legion-gpu-mode.sh"
        guard FileManager.default.fileExists(atPath: helper) else {
            lastStatus = localizedMessage("GPU mode helper not found: %@", helper)
            return
        }
        let targetName = mode == "660m" ? "Radeon 660M (Battery)" : "RTX 3060 (Performance)"
        let alert = NSAlert()
        alert.messageText = localizedMessage("Switch next boot to %@?", targetName)
        alert.informativeText = localizedMessage("Updates macOS OpenCore boot-args, DeviceProperties, and S0ix d3 targets, then restarts your Mac.")
        alert.addButton(withTitle: localizedMessage("Switch & Restart"))
        alert.addButton(withTitle: localizedMessage("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let cmd = "\(helper) \(mode)"
        let osa = "do shell script \"\(cmd)\" with administrator privileges"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", osa]
        let errPipe = Pipe()
        proc.standardError = errPipe
        do {
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                lastStatus = localizedMessage("Switched next boot to %@. Restarting…", targetName)
                let reboot = Process()
                reboot.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                reboot.arguments = ["-e", "tell application \"System Events\" to restart"]
                try? reboot.run()
            } else {
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                lastStatus = localizedMessage("GPU switch cancelled or failed: %@", err.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } catch {
            lastStatus = localizedMessage("Failed to run GPU switcher: %@", error.localizedDescription)
        }
    }

    private static func readDGPUOffStatus() -> String {
        guard let matching = IOServiceMatching("LegionDGPUOff") else { return "" }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return "" }
        defer { IOObjectRelease(service) }
        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
            return ""
        }
        let active = boolVal(dict["D3ColdActive"]) ?? false
        let vidAfter = intVal(dict["PCI_VendorID_After"]) ?? 0
        let gstaAfter = intVal(dict["GSTA_After"]) ?? -1
        if active {
            return String(format: "RTX 3060 D3cold ACTIVE (VID 0x%04X, GSTA %d)", vidAfter, gstaAfter)
        }
        return String(format: "RTX 3060 D3cold pending/off (VID 0x%04X, GSTA %d)", vidAfter, gstaAfter)
    }

    @discardableResult
    func setBoostMode(_ mode: NvidiaBoostMode, announce: Bool = true) -> Bool {
        if writeSysctlInt(Self.boostSysctl, value: mode.rawValue) {
            boostMode = mode
            boostSysctlAvailable = true
            if announce {
                lastStatus = localizedMessage("Applied GPU Boost: %@", mode.title)
            }
            return true
        }
        if announce {
            lastStatus = localizedMessage("debug.nvrm.boost_mode sysctl not exposed by this NVRMOpen build (using boot-args).")
        }
        return false
    }

    @discardableResult
    func setD3Mode(_ mode: NvidiaD3Mode) -> Bool {
        if writeSysctlInt(Self.d3Sysctl, value: mode.rawValue) {
            d3Mode = mode
            d3SysctlAvailable = true
            lastStatus = localizedMessage("Applied S0ix dGPU Sleep: %@", mode.title)
            return true
        }
        lastStatus = localizedMessage("debug.nvrm.d3_mode sysctl unavailable.")
        return false
    }

    /// Lowers refresh rate to 60Hz (preserving HiDPI) and switches GPU boost to Eco (0) on unplug.
    /// Restores previous AC refresh rate and boost mode when plugged back in.
    func applyAutoEcoIfNeeded(onBattery: Bool) {
        guard autoEcoOnBattery else { return }
        if onBattery {
            if savedAcBoostMode == nil {
                savedAcBoostMode = boostMode == .eco ? .appsOnly : boostMode
            }
            if let cur = DisplayManager.shared.currentMode, savedAcRefreshHz == nil, cur.refreshRate > 60 {
                savedAcRefreshHz = cur.refreshRate
            }
            _ = setBoostMode(.eco, announce: false)
            if let cur = DisplayManager.shared.currentMode, cur.refreshRate != 60,
               DisplayManager.shared.availableRefreshRates.contains(60) {
                _ = DisplayManager.shared.switchMode(
                    width: cur.width,
                    height: cur.height,
                    refreshRate: 60,
                    hiDPI: cur.isHiDPI,
                    persistTarget: false
                )
            }
            if AMDZenPMManager.shared.connected,
               AMDZenPMManager.shared.telemetry.helperAvailable {
                if savedAcSubProfileID == nil {
                    savedAcSubProfileID = AMDZenPMManager.shared.activeSubProfileID
                }
                AMDZenPMManager.shared.apply(boost: false, epp: 220, minPerf: 40, maxPerf: 166, label: "Auto-Eco")
            }
            lastStatus = localizedMessage("Auto-Eco active on battery (60Hz HiDPI + GPU Eco + CPU Eco).")
        } else {
            let restoreBoost = savedAcBoostMode ?? .always
            savedAcBoostMode = nil
            _ = setBoostMode(restoreBoost, announce: false)
            if let hz = savedAcRefreshHz, let cur = DisplayManager.shared.currentMode,
               DisplayManager.shared.availableRefreshRates.contains(hz) {
                _ = DisplayManager.shared.switchMode(
                    width: cur.width,
                    height: cur.height,
                    refreshRate: hz,
                    hiDPI: cur.isHiDPI,
                    persistTarget: false
                )
            }
            savedAcRefreshHz = nil
            if (savedAcSubProfileID != nil || HardwareManager.shared.powerProfile == PowerProfileID.custom),
               AMDZenPMManager.shared.connected,
               AMDZenPMManager.shared.telemetry.helperAvailable {
                let targetID = savedAcSubProfileID ?? AMDZenPMManager.shared.activeSubProfileID
                let profile = AMDZenPMManager.shared.subProfiles.first { $0.id == targetID }
                    ?? AMDZenPMManager.shared.activeSubProfile
                AMDZenPMManager.shared.apply(
                    boost: profile.boostEnabled,
                    epp: profile.epp,
                    minPerf: profile.minPerf,
                    maxPerf: profile.maxPerf,
                    label: profile.name
                )
            }
            savedAcSubProfileID = nil
            lastStatus = localizedMessage("AC power restored (GPU Boost: %@).", restoreBoost.title)
        }
    }

    func refreshTelemetry() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snap = Self.readAcceleratorSnapshot()
            DispatchQueue.main.async {
                self?.telemetry = snap
            }
        }
    }

    private static func readAcceleratorSnapshot() -> NvidiaTelemetrySnapshot {
        var snap = NvidiaTelemetrySnapshot()
        guard let matching = IOServiceMatching("NVAccelerator") else { return snap }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return snap }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
            return snap
        }

        snap.available = true
        let nvClass = dict["NVCLASS"] as? [String: Any]
        snap.chipName = (dict["NVChipName"] as? String)
            ?? (nvClass?["NVChipName"] as? String)
            ?? "NVIDIA GPU"
        snap.vramTotalMB = intVal(dict["VRAM,totalMB"]) ?? 0
        snap.rtCoreCount = intVal(dict["NVRTCoreCount"]) ?? intVal(nvClass?["NVRTCoreCount"]) ?? 0
        snap.tpcCount = intVal(dict["NVTPCCount"]) ?? intVal(nvClass?["NVTPCCount"]) ?? 0
        snap.hasTensorCores = boolVal(dict["NVHasTensorCores"]) ?? boolVal(nvClass?["NVHasTensorCores"]) ?? false
        snap.gspActive = boolVal(nvClass?["NVRMGspActive"]) ?? true
        snap.pmResumeGen = intVal(dict["NVPMResumeGen"]) ?? intVal(nvClass?["NVPMResumeGen"]) ?? 0

        let bar1Len = uint64Val(dict["NVBar1Length"]) ?? uint64Val(nvClass?["NVBar1Length"]) ?? 0
        let bar1Static = uint64Val(dict["NVBar1StaticBytes"]) ?? uint64Val(nvClass?["NVBar1StaticBytes"]) ?? 0
        snap.bar1LengthGB = Double(bar1Len) / 1_073_741_824.0
        snap.bar1StaticGB = Double(bar1Static) / 1_073_741_824.0

        let stats = (dict["PerformanceStatisticsAccum"] as? [String: Any])
            ?? (dict["PerformanceStatistics"] as? [String: Any])
            ?? [:]
        snap.totalPowerW = Double(intVal(stats["Total Power(mW)"]) ?? 0) / 1000.0
        snap.powerLimitW = Double(intVal(stats["Power Limit(mW)"]) ?? 0) / 1000.0
        snap.temperatureC = intVal(stats["Temperature(C)"]) ?? 0
        snap.pState = intVal(stats["Performance State"]) ?? -1
        snap.coreClockMHz = intVal(stats["Core Clock(MHz)"]) ?? 0
        snap.memClockMHz = intVal(stats["Memory Clock(MHz)"]) ?? 0
        snap.gpuUtilPct = intVal(stats["Device Utilization %"]) ?? 0
        snap.memUtilPct = intVal(stats["Memory Utilization %"]) ?? 0
        snap.nvdecUtilPct = intVal(stats["NVDEC Utilization %"]) ?? 0
        snap.nvencUtilPct = intVal(stats["NVENC Utilization %"]) ?? 0
        snap.vramUsedBytes = uint64Val(stats["vramUsedBytes"]) ?? 0
        snap.vramFreeBytes = uint64Val(stats["vramFreeBytes"]) ?? 0
        snap.throttleReasons = UInt32(truncatingIfNeeded: uint64Val(stats["Throttle Reasons"]) ?? 0)
        return snap
    }

    private static func intVal(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let i = any as? Int { return i }
        return nil
    }

    private static func uint64Val(_ any: Any?) -> UInt64? {
        if let n = any as? NSNumber { return n.uint64Value }
        if let u = any as? UInt64 { return u }
        return nil
    }

    private static func boolVal(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        return nil
    }

    private func readSysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private func writeSysctlInt(_ name: String, value: Int) -> Bool {
        var v = Int32(value)
        return sysctlbyname(name, nil, nil, &v, MemoryLayout<Int32>.size) == 0
    }

    private func readBootArgs() -> String {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/options")
        guard entry != 0 else { return "" }
        defer { IOObjectRelease(entry) }
        guard let cf = IORegistryEntryCreateCFProperty(entry, "boot-args" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return ""
        }
        if let s = cf as? String { return s }
        if let d = cf as? Data, let s = String(data: d, encoding: .utf8) { return s }
        return ""
    }

    private func parseBootBoostMode(from bootArgs: String) -> NvidiaBoostMode {
        for token in bootArgs.split(separator: " ") {
            if token == "nvrmboost=0" { return .eco }
            if token == "nvrmboost=apps" { return .appsOnly }
            if token.hasPrefix("nvrmboost=") { return .always }
        }
        return .always
    }

    private func parseBootD3Mode(from bootArgs: String) -> NvidiaD3Mode {
        for token in bootArgs.split(separator: " ") {
            if token == "nvrmd3=cold" || token == "nvrmd3=2" { return .d3Cold }
            if token == "nvrmd3=hot" || token == "nvrmd3=1" { return .d3Hot }
            if token == "nvrmd3=0" { return .off }
        }
        return .off
    }
}
