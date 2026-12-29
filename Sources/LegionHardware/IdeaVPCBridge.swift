import Foundation
import IOKit

/// Communicates with `ReYogaSMC` (preferred) or upstream `YogaSMC` `IdeaVPC` kernel driver.
/// - `ReYogaSMC` (`ForkName == "ReYogaSMC"` or `ControlProtocolVersion >= 1`): uses `ControlRequest` + `LastControlResult`.
/// - Upstream `YogaSMC` (`ControlProtocolVersion == 0`): falls back to direct `IORegistryEntrySetCFProperty`.
public final class IdeaVPCBridge: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.ce1lo.legiontoolkit.ideavpc", qos: .userInitiated)
    private var requestCounter: UInt64 = 0

    public init() {}

    private func findService() -> io_service_t {
        guard let matching = IOServiceMatching("IdeaVPC") else { return 0 }
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == kIOReturnSuccess else { return 0 }
        defer { IOObjectRelease(iterator) }

        var fallback: io_service_t = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            if let fork = IORegistryEntryCreateCFProperty(service, "ForkName" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
               fork == "ReYogaSMC" {
                if fallback != 0 { IOObjectRelease(fallback) }
                return service
            }
            if fallback == 0 {
                fallback = service
            } else {
                IOObjectRelease(service)
            }
        }
        return fallback
    }

    private func readProperties(of service: io_service_t) -> [String: Any]? {
        var unmanaged: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0)
        guard kr == kIOReturnSuccess, let dict = unmanaged?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return dict
    }

    private func intValue(_ dict: [String: Any], _ key: String) -> Int? {
        if let num = dict[key] as? NSNumber {
            return num.intValue
        }
        return nil
    }

    private func boolValue(_ dict: [String: Any], _ key: String) -> Bool {
        if let b = dict[key] as? Bool { return b }
        if let num = dict[key] as? NSNumber { return num.intValue != 0 }
        return false
    }

    public func readSnapshot() -> IdeaVPCSnapshot {
        queue.sync {
            let service = findService()
            guard service != 0 else {
                return IdeaVPCSnapshot(
                    connected: false,
                    lastError: "Không tìm thấy driver ReYogaSMC / YogaSMC (IdeaVPC)."
                )
            }
            defer { IOObjectRelease(service) }

            guard let props = readProperties(of: service) else {
                return IdeaVPCSnapshot(
                    connected: false,
                    lastError: "Không thể đọc thuộc tính IORegistry của IdeaVPC."
                )
            }

            return parseSnapshot(from: props)
        }
    }

    private func parseSnapshot(from props: [String: Any]) -> IdeaVPCSnapshot {
        let isReYogaSMC = (props["ForkName"] as? String) == "ReYogaSMC" || (intValue(props, "ControlProtocolVersion") ?? 0) >= 1
        let driverVersion = props["VersionInfo"] as? String ?? (isReYogaSMC ? "ReYogaSMC" : "YogaSMC")
        let protocolVersion = intValue(props, "ControlProtocolVersion") ?? 0
        let telemetrySource = props["TelemetrySource"] as? String ?? (isReYogaSMC ? "ReYogaSMC" : "YogaSMC")

        let machineType = (props["FirmwareMachineType"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let biosFamily = (props["FirmwareBIOSFamily"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let matched = HardwareProfileCatalog.shared.match(machineType: machineType, biosFamily: biosFamily)
        let profile: String
        if matched.id != "generic-legion" {
            let tag = [machineType, biosFamily].compactMap { $0 }.joined(separator: " · ")
            profile = tag.isEmpty ? matched.name : "\(matched.name) (\(tag))"
        } else if let machineType, let biosFamily {
            profile = "\(machineType) · \(biosFamily)"
        } else if let machineType {
            profile = machineType
        } else {
            profile = matched.name
        }

        var features: [String: FeatureCapability] = [:]
        if let rawFeatures = props["FeatureStatus"] as? [String: [String: Any]] {
            for (key, value) in rawFeatures {
                let available = (value["Available"] as? Bool) ?? ((value["Available"] as? NSNumber)?.boolValue ?? false)
                let backend = value["Backend"] as? String ?? ""
                let reason = value["Reason"] as? String ?? ""
                features[key] = FeatureCapability(available: available, backend: backend, reason: reason)
            }
        } else {
            // Upstream YogaSMC fallback: infer available controls directly from published IORegistry keys.
            let backend = "YogaSMC"
            let inferredKeys: [(feature: String, propKeys: [String])] = [
                ("SmartFanMode", ["SmartFanMode", "ThermalMode"]),
                ("ConservationMode", ["ConservationMode"]),
                ("RapidChargeMode", ["RapidChargeMode"]),
                ("AlwaysOnUSBState", ["AlwaysOnUSBState", "AlwaysOnUSBMode"]),
                ("FnlockMode", ["FnlockMode"]),
                ("DisplayOverDrive", ["DisplayOverDrive"]),
                ("WinKeyLock", ["WinKeyLock"]),
                ("TouchpadLock", ["TouchpadLock"]),
                ("BacklightLevel", ["BacklightLevel"]),
                ("CPUSustainedPower", ["CPUSustainedPower"]),
                ("CPUBoostPower", ["CPUBoostPower"])
            ]
            for item in inferredKeys {
                if item.propKeys.contains(where: { props[$0] != nil }) {
                    features[item.feature] = FeatureCapability(available: true, backend: backend)
                }
            }
        }

        var sustainedRange = matched.defaultSustainedRange
        var boostRange = matched.defaultBoostRange
        var extendedValues: [String: Int] = [:]
        var extendedRanges: [String: PowerLimitRange] = [:]
        let extendedKeys = [
            "CPUPeakPower", "CPUTempLimit", "APUsPPTPower", "CPUCrossLoadPower",
            "GPUcTGPPower", "GPUPPABPower", "GPUTempLimit"
        ]
        if let ranges = props["PowerLimitRanges"] as? [String: [String: Any]] {
            if let s = ranges["CPUSustainedPower"],
               let min = (s["Min"] as? NSNumber)?.intValue,
               let max = (s["Max"] as? NSNumber)?.intValue {
                let step = (s["Step"] as? NSNumber)?.intValue ?? 1
                sustainedRange = PowerLimitRange(min: min, max: max, step: step)
            }
            if let b = ranges["CPUBoostPower"],
               let min = (b["Min"] as? NSNumber)?.intValue,
               let max = (b["Max"] as? NSNumber)?.intValue {
                let step = (b["Step"] as? NSNumber)?.intValue ?? 1
                boostRange = PowerLimitRange(min: min, max: max, step: step)
            }
            for key in extendedKeys {
                if let r = ranges[key],
                   let min = (r["Min"] as? NSNumber)?.intValue,
                   let max = (r["Max"] as? NSNumber)?.intValue {
                    let step = (r["Step"] as? NSNumber)?.intValue ?? 1
                    extendedRanges[key] = PowerLimitRange(min: min, max: max, step: step)
                }
            }
        }
        for key in extendedKeys {
            if let val = intValue(props, key) {
                extendedValues[key] = val
            }
        }

        let powerLimits = PowerLimitState(
            sustainedWatts: intValue(props, "CPUSustainedPower"),
            boostWatts: intValue(props, "CPUBoostPower"),
            sustainedRange: sustainedRange,
            boostRange: boostRange,
            isModified: boolValue(props, "CPUPowerModified"),
            extendedValues: extendedValues,
            extendedRanges: extendedRanges
        )

        let rawUSB = intValue(props, "AlwaysOnUSBState") ?? (boolValue(props, "AlwaysOnUSBMode") ? 1 : 0)
        let usbState = AlwaysOnUSBState(rawValue: rawUSB) ?? .off

        let smartFan = (intValue(props, "SmartFanMode") ?? intValue(props, "ThermalMode")).flatMap(SmartFanMode.init(rawValue:))
        let customModeSupported = boolValue(props, "CustomModeSupported") || boolValue(props, "CustomThermalModeSupported") || (isReYogaSMC ? false : matched.supportsCustomMode)
        let fanFullSpeed = boolValue(props, "FanFullSpeed")
        let fanCurve: [Int]
        if let rawCurve = props["CustomFanTable"] as? Data, rawCurve.count == 10 {
            fanCurve = CustomPowerProfile.sanitizeCurve(rawCurve.map { Int($0) })
        } else {
            fanCurve = CustomPowerProfile.defaultFanCurve
        }

        return IdeaVPCSnapshot(
            connected: true,
            driverVersion: driverVersion,
            protocolVersion: protocolVersion,
            telemetrySource: telemetrySource,
            hardwareProfile: profile,
            cpuTempC: intValue(props, "CPUTemp"),
            gpuTempC: intValue(props, "GPUTemp"),
            fan1RPM: intValue(props, "Fan1RPM"),
            fan2RPM: intValue(props, "Fan2RPM"),
            smartFanMode: smartFan,
            customModeSupported: customModeSupported,
            fanFullSpeed: fanFullSpeed,
            customFanCurve: fanCurve,
            conservationMode: boolValue(props, "ConservationMode"),
            rapidChargeMode: boolValue(props, "RapidChargeMode"),
            alwaysOnUSBState: usbState,
            fnLockMode: boolValue(props, "FnlockMode"),
            displayOverDrive: boolValue(props, "DisplayOverDrive"),
            winKeyLock: boolValue(props, "WinKeyLock"),
            touchpadLock: boolValue(props, "TouchpadLock"),
            kbdBacklightLevel: intValue(props, "BacklightLevel"),
            powerLimits: powerLimits,
            features: features,
            lastError: nil
        )
    }

    // MARK: - Control Dispatch (matches ReYogaSMC DriverControlTransport.swift)

    private func sendControl(key: String, value: Any) -> (result: ControlActionResult, snapshot: IdeaVPCSnapshot?) {
        queue.sync {
            let service = findService()
            guard service != 0 else {
                return (
                    ControlActionResult(success: false, property: key, message: "Không tìm thấy driver IdeaVPC."),
                    nil
                )
            }
            defer { IOObjectRelease(service) }

            let initialProps = readProperties(of: service) ?? [:]
            let protocolVersion = intValue(initialProps, "ControlProtocolVersion") ?? 0
            if protocolVersion == 0 {
                // Upstream YogaSMC fallback: write CFProperty directly.
                var legacyKey = key
                var legacyValue: Any = value
                if key == "AlwaysOnUSBState", initialProps["AlwaysOnUSBState"] == nil, initialProps["AlwaysOnUSBMode"] != nil {
                    legacyKey = "AlwaysOnUSBMode"
                    legacyValue = ((value as? NSNumber)?.intValue ?? 0) > 0
                }
                let rc = IORegistryEntrySetCFProperty(service, legacyKey as CFString, legacyValue as CFTypeRef)
                _ = IORegistryEntrySetCFProperty(service, "Update" as CFString, kCFBooleanTrue)
                let afterProps = readProperties(of: service)
                let msg = (rc == kIOReturnSuccess)
                    ? "Đã gửi \(legacyKey) tới YogaSMC."
                    : String(format: "YogaSMC từ chối %@ (0x%08x).", legacyKey, UInt32(bitPattern: rc))
                return (ControlActionResult(success: rc == kIOReturnSuccess, property: key, message: msg), afterProps.map { parseSnapshot(from: $0) })
            }

            requestCounter &+= 1
            let requestID = "legiontk-\(ProcessInfo.processInfo.processIdentifier)-\(requestCounter)"
            let request: NSDictionary = [
                "Property": key,
                "Value": value,
                "RequestID": requestID
            ]

            let transport = IORegistryEntrySetCFProperty(service, "ControlRequest" as CFString, request)
            var props = readProperties(of: service)
            var resultDict = props?["LastControlResult"] as? [String: Any] ?? [:]
            var correlated = (resultDict["RequestID"] as? String) == requestID
            let status = (resultDict["Status"] as? NSNumber)?.uint32Value ?? UInt32.max
            let readbackPending = (resultDict["ReadbackPending"] as? Bool) == true
            var confirmed = (transport == kIOReturnSuccess) && correlated && (status == 0) && !readbackPending

            if transport == kIOReturnSuccess, correlated, readbackPending {
                for _ in 0..<10 {
                    Thread.sleep(forTimeInterval: 0.1)
                    _ = IORegistryEntrySetCFProperty(service, "Update" as CFString, kCFBooleanTrue)
                    props = readProperties(of: service)
                    resultDict = props?["LastControlResult"] as? [String: Any] ?? [:]
                    correlated = (resultDict["RequestID"] as? String) == requestID
                    guard correlated else { break }
                    if let actual = props?[key] as? NSNumber,
                       let requested = value as? NSNumber,
                       actual.int64Value == requested.int64Value {
                        confirmed = true
                        break
                    }
                }
            }

            let message: String
            if confirmed {
                message = "Đã áp dụng \(key)."
            } else if transport != kIOReturnSuccess {
                message = String(format: "Lỗi giao tiếp IOKit cho %@ (0x%08x).", key, UInt32(bitPattern: transport))
            } else if !correlated {
                message = "Không nhận được phản hồi khớp RequestID từ IdeaVPC."
            } else if readbackPending {
                message = "Firmware chưa xác nhận giá trị mới cho \(key)."
            } else {
                message = (resultDict["Reason"] as? String) ?? String(format: "Lỗi firmware (0x%08x).", status)
            }

            let updatedSnapshot = props.map { parseSnapshot(from: $0) }
            return (ControlActionResult(success: confirmed, property: key, message: message), updatedSnapshot)
        }
    }

    // Exact OSNumber vs OSBoolean types verified against IdeaVPC::setControl() in ReYogaSMC:
    // - SmartFanMode, AlwaysOnUSBState, DisplayOverDrive, WinKeyLock, TouchpadLock,
    //   CPUSustainedPower, CPUBoostPower, CPUPowerReset -> NSNumber (UInt32)
    // - ConservationMode, RapidChargeMode, FnlockMode -> Bool (OSBoolean)

    public func setSmartFanMode(_ mode: SmartFanMode) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "SmartFanMode", value: NSNumber(value: UInt32(mode.rawValue)))
    }

    public func setConservationMode(_ enabled: Bool) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "ConservationMode", value: enabled)
    }

    public func setRapidChargeMode(_ enabled: Bool) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "RapidChargeMode", value: enabled)
    }

    public func setAlwaysOnUSBState(_ state: AlwaysOnUSBState) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "AlwaysOnUSBState", value: NSNumber(value: UInt32(state.rawValue)))
    }

    public func setFnLock(_ enabled: Bool) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "FnlockMode", value: enabled)
    }

    public func setDisplayOverDrive(_ enabled: Bool) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "DisplayOverDrive", value: NSNumber(value: UInt32(enabled ? 1 : 0)))
    }

    public func setWinKeyLock(_ enabled: Bool) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "WinKeyLock", value: NSNumber(value: UInt32(enabled ? 1 : 0)))
    }

    public func setTouchpadLock(_ enabled: Bool) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "TouchpadLock", value: NSNumber(value: UInt32(enabled ? 1 : 0)))
    }

    public func setCPUSustainedPower(_ watts: Int) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "CPUSustainedPower", value: NSNumber(value: UInt32(max(0, watts))))
    }

    public func setCPUBoostPower(_ watts: Int) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "CPUBoostPower", value: NSNumber(value: UInt32(max(0, watts))))
    }

    public func setPowerLimit(key: String, value: Int) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: key, value: NSNumber(value: UInt32(max(0, value))))
    }

    public func resetCPUPowerLimits() -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "CPUPowerReset", value: NSNumber(value: UInt32(0)))
    }

    public func setFanFullSpeed(_ enabled: Bool) -> (ControlActionResult, IdeaVPCSnapshot?) {
        sendControl(key: "FanFullSpeed", value: enabled)
    }

    public func setCustomFanCurve(_ levels: [Int]) -> (ControlActionResult, IdeaVPCSnapshot?) {
        let sanitized = CustomPowerProfile.sanitizeCurve(levels)
        let data = Data(sanitized.map { UInt8(clamping: $0) }) as NSData
        return sendControl(key: "CustomFanTable", value: data)
    }

    public func setKeyboardBacklightLevel(_ level: Int) -> (ControlActionResult, IdeaVPCSnapshot?) {
        let clamped = min(2, max(0, level))
        return sendControl(key: "BacklightLevel", value: NSNumber(value: UInt32(clamped)))
    }
}
