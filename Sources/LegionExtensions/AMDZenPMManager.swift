// SPDX-License-Identifier: GPL-2.0-only
import Combine
import Foundation
import IOKit

/// Represents a user-selectable AMDZenPM sub-profile that applies ONLY inside Custom Mode (0xFF).
struct CustomSubProfile: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var boostEnabled: Bool
    var epp: Int
    var minPerf: Int
    var maxPerf: Int
    var symbol: String

    static let defaults: [CustomSubProfile] = [
        CustomSubProfile(id: "mac-daily", name: "Mac Hàng Ngày", boostEnabled: false, epp: 192, minPerf: 40, maxPerf: 166, symbol: "laptopcomputer"),
        CustomSubProfile(id: "balanced-boost", name: "Cân Bằng Boost", boostEnabled: true, epp: 128, minPerf: 40, maxPerf: 166, symbol: "speedometer"),
        CustomSubProfile(id: "gaming-perf", name: "Hiệu Năng / Gaming", boostEnabled: true, epp: 0, minPerf: 120, maxPerf: 186, symbol: "flame.fill")
    ]
}

struct ZenPMTelemetry: Equatable {
    var connected = false
    var helperAvailable = false
    var boostEnabled: Bool?
    var epp: Int = 128
    var minPerf: Int?
    var maxPerf: Int?
    var governor: String = "auto"
    var avgFreqMHz: Int?
    var maxFreqMHz: Int?
    var packagePowerWatts: Double?
    var coresPowerWatts: Double?
    var tdieC: Double?
}

/// Read-only IORegistry telemetry + privileged `/usr/local/bin/zenpm-ctl` writer for `AMDZenPM.kext`,
/// plus Custom Mode (`0xFF`) Sub-Profile presets.
final class AMDZenPMManager: ObservableObject {
    static let shared = AMDZenPMManager()
    static let helperPath = "/usr/local/bin/zenpm-ctl"
    private static let activeSubProfileKey = "legion.toolkit.customSubProfileID"

    @Published private(set) var telemetry = ZenPMTelemetry()
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var isApplying = false
    @Published private(set) var activeSubProfileID: String
    let subProfiles: [CustomSubProfile] = CustomSubProfile.defaults

