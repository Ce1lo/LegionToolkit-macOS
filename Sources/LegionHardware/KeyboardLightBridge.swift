import AppKit
import Foundation
import IOKit
import IOKit.hid

/// Safely accesses Lenovo Legion ITE vendor-defined HID feature report interfaces:
/// - **4-Zone RGB** (`VID 0x048D`, `PID 0xC9xx`, `MaxFeatureReportSize >= 33`): uses the real 33-byte Report ID `0xCC` protocol.
/// - **Fallback / White-only** (`VID 0x048D`, `PID 0xC102`, 17-byte Report ID `0x5A`): does NOT send invalid `0x5A 0xC4` RGB packets;
///   white backlight brightness is routed through `IdeaVPC` `BacklightLevel` (`WMI Lighting` / `ACPI KBLC`).
///
/// SAFETY INVARIANT:
/// - Strictly filters `PrimaryUsagePage >= 0xFF00` (vendor-defined pages only).
/// - Always opens with `kIOHIDOptionsTypeNone` (0, non-exclusive).
/// - NEVER opens or seizes `UsagePage 1 / Usage 6` (built-in keyboard input).
public final class KeyboardLightBridge: @unchecked Sendable {
    public static let targetVendorID = 0x048D
    public static var supportedProductIDs: Set<Int> {
        HardwareProfileCatalog.shared.allSupportedITEProductIDs
    }
    public static let preferredUsagePage = 0xFF89
    public static let preferredUsage = 0x10
    public static let rgbFeatureReportID: Int = 0xCC
    public static let rgbFeatureReportLength: Int = 33
    public static let fallbackFeatureReportID: Int = 0x5A
    public static let fallbackFeatureReportLength: Int = 17

    private static func isFourZoneRGB(productID: Int, maxFeatureSize: Int) -> Bool {
        (productID & 0xFF00) == 0xC900 && maxFeatureSize >= rgbFeatureReportLength
    }

    private let lock = NSLock()
    private var lastState = KeyboardBacklightState()

    public init() {}

