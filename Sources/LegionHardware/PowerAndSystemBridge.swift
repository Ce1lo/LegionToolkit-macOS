import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import Metal

/// Live battery telemetry, AC/Battery transition watcher, Power Automation persistence,
/// LaunchAgent controls (`com.local.mouse-scroll-flip`, `com.local.legion-display`),
/// Caffeinate assertion, and GPU / Metal / CPU status reader.
public final class PowerAndSystemBridge: @unchecked Sendable {
    public static let automationDefaultsKey = "legion.toolkit.automationConfig"
    public static let mouseScrollFlipLabel = "com.local.mouse-scroll-flip"
    public static let legionDisplayLabel = "com.local.legion-display"

    private let lock = NSLock()
    public let scrollFlip = ScrollFlipHelper()
    private var caffeinateAssertionID: IOPMAssertionID = 0
    private var caffeinateActive: Bool = false
    private var cachedAlc257Running: Bool = false
    private var lastAlc257Check: Date = .distantPast

    private var powerRunLoopSource: CFRunLoopSource?
    private var lastExternalConnected: Bool?
    private var powerChangeHandler: (@Sendable (Bool) -> Void)?

    public init() {}

    deinit {
        stopPowerWatcher()
        setCaffeinateEnabled(false)
    }

    // MARK: - Battery Telemetry (AppleSmartBattery)

    public func readBatterySnapshot() -> BatterySnapshot {
        guard let matching = IOServiceMatching("AppleSmartBattery") else {
            return BatterySnapshot()
        }
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == kIOReturnSuccess else {
            return BatterySnapshot()
        }
        defer { IOObjectRelease(iterator) }

        let service = IOIteratorNext(iterator)
        guard service != 0 else { return BatterySnapshot() }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return BatterySnapshot()
        }

        let currentMah = (props["AppleRawCurrentCapacity"] as? NSNumber)?.intValue
            ?? (props["CurrentCapacity"] as? NSNumber)?.intValue ?? 0
        let maxMah = (props["AppleRawMaxCapacity"] as? NSNumber)?.intValue
            ?? (props["MaxCapacity"] as? NSNumber)?.intValue ?? 0
        let designMah = (props["DesignCapacity"] as? NSNumber)?.intValue
            ?? ((props["BatteryData"] as? [String: Any])?["DesignCapacity"] as? NSNumber)?.intValue ?? 0
        let cycleCount = (props["CycleCount"] as? NSNumber)?.intValue ?? 0
        let voltageMV = (props["Voltage"] as? NSNumber)?.intValue ?? 0

        // InstantAmperage is reported as signed 64-bit integer in mA (negative while discharging).
        let rawAmperage: Int
        if let num = props["InstantAmperage"] as? NSNumber {
            rawAmperage = Int(Int64(bitPattern: num.uint64Value))
        } else if let num = props["Amperage"] as? NSNumber {
            rawAmperage = Int(Int64(bitPattern: num.uint64Value))
        } else {
            rawAmperage = 0
        }

        let watts = (Double(voltageMV) / 1000.0) * (Double(rawAmperage) / 1000.0)

        let externalConnected = (props["ExternalConnected"] as? Bool)
            ?? ((props["ExternalConnected"] as? NSNumber)?.boolValue ?? false)
        let isCharging = (props["IsCharging"] as? Bool)
            ?? ((props["IsCharging"] as? NSNumber)?.boolValue ?? false)
        let fullyCharged = (props["FullyCharged"] as? Bool)
            ?? ((props["FullyCharged"] as? NSNumber)?.boolValue ?? false)

        let percent: Int
        if let soc = (props["BatteryData"] as? [String: Any])?["StateOfCharge"] as? NSNumber {
            percent = min(100, max(0, soc.intValue))
        } else if maxMah > 0 {
            percent = min(100, max(0, Int((Double(currentMah) / Double(maxMah) * 100.0).rounded())))
        } else {
            percent = 0
        }

        // AppleSmartBattery reports Temperature as centi-Celsius (e.g. 2931 -> 29.31 C) on VirtualSMC.
        let tempRaw = (props["Temperature"] as? NSNumber)?.doubleValue ?? 0
        let tempC: Double
        if tempRaw > 1000 {
            tempC = tempRaw / 100.0
        } else if tempRaw > 0 {
            tempC = tempRaw
        } else {
            tempC = 0
        }

