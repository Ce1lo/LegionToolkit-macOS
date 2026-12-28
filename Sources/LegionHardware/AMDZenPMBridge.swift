import Foundation
import IOKit

/// Read-only IORegistry telemetry + privileged `zenpm-ctl` writer for `AMDZenPM.kext`.
public final class AMDZenPMBridge: @unchecked Sendable {
    public static let helperPath = "/usr/local/bin/zenpm-ctl"

    public init() {}

    public func readSnapshot() -> ZenPMSnapshot {
        let helperOK = FileManager.default.isExecutableFile(atPath: Self.helperPath)
        guard let matching = IOServiceMatching("AMDZenPM") else {
            return ZenPMSnapshot(helperAvailable: helperOK)
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return ZenPMSnapshot(helperAvailable: helperOK)
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS, let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return ZenPMSnapshot(connected: true, helperAvailable: helperOK)
        }

        let sensors = props["Sensors"] as? [String: Any] ?? [:]
        let cpuInfo = props["CPUInfo"] as? [String: Any] ?? [:]

        let boostEnabled = boolValue(sensors, "Boost")
        let epp = intValue(sensors, "EPP") ?? intValue(props, "EPP") ?? 128
        let governor = (sensors["Governor"] as? String) ?? (props["Governor"] as? String) ?? "auto"
        let avgFreqMHz = intValue(sensors, "AvgFrequency_MHz")
        let maxFreqMHz = intValue(sensors, "MaxFrequency_MHz")
        let pkgW = intValue(sensors, "PackagePower_mW").map { Double($0) / 1000.0 }
        let coresW = intValue(sensors, "CoresPower_mW").map { Double($0) / 1000.0 }
        let tdieC = intValue(sensors, "Tdie_mC").map { Double($0) / 1000.0 }
        let limitFast = intValue(sensors, "LimitFast")
        let limitSlow = intValue(sensors, "LimitSlow")
        let cppcLowest = intValue(cpuInfo, "CPPCLowest")
        let cppcNominal = intValue(cpuInfo, "CPPCNominal")
        let cppcHighest = intValue(cpuInfo, "CPPCHighest")
        let maxBoostMHz = intValue(cpuInfo, "MaxBoostFreqMHz")

        return ZenPMSnapshot(
            connected: true,
            helperAvailable: helperOK,
            boostEnabled: boostEnabled,
            epp: epp,
            governor: governor,
            avgFreqMHz: avgFreqMHz,
            maxFreqMHz: maxFreqMHz,
            packagePowerWatts: pkgW,
            coresPowerWatts: coresW,
            tdieC: tdieC,
            limitFast: limitFast,
            limitSlow: limitSlow,
            cppcLowest: cppcLowest,
            cppcNominal: cppcNominal,
            cppcHighest: cppcHighest,
            maxBoostFreqMHz: maxBoostMHz
        )
    }

    public func apply(
        boost: Bool? = nil,
        epp: Int? = nil,
        minPerf: Int? = nil,
        maxPerf: Int? = nil
    ) -> (ControlActionResult, ZenPMSnapshot) {
        let before = readSnapshot()
        guard before.connected else {
            return (
                ControlActionResult(success: false, property: "AMDZenPM", message: "AMDZenPM.kext chưa được nạp."),
                before
            )
        }
        guard before.helperAvailable else {
            return (
                ControlActionResult(success: false, property: "AMDZenPM", message: "Thiếu helper /usr/local/bin/zenpm-ctl."),
                before
            )
        }

        var args: [String] = ["-n", Self.helperPath, "apply"]
        if let boost {
            args.append(contentsOf: ["--boost", boost ? "1" : "0"])
        }
        if let epp {
            let clamped = min(255, max(0, epp))
            args.append(contentsOf: ["--epp", "\(clamped)"])
        }
        if let minPerf, let maxPerf {
            let lo = min(255, max(0, minPerf))
            let hi = min(255, max(lo, maxPerf))
            args.append(contentsOf: ["--min-perf", "\(lo)", "--max-perf", "\(hi)"])
        }
        guard args.count > 3 else {
            return (
                ControlActionResult(success: false, property: "AMDZenPM", message: "Không có tham số ZenPM nào để áp dụng."),
                before
            )
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = args
        let errPipe = Pipe()
        let outPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = outPipe

        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (
                ControlActionResult(success: false, property: "AMDZenPM", message: "Lỗi gọi zenpm-ctl: \(error.localizedDescription)"),
                readSnapshot()
            )
        }

        if proc.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let msg = errStr.isEmpty ? "zenpm-ctl thất bại (exit \(proc.terminationStatus))." : errStr
            return (
                ControlActionResult(success: false, property: "AMDZenPM", message: msg),
                readSnapshot()
            )
        }

        // Brief wait so AMDZenPM telemetry reflects updated Boost/EPP on readback.
        let after = readSnapshot()
        var parts: [String] = []
        if let boost {
            parts.append("Turbo Boost: \(boost ? "Bật" : "Tắt")")
        }
        if let epp {
            parts.append("EPP: \(min(255, max(0, epp)))")
        }
        return (
            ControlActionResult(success: true, property: "AMDZenPM", message: "Đã áp dụng Ryzen PM (\(parts.joined(separator: ", ")))."),
            after
        )
    }

    private func intValue(_ dict: [String: Any], _ key: String) -> Int? {
        if let num = dict[key] as? NSNumber {
            return num.intValue
        }
        if let i = dict[key] as? Int {
            return i
        }
        return nil
    }

    private func boolValue(_ dict: [String: Any], _ key: String) -> Bool? {
        if let b = dict[key] as? Bool {
            return b
        }
        if let num = dict[key] as? NSNumber {
            return num.boolValue
        }
        return nil
    }
}