    /// Reads static USB/HID metadata from IORegistry without opening the device
    /// (works even before TCC Input Monitoring permission is granted).
    private func inspectRegistryMetadata() -> (detected: Bool, product: String, productID: Int, usagePage: Int, usage: Int, maxFeatureSize: Int) {
        guard let matching = IOServiceMatching("IOHIDDevice") else {
            return (false, "ITE RGB Keyboard", 0, Self.preferredUsagePage, Self.preferredUsage, 17)
        }
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == kIOReturnSuccess else {
            return (false, "ITE RGB Keyboard", 0, Self.preferredUsagePage, Self.preferredUsage, 17)
        }
        defer { IOObjectRelease(iterator) }

        var preferredRGB: (Bool, String, Int, Int, Int, Int)?
        var fallbackRGB: (Bool, String, Int, Int, Int, Int)?
        var preferredFallback: (Bool, String, Int, Int, Int, Int)?
        var anyFallback: (Bool, String, Int, Int, Int, Int)?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let props = propsRef?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            let vid = (props[kIOHIDVendorIDKey] as? NSNumber)?.intValue ?? 0
            let pid = (props[kIOHIDProductIDKey] as? NSNumber)?.intValue ?? 0
            let page = (props[kIOHIDPrimaryUsagePageKey] as? NSNumber)?.intValue ?? 0
            let usage = (props[kIOHIDPrimaryUsageKey] as? NSNumber)?.intValue ?? 0
            // Strict safety guard: vendor-defined pages only (NEVER UsagePage 1 / Usage 6).
            guard vid == Self.targetVendorID,
                  Self.supportedProductIDs.contains(pid),
                  page >= 0xFF00 else {
                continue
            }
            let product = props[kIOHIDProductKey] as? String ?? String(format: "ITE RGB (%04X:%04X)", vid, pid)
            let maxFeature = (props[kIOHIDMaxFeatureReportSizeKey] as? NSNumber)?.intValue ?? Self.fallbackFeatureReportLength
            let candidate = (true, product, pid, page, usage, maxFeature)
            // Always prefer genuine 4-Zone RGB (048D:C9xx, >=33-byte 0xCC) over 048D:C102 (0x5A matrix).
            if Self.isFourZoneRGB(productID: pid, maxFeatureSize: maxFeature) {
                if page == Self.preferredUsagePage && usage == Self.rgbFeatureReportID {
                    return candidate
                }
                if preferredRGB == nil && page == Self.preferredUsagePage {
                    preferredRGB = candidate
                } else if fallbackRGB == nil {
                    fallbackRGB = candidate
                }
                continue
            }
            if page == Self.preferredUsagePage && usage == Self.preferredUsage {
                preferredFallback = candidate
            } else if anyFallback == nil {
                anyFallback = candidate
            }
        }
        return preferredRGB ?? fallbackRGB ?? preferredFallback ?? anyFallback ?? (false, "ITE RGB Keyboard", 0, Self.preferredUsagePage, Self.preferredUsage, 17)
    }

    private struct HIDError: Error {
        let code: IOReturn
        let message: String
    }

    private struct ReportReadError: Error {
        let code: IOReturn
    }

    /// Creates a non-exclusive IOHIDManager strictly filtered to detected Lenovo Legion ITE vendor page `>= 0xFF00`,
    /// double-checks every returned device, and executes `body` on the opened device.
    private func withVendorHIDDevice<T>(productID: Int, usagePage: Int, usage: Int, _ body: (IOHIDDevice) -> T) -> Result<T, HIDError> {
        guard productID != 0, usagePage >= 0xFF00 else {
            return .failure(HIDError(code: kIOReturnNotFound, message: "Chưa phát hiện interface đèn phím ITE."))
        }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matchDict: [String: Any] = [
            kIOHIDVendorIDKey: Self.targetVendorID,
            kIOHIDProductIDKey: productID,
            kIOHIDPrimaryUsagePageKey: usagePage,
            kIOHIDPrimaryUsageKey: usage
        ]
        IOHIDManagerSetDeviceMatching(manager, matchDict as CFDictionary)

        let openMgr = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openMgr == kIOReturnSuccess else {
            let message: String
            if openMgr == kIOReturnNotPermitted {
                message = "macOS chưa cấp quyền Theo dõi nhập liệu (Input Monitoring) cho LegionToolkit."
            } else {
                message = String(format: "Không thể mở HID manager (0x%08x).", UInt32(bitPattern: openMgr))
            }
            return .failure(HIDError(code: openMgr, message: message))
        }
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }

        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty else {
            return .failure(HIDError(code: kIOReturnNotFound, message: String(format: "Không tìm thấy interface đèn phím ITE (%04X:%04X · 0x%04X:0x%02X).", Self.targetVendorID, productID, usagePage, usage)))
        }

        // Strict post-match safety guard: NEVER touch UsagePage 1 / Usage 6.
        guard let target = devices.first(where: { dev in
            let vid = (IOHIDDeviceGetProperty(dev, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let pid = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
            let page = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue ?? 0
            let devUsage = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
            return vid == Self.targetVendorID &&
                pid == productID &&
                page >= 0xFF00 &&
                page == usagePage &&
                devUsage == usage
        }) else {
            return .failure(HIDError(code: kIOReturnNotFound, message: "Thiết bị HID không khớp chặt chẽ vendor interface đèn phím."))
        }

        let openDev = IOHIDDeviceOpen(target, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openDev == kIOReturnSuccess else {
            let message: String
            if openDev == kIOReturnNotPermitted {
                message = "Bị từ chối quyền mở đèn phím ITE. Hãy bật Input Monitoring cho LegionToolkit."
            } else if openDev == kIOReturnExclusiveAccess {
                message = "Ứng dụng khác đang giữ quyền độc quyền đèn phím ITE."
            } else {
                message = String(format: "Không thể mở thiết bị đèn phím ITE (0x%08x).", UInt32(bitPattern: openDev))
            }
            return .failure(HIDError(code: openDev, message: message))
        }
        defer { IOHIDDeviceClose(target, IOOptionBits(kIOHIDOptionsTypeNone)) }

        return .success(body(target))
    }

    private func readFeatureReport(from device: IOHIDDevice, reportID: Int, reportLength: Int) -> Result<[UInt8], ReportReadError> {
        var buffer = [UInt8](repeating: 0, count: reportLength)
        buffer[0] = UInt8(reportID)
        var length: CFIndex = reportLength
        let rc = buffer.withUnsafeMutableBufferPointer { ptr -> IOReturn in
            guard let base = ptr.baseAddress else { return kIOReturnNoMemory }
            return IOHIDDeviceGetReport(
                device,
                kIOHIDReportTypeFeature,
                CFIndex(reportID),
                base,
                &length
            )
        }
        guard rc == kIOReturnSuccess else {
            return .failure(ReportReadError(code: rc))
        }
        let validCount = max(0, min(length, buffer.count))
        return .success(Array(buffer.prefix(validCount)))
    }

    private func sendRGBReport(to device: IOHIDDevice, mode: KeyboardBacklightMode, brightness: Int, zones: [RGBColorValue]) -> IOReturn {
        // Matches official LenovoLegionToolkit LENOVO_RGB_KEYBOARD_STATE (33-byte Report ID 0xCC):
        // [0..1]=0xCC,0x16, [2]=effect (0=Off,1=Static,3=Breath,4=Wave,6=Smooth), [3]=speed (0 for Static, 1..4 otherwise),
        // [4]=brightness (0=off,1=low,2=high), [5..16]=4 RGB zones (R,G,B each), [17]=padding(0), [18]=WaveLTR, [19]=WaveRTL
        var packet = [UInt8](repeating: 0, count: Self.rgbFeatureReportLength)
        packet[0] = UInt8(Self.rgbFeatureReportID)
        packet[1] = 0x16
        if brightness <= 0 || mode == .off {
            packet[2] = 0x00
            packet[3] = 0x00
            packet[4] = 0x00
        } else {
            switch mode {
            case .off:
                packet[2] = 0x00
                packet[3] = 0x00
            case .staticColor:
                packet[2] = 0x01
                packet[3] = 0x00
            case .breathing:
                packet[2] = 0x03
                packet[3] = 0x02
            case .wave:
                packet[2] = 0x04
                packet[3] = 0x02
                packet[18] = 0x01 // WaveLTR
            case .smooth:
                packet[2] = 0x06
                packet[3] = 0x02
            }
            packet[4] = UInt8(min(2, max(1, brightness)))
            if mode == .staticColor || mode == .breathing {
                for idx in 0..<4 {
                    let color = zones[idx]
                    packet[5 + idx * 3] = color.r
                    packet[6 + idx * 3] = color.g
                    packet[7 + idx * 3] = color.b
                }
            } else {
                for idx in 5..<17 {
                    packet[idx] = 0xFF
                }
            }
        }
        return packet.withUnsafeBufferPointer { ptr -> IOReturn in
            guard let base = ptr.baseAddress else { return kIOReturnNoMemory }
            return IOHIDDeviceSetReport(
                device,
                kIOHIDReportTypeFeature,
                CFIndex(Self.rgbFeatureReportID),
                base,
                packet.count
            )
        }
    }

    public func probeState() -> KeyboardBacklightState {
        let meta = inspectRegistryMetadata()

        lock.lock()
        var state = lastState
        lock.unlock()

        state.deviceDetected = meta.detected
        state.productName = meta.product
        state.maxFeatureReportSize = meta.maxFeatureSize
        state.vendorID = Self.targetVendorID
        state.productID = meta.productID
        state.usagePage = meta.usagePage
        state.usage = meta.usage

        guard meta.detected else {
            state.canOpenHID = false
            state.permissionDenied = false
            state.statusMessage = "Không phát hiện bộ điều khiển đèn phím ITE Legion (VID 048D)."
            state.lastError = nil
            saveState(state)
            return state
        }

        let isRGB = Self.isFourZoneRGB(productID: meta.productID, maxFeatureSize: meta.maxFeatureSize)
        state.isWhiteOnlyFallback = !isRGB
        let probeID = isRGB ? Self.rgbFeatureReportID : Self.fallbackFeatureReportID
        let probeLen = isRGB ? Self.rgbFeatureReportLength : Self.fallbackFeatureReportLength

        let probeResult = withVendorHIDDevice(productID: meta.productID, usagePage: meta.usagePage, usage: meta.usage) { device -> Result<[UInt8], ReportReadError> in
            readFeatureReport(from: device, reportID: probeID, reportLength: probeLen)
        }

        switch probeResult {
        case .failure(let err):
            state.canOpenHID = false
            state.permissionDenied = (err.code == kIOReturnNotPermitted)
            state.statusMessage = err.message
            state.lastError = err.message
        case .success(let reportResult):
            state.canOpenHID = true
            state.permissionDenied = false
            switch reportResult {
            case .success(let bytes):
                let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
                state.rawReportHex = hex
                state.lastError = nil
                state.statusMessage = isRGB
                    ? String(format: "Đã kết nối ITE 4-Zone RGB (%04X:%04X · Report 0xCC 33 byte).", Self.targetVendorID, meta.productID)
                    : String(format: "Phát hiện %@ (%04X:%04X · Report 0x5A 17 byte — không có 0xCC 4-Zone RGB). Dùng điều khiển đèn trắng qua IdeaVPC / Fn+Space.", meta.product, Self.targetVendorID, meta.productID)
            case .failure(let err):
                state.rawReportHex = nil
                state.lastError = nil
                // On 048D:C975, Report 0xCC is typically write-only (LLT only calls SetFeature, never GetFeature).
                if isRGB {
                    state.statusMessage = String(format: "Đã kết nối ITE 4-Zone RGB (%04X:%04X · Report 0xCC 33 byte).", Self.targetVendorID, meta.productID)
                } else {
                    state.statusMessage = String(format: "Đã mở ITE (%04X:%04X) nhưng đọc report 0x%02X trả về 0x%08x.", Self.targetVendorID, meta.productID, probeID, UInt32(bitPattern: err.code))
                }
            }
        }

        saveState(state)
        return state
    }

    public func setBrightness(_ level: Int) -> (ControlActionResult, KeyboardBacklightState) {
        let clamped = min(2, max(0, level))
        lock.lock()
        let current = lastState
        lock.unlock()
        return apply(mode: clamped == 0 ? .off : current.mode == .off ? .staticColor : current.mode,
                     zones: current.zones,
                     brightness: clamped)
    }

    public func apply(
        mode: KeyboardBacklightMode,
        zones: [RGBColorValue]?,
        brightness: Int?
    ) -> (ControlActionResult, KeyboardBacklightState) {
        lock.lock()
        var state = lastState
        lock.unlock()

        let nextZones: [RGBColorValue]
        if let zones, zones.count == 4 {
            nextZones = zones
        } else {
            nextZones = state.zones
        }
        let nextBrightness = min(2, max(0, brightness ?? state.brightness))
        let effectiveMode: KeyboardBacklightMode = nextBrightness == 0 ? .off : mode

        guard Self.isFourZoneRGB(productID: state.productID, maxFeatureSize: state.maxFeatureReportSize) else {
            state.isWhiteOnlyFallback = true
            let msg = "Thiết bị này không có giao diện 4-Zone RGB 0xCC (33 byte). Hãy dùng điều khiển đèn trắng qua IdeaVPC / Fn+Space."
            state.statusMessage = msg
            state.lastError = msg
            saveState(state)
            return (ControlActionResult(success: false, property: "KeyboardBacklight", message: msg), state)
        }

        let writeResult = withVendorHIDDevice(productID: state.productID, usagePage: state.usagePage, usage: state.usage) { device -> IOReturn in
            sendRGBReport(to: device, mode: effectiveMode, brightness: nextBrightness, zones: nextZones)
        }

        switch writeResult {
        case .failure(let err):
            state.canOpenHID = false
            state.permissionDenied = (err.code == kIOReturnNotPermitted)
            state.statusMessage = err.message
            state.lastError = err.message
            saveState(state)
            return (ControlActionResult(success: false, property: "KeyboardBacklight", message: err.message), state)

        case .success(let rc):
            state.canOpenHID = true
            state.permissionDenied = false
            if rc == kIOReturnSuccess {
                state.mode = effectiveMode
                state.brightness = nextBrightness
                state.zones = nextZones
                state.lastError = nil
                state.statusMessage = "Đã gửi lệnh 4-Zone RGB (0xCC) tới ITE."
                saveState(state)
                return (
                    ControlActionResult(
                        success: true,
                        property: "KeyboardBacklight",
                        message: "Đã cập nhật đèn bàn phím RGB (\(effectiveMode.displayNameVI), mức \(nextBrightness))."
                    ),
                    state
                )
            } else {
                let msg = String(format: "ITE từ chối lệnh RGB 0xCC (0x%08x).", UInt32(bitPattern: rc))
                state.statusMessage = msg
                state.lastError = msg
                saveState(state)
                return (ControlActionResult(success: false, property: "KeyboardBacklight", message: msg), state)
            }
        }
    }

    public func openInputMonitoringSettings() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    private func saveState(_ state: KeyboardBacklightState) {
        lock.lock()
        lastState = state
        lock.unlock()
    }
}