        let adapterWatts = ((props["AdapterDetails"] as? [String: Any])?["Watts"] as? NSNumber)?.intValue

        return BatterySnapshot(
            percent: percent,
            currentCapacityMah: currentMah,
            maxCapacityMah: maxMah,
            designCapacityMah: designMah,
            cycleCount: cycleCount,
            voltageMV: voltageMV,
            instantAmperageMA: rawAmperage,
            watts: watts,
            temperatureC: tempC,
            externalConnected: externalConnected,
            isCharging: isCharging,
            fullyCharged: fullyCharged,
            adapterWatts: adapterWatts
        )
    }

    // MARK: - AC / Battery Transition Watcher

    public func startPowerWatcher(onChange: @escaping @Sendable (Bool) -> Void) {
        stopPowerWatcher()
        let currentAC = readBatterySnapshot().externalConnected

        lock.lock()
        lastExternalConnected = currentAC
        powerChangeHandler = onChange
        lock.unlock()

        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let watcher = Unmanaged<PowerAndSystemBridge>.fromOpaque(ctx).takeUnretainedValue()
            watcher.handlePowerSourceNotification()
        }, context)?.takeRetainedValue() else {
            return
        }

        lock.lock()
        powerRunLoopSource = source
        lock.unlock()

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    public func stopPowerWatcher() {
        lock.lock()
        let source = powerRunLoopSource
        powerRunLoopSource = nil
        powerChangeHandler = nil
        lock.unlock()

        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func handlePowerSourceNotification() {
        let nowAC = readBatterySnapshot().externalConnected
        let handler: (@Sendable (Bool) -> Void)?
        let changed: Bool

        lock.lock()
        if lastExternalConnected == nil {
            lastExternalConnected = nowAC
            changed = false
        } else if lastExternalConnected != nowAC {
            lastExternalConnected = nowAC
            changed = true
        } else {
            changed = false
        }
        handler = powerChangeHandler
        lock.unlock()

        if changed, let handler {
            handler(nowAC)
        }
    }

    // MARK: - Power Automation Rules Persistence

    public func loadAutomationConfig() -> PowerAutomationConfig {
        guard let data = UserDefaults.standard.data(forKey: Self.automationDefaultsKey),
              let decoded = try? JSONDecoder().decode(PowerAutomationConfig.self, from: data) else {
            return PowerAutomationConfig() // disabled by default
        }
        return decoded
    }

    public func saveAutomationConfig(_ config: PowerAutomationConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.automationDefaultsKey)
        }
    }

    // MARK: - LaunchAgents (mouse-scroll-flip & legion-display)

    private func plistURL(for label: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    private func queryLaunchAgent(label: String) -> (loaded: Bool, running: Bool, exitCode: Int?) {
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
            return (false, false, nil)
        }

        guard proc.terminationStatus == 0 else {
            return (false, false, nil)
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""

        var pidRunning = false
        var exitCode: Int?
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\"PID\"") {
                pidRunning = true
            } else if trimmed.hasPrefix("\"LastExitStatus\""),
                      let eq = trimmed.split(separator: "=").last {
                let digits = eq.trimmingCharacters(in: CharacterSet(charactersIn: " ;"))
                if let rawStatus = Int(digits) {
                    // launchctl prints waitpid(2) status: exit code is high byte when low 7 bits are 0.
                    exitCode = (rawStatus & 0x7F) == 0 ? (rawStatus >> 8) : -(rawStatus & 0x7F)
                }
            }
        }
        return (true, pidRunning, exitCode)
    }

    private func runLaunchctl(_ args: [String]) -> (ok: Bool, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = args
        proc.standardOutput = Pipe()
        let errPipe = Pipe()
        proc.standardError = errPipe

        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (false, error.localizedDescription)
        }

        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (proc.terminationStatus == 0, errText)
    }

    private func checkAlc257DaemonRunning() -> Bool {
        if Date().timeIntervalSince(lastAlc257Check) < 10.0 {
            return cachedAlc257Running
        }
        lastAlc257Check = Date()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-f", "alc257-jackfix.sh"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            cachedAlc257Running = (proc.terminationStatus == 0)
        } catch {
            cachedAlc257Running = false
        }
        return cachedAlc257Running
    }

    public func readUtilityStatus() -> UtilityStatus {
        let fm = FileManager.default
        let scrollInstalled = fm.fileExists(atPath: plistURL(for: Self.mouseScrollFlipLabel).path)
        let displayInstalled = fm.fileExists(atPath: plistURL(for: Self.legionDisplayLabel).path)

        let scrollState = queryLaunchAgent(label: Self.mouseScrollFlipLabel)
        let displayState = queryLaunchAgent(label: Self.legionDisplayLabel)
        let builtInScrollRunning = scrollFlip.isRunning
        let needsAX = !scrollFlip.isPermissionGranted

        let autoHiDPI = UserDefaults.standard.bool(forKey: "legion.toolkit.autoHiDPI.enabled")
        let prefW = UserDefaults.standard.integer(forKey: "legion.toolkit.autoHiDPI.width")
        let prefH = UserDefaults.standard.integer(forKey: "legion.toolkit.autoHiDPI.height")
        let prefHz = UserDefaults.standard.integer(forKey: "legion.toolkit.autoHiDPI.hz")
        let prefLabel = (prefW > 0 && prefH > 0) ? "\(prefW)×\(prefH)\(prefHz > 0 ? " @\(prefHz)Hz" : "") HiDPI" : ""

        lock.lock()
        let caffeinate = caffeinateActive
        lock.unlock()

        let bootLoDPI = UserDefaults.standard.object(forKey: "legion.toolkit.bootLoDPIThenHiDPI") == nil
            ? true
            : UserDefaults.standard.bool(forKey: "legion.toolkit.bootLoDPIThenHiDPI")
        let batterySaver = UserDefaults.standard.bool(forKey: "legion.toolkit.batteryLoDPISaver")

        return UtilityStatus(
            mouseScrollFlipInstalled: scrollInstalled,
            mouseScrollFlipRunning: builtInScrollRunning || scrollState.running,
            mouseScrollFlipBuiltIn: builtInScrollRunning,
            mouseScrollFlipNeedsAccessibility: needsAX,
            legionDisplayInstalled: displayInstalled,
            legionDisplayLoaded: displayState.loaded,
            legionDisplayLastExitCode: displayState.exitCode,
            autoHiDPIEnabled: autoHiDPI,
            preferredHiDPILabel: prefLabel,
            bootLoDPIThenHiDPI: bootLoDPI,
            batteryLoDPISaver: batterySaver,
            alc257DaemonRunning: checkAlc257DaemonRunning(),
            caffeinateActive: caffeinate
        )
    }

    public func setLaunchAgentEnabled(label: String, enabled: Bool) -> ControlActionResult {
        let plist = plistURL(for: label)
        let uid = getuid()
        let domain = "gui/\(uid)"

        if enabled {
            guard FileManager.default.fileExists(atPath: plist.path) else {
                return ControlActionResult(
                    success: false,
                    property: label,
                    message: "Không tìm thấy \(plist.lastPathComponent)."
                )
            }
            let current = queryLaunchAgent(label: label)
            if current.loaded {
                let kick = runLaunchctl(["kickstart", "-k", "\(domain)/\(label)"])
                return ControlActionResult(
                    success: kick.ok,
                    property: label,
                    message: kick.ok ? "Đã bật lại \(label)." : "Không thể khởi chạy \(label): \(kick.stderr)"
                )
            }
            let res = runLaunchctl(["bootstrap", domain, plist.path])
            return ControlActionResult(
                success: res.ok,
                property: label,
                message: res.ok ? "Đã bật \(label)." : "Không thể nạp \(label): \(res.stderr)"
            )
        } else {
            let current = queryLaunchAgent(label: label)
            if !current.loaded {
                return ControlActionResult(success: true, property: label, message: "Đã tắt \(label).")
            }
            let res = runLaunchctl(["bootout", "\(domain)/\(label)"])
            return ControlActionResult(
                success: res.ok,
                property: label,
                message: res.ok ? "Đã tắt \(label)." : "Không thể tắt \(label): \(res.stderr)"
            )
        }
    }

    // MARK: - Caffeinate (IOPMAssertion)

    public func setCaffeinateEnabled(_ enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }

        if enabled {
            guard !caffeinateActive else { return }
            var assertionID: IOPMAssertionID = 0
            let reason = "LegionToolkit - Keep Display Awake" as CFString
            let kr = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &assertionID
            )
            if kr == kIOReturnSuccess {
                caffeinateAssertionID = assertionID
                caffeinateActive = true
            }
        } else {
            guard caffeinateActive else { return }
            IOPMAssertionRelease(caffeinateAssertionID)
            caffeinateAssertionID = 0
            caffeinateActive = false
        }
    }

    public var isCaffeinateActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return caffeinateActive
    }

    // MARK: - CPU / GPU / Metal Status

    private func readCPUBrandString() -> String {
        var size: size_t = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else {
            return "CPU"
        }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 else {
            return "CPU"
        }
        let raw = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "CPU" : raw
    }

    public func readGPUStatus() -> GPUStatus {
        let devices = MTLCopyAllDevices()
        let primary = devices.first(where: { !$0.isLowPower }) ?? devices.first
        let secondary = devices.first(where: { $0.isLowPower && $0.registryID != primary?.registryID })

        let metalLabel: String
        if let dev = primary {
            if #available(macOS 26.0, *), dev.supportsFamily(.metal4) {
                metalLabel = "Metal 4"
            } else if dev.supportsFamily(.metal3) {
                metalLabel = "Metal 3"
            } else {
                metalLabel = "Metal"
            }
        } else {
            metalLabel = "Không khả dụng"
        }

        let pciInfo = readPrimaryPCIInfo(matchingName: primary?.name ?? "")
        let vramGB = pciInfo.vramGB ?? {
            if let dev = primary {
                let bytes = dev.recommendedMaxWorkingSetSize
                let gb = Int((Double(bytes) / (1024.0 * 1024.0 * 1024.0)).rounded())
                return gb > 0 ? gb : 0
            }
            return 0
        }()

        let accelStats = readIOAcceleratorStats()
        let vramTotalMB = accelStats.vramTotalMB ?? (vramGB > 0 ? vramGB * 1024 : nil)

        return GPUStatus(
            cpuName: readCPUBrandString(),
            dgpuName: primary?.name ?? "Unknown GPU",
            dgpuVendorID: pciInfo.vendorID,
            dgpuDeviceID: pciInfo.deviceID,
            vramGB: vramGB,
            metalSupport: metalLabel,
            igpuName: secondary?.name ?? "",
            igpuDriverLoaded: secondary != nil,
            utilizationPct: accelStats.utilizationPct,
            memoryUtilizationPct: accelStats.memoryUtilizationPct,
            vramUsedMB: accelStats.vramUsedMB,
            vramTotalMB: vramTotalMB,
            powerWatts: accelStats.powerWatts,
            powerLimitWatts: accelStats.powerLimitWatts,
            coreClockMHz: accelStats.coreClockMHz,
            memClockMHz: accelStats.memClockMHz,
            performanceState: accelStats.performanceState,
            tempC: accelStats.tempC,
            nvdecUtilPct: accelStats.nvdecUtilPct,
            nvencUtilPct: accelStats.nvencUtilPct
        )
    }

    private func readIOAcceleratorStats() -> (
        utilizationPct: Int?,
        memoryUtilizationPct: Int?,
        vramUsedMB: Int?,
        vramTotalMB: Int?,
        powerWatts: Double?,
        powerLimitWatts: Double?,
        coreClockMHz: Int?,
        memClockMHz: Int?,
        performanceState: Int?,
        tempC: Int?,
        nvdecUtilPct: Int?,
        nvencUtilPct: Int?
    ) {
        guard let matching = IOServiceMatching("IOAccelerator") else {
            return (nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil)
        }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == kIOReturnSuccess else {
            return (nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil)
        }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let props = propsRef?.takeRetainedValue() as? [String: Any],
                  let stats = props["PerformanceStatistics"] as? [String: Any] else {
                continue
            }
            let util = (stats["Device Utilization %"] as? NSNumber)?.intValue
            let memUtil = (stats["Memory Utilization %"] as? NSNumber)?.intValue
            let vramUsedMB = (stats["vramUsedBytes"] as? NSNumber).map { Int($0.uint64Value / (1024 * 1024)) }
            let vramTotalMB = (props["VRAM,totalMB"] as? NSNumber)?.intValue
                ?? (stats["vramFreeBytes"] as? NSNumber).flatMap { freeNum in
                    (stats["vramUsedBytes"] as? NSNumber).map { usedNum in
                        Int((freeNum.uint64Value + usedNum.uint64Value) / (1024 * 1024))
                    }
                }
            let powerW = (stats["Total Power(mW)"] as? NSNumber).map { $0.doubleValue / 1000.0 }
            let powerLimitW = (stats["Power Limit(mW)"] as? NSNumber).map { $0.doubleValue / 1000.0 }
            let coreMHz = (stats["Core Clock(MHz)"] as? NSNumber)?.intValue
            let memMHz = (stats["Memory Clock(MHz)"] as? NSNumber)?.intValue
            let pstate = (stats["Performance State"] as? NSNumber)?.intValue
            let tempC = (stats["Temperature(C)"] as? NSNumber)?.intValue
            let nvdec = (stats["NVDEC Utilization %"] as? NSNumber)?.intValue
            let nvenc = (stats["NVENC Utilization %"] as? NSNumber)?.intValue
            return (util, memUtil, vramUsedMB, vramTotalMB, powerW, powerLimitW, coreMHz, memMHz, pstate, tempC, nvdec, nvenc)
        }
        return (nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil)
    }

    private func readPCIUInt16(_ service: io_service_t, key: String) -> UInt16? {
        guard let data = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
              data.count >= 2 else {
            return nil
        }
        return UInt16(data[0]) | (UInt16(data[1]) << 8)
    }

    private func readPrimaryPCIInfo(matchingName: String) -> (vendorID: String, deviceID: String, vramGB: Int?) {
        guard let matching = IOServiceMatching("IOPCIDevice") else { return ("", "", nil) }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == kIOReturnSuccess else {
            return ("", "", nil)
        }
        defer { IOObjectRelease(iterator) }

        let preferVendor: UInt16?
        let low = matchingName.lowercased()
        if low.contains("nvidia") { preferVendor = 0x10DE }
        else if low.contains("amd") || low.contains("radeon") { preferVendor = 0x1002 }
        else if low.contains("intel") { preferVendor = 0x8086 }
        else { preferVendor = nil }

        var fallback: (String, String, Int?)?

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let vendorID = readPCIUInt16(service, key: "vendor-id"),
                  vendorID == 0x10DE || vendorID == 0x1002 || vendorID == 0x8086 else {
                continue
            }
            // Only display controllers (PCI class 0x03xxxx)
            if let classData = IORegistryEntryCreateCFProperty(service, "class-code" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
               classData.count >= 3, classData[2] != 0x03 {
                continue
            }
            let devID = readPCIUInt16(service, key: "device-id") ?? 0
            let vStr = String(format: "0x%04X", vendorID)
            let dStr = String(format: "0x%04X", devID)
            var vramGB: Int?
            if let mbNum = IORegistryEntryCreateCFProperty(service, "VRAM,totalMB" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                let gb = Int((mbNum.doubleValue / 1024.0).rounded())
                if gb > 0 { vramGB = gb }
            } else if let sizeData = IORegistryEntryCreateCFProperty(service, "VRAM,totalsize" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data {
                if sizeData.count >= 8 {
                    let bytes = sizeData.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
                    let gb = Int((Double(bytes) / (1024.0 * 1024.0 * 1024.0)).rounded())
                    if gb > 0 { vramGB = gb }
                } else if sizeData.count >= 4 {
                    let bytes = sizeData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                    let gb = Int((Double(bytes) / (1024.0 * 1024.0 * 1024.0)).rounded())
                    if gb > 0 { vramGB = gb }
                }
            }
            if let preferVendor, vendorID == preferVendor {
                return (vStr, dStr, vramGB)
            }
            if fallback == nil {
                fallback = (vStr, dStr, vramGB)
            }
        }
        return fallback ?? ("", "", nil)
    }
}
