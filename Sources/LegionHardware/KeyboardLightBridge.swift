import AppKit
import Foundation
import IOKit
import IOKit.hid

/// Safely accesses Lenovo Legion ITE vendor-defined HID feature report interfaces
/// (`VID 0x048D`, multi-gen Legion PIDs, vendor usage page `>= 0xFF00`, preferring `0xFF89 / 0x10`, Report ID `0x5A`, 17 bytes).
///
/// SAFETY INVARIANT:
/// - Strictly filters `PrimaryUsagePage >= 0xFF00` (vendor-defined pages only).
/// - Always opens with `kIOHIDOptionsTypeNone` (0, non-exclusive).
/// - NEVER opens or seizes `UsagePage 1 / Usage 6` (built-in keyboard input).
public final class KeyboardLightBridge: @unchecked Sendable {
    public static let targetVendorID = 0x048D
    public static let supportedProductIDs: Set<Int> = [
        0xC102, 0xC955, 0xC963, 0xC965, 0xC975, 0xC985, 0xC995
    ]
    public static let preferredUsagePage = 0xFF89
    public static let preferredUsage = 0x10
    public static let featureReportID: Int = 0x5A
    public static let featureReportLength: Int = 17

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

        var fallback: (Bool, String, Int, Int, Int, Int)?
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
            let maxFeature = (props[kIOHIDMaxFeatureReportSizeKey] as? NSNumber)?.intValue ?? Self.featureReportLength
            if page == Self.preferredUsagePage && usage == Self.preferredUsage {
                return (true, product, pid, page, usage, maxFeature)
            }
            if fallback == nil {
                fallback = (true, product, pid, page, usage, maxFeature)
            }
        }
        return fallback ?? (false, "ITE RGB Keyboard", 0, Self.preferredUsagePage, Self.preferredUsage, 17)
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

    private func readFeatureReport(from device: IOHIDDevice) -> Result<[UInt8], ReportReadError> {
        var buffer = [UInt8](repeating: 0, count: Self.featureReportLength)
        buffer[0] = UInt8(Self.featureReportID)
        var length: CFIndex = Self.featureReportLength
        let rc = buffer.withUnsafeMutableBufferPointer { ptr -> IOReturn in
            guard let base = ptr.baseAddress else { return kIOReturnNoMemory }
            return IOHIDDeviceGetReport(
                device,
                kIOHIDReportTypeFeature,
                CFIndex(Self.featureReportID),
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

    private func sendFeatureReport(to device: IOHIDDevice, payload: [UInt8]) -> IOReturn {
        var packet = [UInt8](repeating: 0, count: Self.featureReportLength)
        packet[0] = UInt8(Self.featureReportID)
        let copyCount = min(payload.count, Self.featureReportLength - 1)
        for i in 0..<copyCount {
            packet[i + 1] = payload[i]
        }
        return packet.withUnsafeBufferPointer { ptr -> IOReturn in
            guard let base = ptr.baseAddress else { return kIOReturnNoMemory }
            return IOHIDDeviceSetReport(
                device,
                kIOHIDReportTypeFeature,
                CFIndex(Self.featureReportID),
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

        let probeResult = withVendorHIDDevice(productID: meta.productID, usagePage: meta.usagePage, usage: meta.usage) { device -> Result<[UInt8], ReportReadError> in
            readFeatureReport(from: device)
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
                // Firmware exposing only a 17-byte 0x5A feature report (without 0xCC 33-byte RGB descriptor)
                // typically indicates either white-only backlight or a restricted EC fallback state.
                state.isWhiteOnlyFallback = (meta.maxFeatureSize <= Self.featureReportLength)
                state.statusMessage = state.isWhiteOnlyFallback
                    ? "Đã kết nối ITE 8910 (Report 0x5A · 17 byte). Hỗ trợ thử nghiệm độ sáng/màu cơ bản."
                    : "Đã kết nối ITE 8910 RGB."
            case .failure(let err):
                state.rawReportHex = nil
                state.isWhiteOnlyFallback = true
                state.statusMessage = String(format: "Đã mở ITE 8910 nhưng đọc report 0x5A trả về 0x%08x (bàn phím có thể chỉ hỗ trợ đèn trắng hoặc cần Fn+Space).", UInt32(bitPattern: err.code))
                state.lastError = nil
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

        // Build 16-byte payload for ITE 8910 Report ID 0x5A (byte 0 = 0x5A added by sendFeatureReport):
        // Byte 1: command (0xC4 = set lighting effect on Legion ITE 8910 0x5A interface)
        // Byte 2: effect mode (0=off, 1=static, 2=breathing, 3=wave, 4=smooth)
        // Byte 3: brightness (0..2)
        // Bytes 4..15: 4 RGB zones (R, G, B each)
        var payload = [UInt8](repeating: 0, count: 16)
        payload[0] = 0xC4
        payload[1] = UInt8(effectiveMode.rawValue)
        payload[2] = UInt8(nextBrightness)
        for idx in 0..<4 {
            let color = nextZones[idx]
            payload[3 + idx * 3] = color.r
            payload[4 + idx * 3] = color.g
            payload[5 + idx * 3] = color.b
        }

        let writeResult = withVendorHIDDevice(productID: state.productID, usagePage: state.usagePage, usage: state.usage) { device -> IOReturn in
            sendFeatureReport(to: device, payload: payload)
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
                state.statusMessage = "Đã gửi lệnh report 0x5A tới ITE 8910."
                saveState(state)
                return (
                    ControlActionResult(
                        success: true,
                        property: "KeyboardBacklight",
                        message: "Đã cập nhật đèn bàn phím (\(effectiveMode.displayNameVI), mức \(nextBrightness))."
                    ),
                    state
                )
            } else {
                state.isWhiteOnlyFallback = true
                let msg = String(format: "ITE 8910 từ chối lệnh RGB 0x5A (0x%08x). Máy có thể là bản đèn trắng hoặc đang ở fallback mode — hãy dùng phím cứng Fn+Space.", UInt32(bitPattern: rc))
                state.statusMessage = msg
                state.lastError = msg
                saveState(state)
                return (ControlActionResult(success: false, property: "KeyboardBacklight", message: msg), state)
            }
        }
    }

    public func openInputMonitoringSettings() {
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