    private var timer: Timer?
    private var pollTick = 0
    private let queue = DispatchQueue(label: "com.ce1lo.LegionToolkit.zenpm", qos: .utility)

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.activeSubProfileKey)
        activeSubProfileID = saved ?? CustomSubProfile.defaults[0].id
        refresh()
        // Re-apply saved Custom Mode sub-profile on startup so AMDZenPM doesn't stay at boot EPP=200.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self,
                  HardwareManager.shared.powerProfile == PowerProfileID.custom,
                  self.telemetry.connected,
                  self.telemetry.helperAvailable else { return }
            let profile = self.activeSubProfile
            self.apply(boost: profile.boostEnabled, epp: profile.epp, minPerf: profile.minPerf, maxPerf: profile.maxPerf, label: profile.name)
        }
    }

    var connected: Bool { telemetry.connected }
    var activeSubProfile: CustomSubProfile {
        subProfiles.first { $0.id == activeSubProfileID } ?? subProfiles[0]
    }

    func startPolling() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.pollTick &+= 1
            let onBattery = HardwareManager.shared.liveBattery?.externalPower.map { !$0 } ?? false
            if onBattery && self.pollTick % 2 != 0 { return }
            self.refresh()
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        queue.async { [weak self] in
            let snap = Self.readSnapshot()
            DispatchQueue.main.async {
                self?.telemetry = snap
            }
        }
    }

    func applySubProfile(_ profile: CustomSubProfile) {
        guard HardwareManager.shared.powerProfile == PowerProfileID.custom else {
            statusMessage = "Sub-Profile chỉ áp dụng khi ở Custom Mode (0xFF)."
            return
        }
        activeSubProfileID = profile.id
        UserDefaults.standard.set(profile.id, forKey: Self.activeSubProfileKey)
        apply(boost: profile.boostEnabled, epp: profile.epp, minPerf: profile.minPerf, maxPerf: profile.maxPerf, label: profile.name)
    }

    func apply(boost: Bool? = nil, epp: Int? = nil, minPerf: Int? = nil, maxPerf: Int? = nil, label: String? = nil) {
        guard HardwareManager.shared.powerProfile == PowerProfileID.custom else {
            statusMessage = "Chỉ chỉnh Boost / EPP khi ở Custom Mode (0xFF)."
            return
        }
        guard !isApplying else { return }
        isApplying = true
        queue.async { [weak self] in
            let (ok, message, snap) = Self.runZenPMCTL(boost: boost, epp: epp, minPerf: minPerf, maxPerf: maxPerf)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isApplying = false
                self.telemetry = snap
                if let label, ok {
                    self.statusMessage = "\(label) — \(message)"
                } else {
                    self.statusMessage = message
                }
            }
        }
    }

    private static func readSnapshot() -> ZenPMTelemetry {
        let helperOK = FileManager.default.isExecutableFile(atPath: helperPath)
        guard let matching = IOServiceMatching("AMDZenPM") else {
            return ZenPMTelemetry(helperAvailable: helperOK)
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return ZenPMTelemetry(helperAvailable: helperOK)
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return ZenPMTelemetry(connected: true, helperAvailable: helperOK)
        }

        let sensors = props["Sensors"] as? [String: Any] ?? [:]
        return ZenPMTelemetry(
            connected: true,
            helperAvailable: helperOK,
            boostEnabled: boolVal(sensors, "Boost") ?? intVal(props, "BoostMode").map { $0 != 0 },
            epp: intVal(sensors, "EPP") ?? intVal(props, "EPP") ?? 128,
            minPerf: intVal(sensors, "LimitFast"),
            maxPerf: intVal(sensors, "LimitSlow"),
            governor: (sensors["Governor"] as? String) ?? (props["Governor"] as? String) ?? "auto",
            avgFreqMHz: intVal(sensors, "AvgFrequency_MHz"),
            maxFreqMHz: intVal(sensors, "MaxFrequency_MHz"),
            packagePowerWatts: intVal(sensors, "PackagePower_mW").map { Double($0) / 1000.0 },
            coresPowerWatts: intVal(sensors, "CoresPower_mW").map { Double($0) / 1000.0 },
            tdieC: intVal(sensors, "Tdie_mC").map { Double($0) / 1000.0 }
        )
    }

    private static func runZenPMCTL(boost: Bool?, epp: Int?, minPerf: Int?, maxPerf: Int?) -> (Bool, String, ZenPMTelemetry) {
        let before = readSnapshot()
        guard before.connected else {
            return (false, "AMDZenPM.kext chưa được nạp.", before)
        }
        guard before.helperAvailable else {
            return (false, "Thiếu helper /usr/local/bin/zenpm-ctl.", before)
        }

        var args: [String] = ["-n", helperPath, "apply"]
        if let boost { args.append(contentsOf: ["--boost", boost ? "1" : "0"]) }
        if let epp { args.append(contentsOf: ["--epp", "\(min(255, max(0, epp)))"]) }
        if let minPerf, let maxPerf {
            let lo = min(255, max(0, minPerf))
            let hi = min(255, max(lo, maxPerf))
            args.append(contentsOf: ["--min-perf", "\(lo)", "--max-perf", "\(hi)"])
        }
        guard args.count > 3 else {
            return (false, "Không có tham số ZenPM nào để áp dụng.", before)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = args
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()

        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (false, "Lỗi gọi zenpm-ctl: \(error.localizedDescription)", readSnapshot())
        }

        if proc.terminationStatus != 0 {
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (false, errStr.isEmpty ? "zenpm-ctl lỗi (exit \(proc.terminationStatus))." : errStr, readSnapshot())
        }

        var parts: [String] = []
        if let boost { parts.append("Boost: \(boost ? "Bật" : "Tắt")") }
        if let epp { parts.append("EPP: \(min(255, max(0, epp)))") }
        if let minPerf, let maxPerf {
            let lo = min(255, max(0, minPerf))
            let hi = min(255, max(lo, maxPerf))
            parts.append("Perf: \(lo)–\(hi)")
        }
        return (true, parts.joined(separator: ", "), readSnapshot())
    }

    private static func intVal(_ dict: [String: Any], _ key: String) -> Int? {
        if let num = dict[key] as? NSNumber { return num.intValue }
        return dict[key] as? Int
    }

    private static func boolVal(_ dict: [String: Any], _ key: String) -> Bool? {
        if let b = dict[key] as? Bool { return b }
        if let num = dict[key] as? NSNumber { return num.boolValue }
        return nil
    }
}
