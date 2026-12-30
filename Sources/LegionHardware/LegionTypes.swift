import Foundation

// MARK: - Power & Thermal Modes (ReYogaSMC IdeaVPC)

public enum SmartFanMode: Int, CaseIterable, Identifiable, Codable, Sendable {
    case quiet = 1
    case balanced = 2
    case performance = 3
    case custom = 255

    public var id: Int { rawValue }

    public var displayNameVI: String {
        switch self {
        case .quiet: return "Yên tĩnh"
        case .balanced: return "Cân bằng"
        case .performance: return "Hiệu năng"
        case .custom: return "Tùy chỉnh"
        }
    }

    public var englishName: String {
        switch self {
        case .quiet: return "Quiet"
        case .balanced: return "Balanced"
        case .performance: return "Performance"
        case .custom: return "Custom"
        }
    }
}

public enum AlwaysOnUSBState: Int, CaseIterable, Identifiable, Codable, Sendable {
    case off = 0
    case alwaysOn = 1
    case alwaysOnBattery = 2

    public var id: Int { rawValue }

    public var displayNameVI: String {
        switch self {
        case .off: return "Tắt"
        case .alwaysOn: return "Bật (Cắm sạc)"
        case .alwaysOnBattery: return "Bật (Cả khi dùng pin)"
        }
    }
}

public struct PowerLimitRange: Equatable, Codable, Sendable {
    public let min: Int
    public let max: Int
    public let step: Int

    public init(min: Int, max: Int, step: Int) {
        self.min = min
        self.max = max
        self.step = Swift.max(1, step)
    }

    public func clamped(_ watts: Int) -> Int {
        let bounded = Swift.min(max, Swift.max(min, watts))
        let offset = (bounded - min) / step
        return min + offset * step
    }
}

public struct PowerLimitState: Equatable, Sendable {
    public var sustainedWatts: Int?
    public var boostWatts: Int?
    public var sustainedRange: PowerLimitRange
    public var boostRange: PowerLimitRange
    public var isModified: Bool
    public var extendedValues: [String: Int]
    public var extendedRanges: [String: PowerLimitRange]

    public init(
        sustainedWatts: Int? = nil,
        boostWatts: Int? = nil,
        sustainedRange: PowerLimitRange = PowerLimitRange(min: 15, max: 85, step: 1),
        boostRange: PowerLimitRange = PowerLimitRange(min: 30, max: 95, step: 1),
        isModified: Bool = false,
        extendedValues: [String: Int] = [:],
        extendedRanges: [String: PowerLimitRange] = [:]
    ) {
        self.sustainedWatts = sustainedWatts
        self.boostWatts = boostWatts
        self.sustainedRange = sustainedRange
        self.boostRange = boostRange
        self.isModified = isModified
        self.extendedValues = extendedValues
        self.extendedRanges = extendedRanges
    }
}

public struct CustomPowerProfile: Codable, Equatable, Sendable {
    public var sustainedWatts: Int?
    public var boostWatts: Int?
    public var extendedValues: [String: Int]
    public var fanFullSpeed: Bool
    public var fanCurve: [Int]

    public static let defaultFanCurve: [Int] = [1, 2, 2, 3, 4, 5, 6, 7, 8, 9]
    public static let quietFanCurve: [Int] = [0, 0, 1, 1, 2, 3, 4, 5, 6, 8]
    public static let coolFanCurve: [Int] = [3, 4, 5, 6, 7, 8, 9, 10, 10, 10]
    public static let minFanFloor: [Int] = [0, 0, 0, 0, 0, 0, 0, 1, 3, 5]

    public init(
        sustainedWatts: Int? = nil,
        boostWatts: Int? = nil,
        extendedValues: [String: Int] = [:],
        fanFullSpeed: Bool = false,
        fanCurve: [Int] = CustomPowerProfile.defaultFanCurve
    ) {
        self.sustainedWatts = sustainedWatts
        self.boostWatts = boostWatts
        self.extendedValues = extendedValues
        self.fanFullSpeed = fanFullSpeed
        self.fanCurve = CustomPowerProfile.sanitizeCurve(fanCurve)
    }

    public static func sanitizeCurve(_ raw: [Int]) -> [Int] {
        var out = raw.count == 10 ? raw : defaultFanCurve
        var prev = 0
        for i in 0..<10 {
            let clamped = Swift.min(10, Swift.max(minFanFloor[i], out[i]))
            out[i] = Swift.max(prev, clamped)
            prev = out[i]
        }
        return out
    }
}

// MARK: - AMDZenPM Live State & Independent macOS Custom Profiles

public struct ZenPMSnapshot: Equatable, Sendable {
    public var connected: Bool
    public var helperAvailable: Bool
    public var boostEnabled: Bool?
    public var epp: Int
    public var governor: String
    public var avgFreqMHz: Int?
    public var maxFreqMHz: Int?
    public var packagePowerWatts: Double?
    public var coresPowerWatts: Double?
    public var tdieC: Double?
    public var limitFast: Int?
    public var limitSlow: Int?
    public var cppcLowest: Int?
    public var cppcNominal: Int?
    public var cppcHighest: Int?
    public var maxBoostFreqMHz: Int?

    public init(
        connected: Bool = false,
        helperAvailable: Bool = false,
        boostEnabled: Bool? = nil,
        epp: Int = 128,
        governor: String = "auto",
        avgFreqMHz: Int? = nil,
        maxFreqMHz: Int? = nil,
        packagePowerWatts: Double? = nil,
        coresPowerWatts: Double? = nil,
        tdieC: Double? = nil,
        limitFast: Int? = nil,
        limitSlow: Int? = nil,
        cppcLowest: Int? = nil,
        cppcNominal: Int? = nil,
        cppcHighest: Int? = nil,
        maxBoostFreqMHz: Int? = nil
    ) {
        self.connected = connected
        self.helperAvailable = helperAvailable
        self.boostEnabled = boostEnabled
        self.epp = epp
        self.governor = governor
        self.avgFreqMHz = avgFreqMHz
        self.maxFreqMHz = maxFreqMHz
        self.packagePowerWatts = packagePowerWatts
        self.coresPowerWatts = coresPowerWatts
        self.tdieC = tdieC
        self.limitFast = limitFast
        self.limitSlow = limitSlow
        self.cppcLowest = cppcLowest
        self.cppcNominal = cppcNominal
        self.cppcHighest = cppcHighest
        self.maxBoostFreqMHz = maxBoostFreqMHz
    }
}

public struct NamedCustomProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var note: String
    public var isBuiltIn: Bool
    public var sustainedWatts: Int
    public var boostWatts: Int
    public var extendedValues: [String: Int]
    public var fanFullSpeed: Bool
    public var fanCurve: [Int]
    public var cpuBoostEnabled: Bool
    public var cpuEPP: Int
    public var targetRefreshRate: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "slider.horizontal.3",
        note: String = "",
        isBuiltIn: Bool = false,
        sustainedWatts: Int = 30,
        boostWatts: Int = 45,
        extendedValues: [String: Int] = [:],
        fanFullSpeed: Bool = false,
        fanCurve: [Int] = CustomPowerProfile.defaultFanCurve,
        cpuBoostEnabled: Bool = true,
        cpuEPP: Int = 192,
        targetRefreshRate: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.note = note
        self.isBuiltIn = isBuiltIn
        self.sustainedWatts = sustainedWatts
        self.boostWatts = boostWatts
        self.extendedValues = extendedValues
        self.fanFullSpeed = fanFullSpeed
        self.fanCurve = CustomPowerProfile.sanitizeCurve(fanCurve)
        self.cpuBoostEnabled = cpuBoostEnabled
        self.cpuEPP = Swift.min(255, Swift.max(0, cpuEPP))
        self.targetRefreshRate = targetRefreshRate
    }

    public var summaryLabel: String {
        let boostTxt = cpuBoostEnabled ? "Boost Bật" : "Boost Tắt"
        var parts = ["\(sustainedWatts)/\(boostWatts)W", boostTxt, "EPP \(cpuEPP)"]
        if let hz = targetRefreshRate {
            parts.append("\(hz)Hz")
        }
        return parts.joined(separator: " · ")
    }

    public static let superCoolID = UUID(uuidString: "A1000001-0000-4000-8000-000000000001")!
    public static let dailyMacID  = UUID(uuidString: "A1000001-0000-4000-8000-000000000002")!
    public static let codeBuildID = UUID(uuidString: "A1000001-0000-4000-8000-000000000003")!
    public static let maxMacID    = UUID(uuidString: "A1000001-0000-4000-8000-000000000004")!

    public static let builtInPresets: [NamedCustomProfile] = [
        NamedCustomProfile(
            id: superCoolID,
            name: "Siêu Mát · Văn phòng",
            icon: "snowflake",
            note: "Tắt Turbo Boost, hạ TDP 20/30W, EPP 220 & đẩy quạt sớm — cực mát khi lướt web, nghe nhạc.",
            isBuiltIn: true,
            sustainedWatts: 20,
            boostWatts: 30,
            extendedValues: [
                "CPUPeakPower": 35,
                "CPUCrossLoadPower": 25,
                "CPUTempLimit": 85,
                "GPUcTGPPower": 0,
                "GPUTempLimit": 76
            ],
            fanFullSpeed: false,
            fanCurve: [2, 3, 4, 5, 6, 7, 8, 9, 10, 10],
            cpuBoostEnabled: false,
            cpuEPP: 220,
            targetRefreshRate: nil
        ),
        NamedCustomProfile(
            id: dailyMacID,
            name: "Mac Hàng Ngày",
            icon: "laptopcomputer",
            note: "Giữ Boost nhẹ với EPP 192, TDP 30/45W, giới hạn nhiệt 85°C — mát hơn nhiều so với mặc định Windows.",
            isBuiltIn: true,
            sustainedWatts: 30,
            boostWatts: 45,
            extendedValues: [
                "CPUPeakPower": 50,
                "CPUCrossLoadPower": 35,
                "CPUTempLimit": 85,
                "GPUcTGPPower": 15,
                "GPUTempLimit": 80
            ],
            fanFullSpeed: false,
            fanCurve: [2, 3, 3, 4, 5, 6, 7, 8, 9, 10],
            cpuBoostEnabled: true,
            cpuEPP: 192,
            targetRefreshRate: nil
        ),
        NamedCustomProfile(
            id: codeBuildID,
            name: "Code & Build",
            icon: "hammer.fill",
            note: "Cân bằng hiệu năng biên dịch & nhiệt độ với TDP 45/65W, EPP 128, quạt chủ động.",
            isBuiltIn: true,
            sustainedWatts: 45,
            boostWatts: 65,
            extendedValues: [
                "CPUPeakPower": 70,
                "CPUCrossLoadPower": 45,
                "CPUTempLimit": 88,
                "GPUcTGPPower": 25,
                "GPUTempLimit": 82
            ],
            fanFullSpeed: false,
            fanCurve: [3, 4, 5, 6, 7, 8, 9, 10, 10, 10],
            cpuBoostEnabled: true,
            cpuEPP: 128,
            targetRefreshRate: nil
        ),
        NamedCustomProfile(
            id: maxMacID,
            name: "Max Hiệu Năng (Mac)",
            icon: "flame.fill",
            note: "Mở hiệu năng tối đa cho tác vụ nặng/render trên macOS (vẫn giữ độc lập với profile Windows).",
            isBuiltIn: true,
            sustainedWatts: 65,
            boostWatts: 85,
            extendedValues: [
                "CPUPeakPower": 90,
                "CPUCrossLoadPower": 55,
                "CPUTempLimit": 92,
                "GPUcTGPPower": 35,
                "GPUTempLimit": 85
            ],
            fanFullSpeed: false,
            fanCurve: [3, 4, 5, 6, 7, 8, 9, 10, 10, 10],
            cpuBoostEnabled: true,
            cpuEPP: 32,
            targetRefreshRate: nil
        )
    ]
}

public struct FeatureCapability: Equatable, Sendable {
    public let available: Bool
    public let backend: String
    public let reason: String

    public init(available: Bool, backend: String = "", reason: String = "") {
        self.available = available
        self.backend = backend
        self.reason = reason
    }
}

public struct IdeaVPCSnapshot: Equatable, Sendable {
    public var connected: Bool
    public var driverVersion: String
    public var protocolVersion: Int
    public var telemetrySource: String
    public var hardwareProfile: String
    public var cpuTempC: Int?
    public var gpuTempC: Int?
    public var fan1RPM: Int?
    public var fan2RPM: Int?
    public var smartFanMode: SmartFanMode?
    public var customModeSupported: Bool
    public var fanFullSpeed: Bool
    public var customFanCurve: [Int]
    public var conservationMode: Bool
    public var rapidChargeMode: Bool
    public var alwaysOnUSBState: AlwaysOnUSBState
    public var fnLockMode: Bool
    public var displayOverDrive: Bool
    public var winKeyLock: Bool
    public var touchpadLock: Bool
    public var kbdBacklightLevel: Int?
    public var powerLimits: PowerLimitState
    public var features: [String: FeatureCapability]
    public var lastError: String?

    public init(
        connected: Bool = false,
        driverVersion: String = "",
        protocolVersion: Int = 0,
        telemetrySource: String = "",
        hardwareProfile: String = "Lenovo Legion",
        cpuTempC: Int? = nil,
        gpuTempC: Int? = nil,
        fan1RPM: Int? = nil,
        fan2RPM: Int? = nil,
        smartFanMode: SmartFanMode? = nil,
        customModeSupported: Bool = false,
        fanFullSpeed: Bool = false,
        customFanCurve: [Int] = CustomPowerProfile.defaultFanCurve,
        conservationMode: Bool = false,
        rapidChargeMode: Bool = false,
        alwaysOnUSBState: AlwaysOnUSBState = .off,
        fnLockMode: Bool = false,
        displayOverDrive: Bool = false,
        winKeyLock: Bool = false,
        touchpadLock: Bool = false,
        kbdBacklightLevel: Int? = nil,
        powerLimits: PowerLimitState = PowerLimitState(),
        features: [String: FeatureCapability] = [:],
        lastError: String? = nil
    ) {
        self.connected = connected
        self.driverVersion = driverVersion
        self.protocolVersion = protocolVersion
        self.telemetrySource = telemetrySource
        self.hardwareProfile = hardwareProfile
        self.cpuTempC = cpuTempC
        self.gpuTempC = gpuTempC
        self.fan1RPM = fan1RPM
        self.fan2RPM = fan2RPM
        self.smartFanMode = smartFanMode
        self.customModeSupported = customModeSupported
        self.fanFullSpeed = fanFullSpeed
        self.customFanCurve = customFanCurve
        self.conservationMode = conservationMode
        self.rapidChargeMode = rapidChargeMode
        self.alwaysOnUSBState = alwaysOnUSBState
        self.fnLockMode = fnLockMode
        self.displayOverDrive = displayOverDrive
        self.winKeyLock = winKeyLock
        self.touchpadLock = touchpadLock
        self.kbdBacklightLevel = kbdBacklightLevel
        self.powerLimits = powerLimits
        self.features = features
        self.lastError = lastError
    }

    public func isAvailable(_ featureKey: String) -> Bool {
        features[featureKey]?.available ?? false
    }
}

public struct ControlActionResult: Equatable, Sendable {
    public let success: Bool
    public let property: String
    public let message: String

    public init(success: Bool, property: String, message: String) {
        self.success = success
        self.property = property
        self.message = message
    }
}

// MARK: - Display & HiDPI (SkyLight + ColorSync Dimmer)

public struct DisplayModeInfo: Identifiable, Equatable, Sendable {
    public var id: Int { modeNumber }
    public let modeNumber: Int
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let refreshRate: Int
    public let depth: Int
    public let density: Float
    public let isHiDPI: Bool
    public let flags: UInt32
    public let ioFlags: UInt32
    public let ioModeID: UInt32

    public init(
        modeNumber: Int,
        width: Int,
        height: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        refreshRate: Int,
        depth: Int,
        density: Float,
        isHiDPI: Bool,
        flags: UInt32,
        ioFlags: UInt32,
        ioModeID: UInt32
    ) {
        self.modeNumber = modeNumber
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.refreshRate = refreshRate
        self.depth = depth
        self.density = density
        self.isHiDPI = isHiDPI
        self.flags = flags
        self.ioFlags = ioFlags
        self.ioModeID = ioModeID
    }

    public var resolutionLabel: String {
        "\(width)×\(height)"
    }

    public var displayBadge: String {
        isHiDPI ? "\(width)×\(height) HiDPI" : "\(width)×\(height) Gốc"
    }

    public var hasDeferredFlag: Bool {
        (flags & 0x8000_0000) != 0
    }
}

public struct DisplayPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let isHiDPI: Bool
    public let label: String
    public let availableHz: [Int]

    public init(
        width: Int,
        height: Int,
        isHiDPI: Bool,
        label: String? = nil,
        availableHz: [Int] = []
    ) {
        self.id = "\(width)x\(height)-\(isHiDPI ? "hidpi" : "lodpi")"
        self.width = width
        self.height = height
        self.isHiDPI = isHiDPI
        self.label = label ?? (isHiDPI ? "\(width)×\(height) HiDPI" : "\(width)×\(height) Gốc")
        self.availableHz = availableHz
    }

    public static let standardLegionPresets: [DisplayPreset] = [
        DisplayPreset(width: 1440, height: 810, isHiDPI: true),
        DisplayPreset(width: 1600, height: 900, isHiDPI: true),
        DisplayPreset(width: 1706, height: 960, isHiDPI: true),
        DisplayPreset(width: 1728, height: 972, isHiDPI: true),
        DisplayPreset(width: 2560, height: 1440, isHiDPI: false, label: "2560×1440 Gốc")
    ]
}

public struct DisplaySnapshot: Equatable, Sendable {
    public var displayID: UInt32
    public var currentMode: DisplayModeInfo?
    public var availableModes: [DisplayModeInfo]
    public var presets: [DisplayPreset]
    public var availableRefreshRates: [Int]
    public var softwareBrightness: Double // 0.25 .. 1.0
    public var hasDeferredHiDPIFlags: Bool
    public var lastError: String?

    public init(
        displayID: UInt32 = 0,
        currentMode: DisplayModeInfo? = nil,
        availableModes: [DisplayModeInfo] = [],
        presets: [DisplayPreset] = [],
        availableRefreshRates: [Int] = [],
        softwareBrightness: Double = 1.0,
        hasDeferredHiDPIFlags: Bool = false,
        lastError: String? = nil
    ) {
        self.displayID = displayID
        self.currentMode = currentMode
        self.availableModes = availableModes
        self.presets = presets
        self.availableRefreshRates = availableRefreshRates
        self.softwareBrightness = softwareBrightness
        self.hasDeferredHiDPIFlags = hasDeferredHiDPIFlags
        self.lastError = lastError
    }
}

// MARK: - Keyboard Backlight (ITE Device 8910 / 048D:C102)

public struct RGBColorValue: Equatable, Codable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    public static let white = RGBColorValue(r: 255, g: 255, b: 255)
    public static let legionBlue = RGBColorValue(r: 0, g: 162, b: 255)
    public static let legionRed = RGBColorValue(r: 255, g: 45, b: 85)
    public static let cyan = RGBColorValue(r: 0, g: 229, b: 255)
}

public enum KeyboardBacklightMode: Int, CaseIterable, Identifiable, Codable, Sendable {
    case off = 0
    case staticColor = 1
    case breathing = 2
    case wave = 3
    case smooth = 4

    public var id: Int { rawValue }

    public var displayNameVI: String {
        switch self {
        case .off: return "Tắt"
        case .staticColor: return "Tĩnh"
        case .breathing: return "Nhịp thở"
        case .wave: return "Sóng màu"
        case .smooth: return "Chuyển mượt"
        }
    }
}

public struct KeyboardBacklightState: Equatable, Sendable {
    public var deviceDetected: Bool
    public var canOpenHID: Bool
    public var permissionDenied: Bool
    public var isWhiteOnlyFallback: Bool
    public var productName: String
    public var vendorID: Int
    public var productID: Int
    public var usagePage: Int
    public var usage: Int
    public var maxFeatureReportSize: Int
    public var brightness: Int // 0 (off), 1 (low), 2 (high)
    public var mode: KeyboardBacklightMode
    public var zones: [RGBColorValue] // 4 zones
    public var rawReportHex: String?
    public var statusMessage: String
    public var lastError: String?

    public init(
        deviceDetected: Bool = false,
        canOpenHID: Bool = false,
        permissionDenied: Bool = false,
        isWhiteOnlyFallback: Bool = false,
        productName: String = "ITE RGB Keyboard",
        vendorID: Int = 0x048D,
        productID: Int = 0,
        usagePage: Int = 0xFF89,
        usage: Int = 0x10,
        maxFeatureReportSize: Int = 17,
        brightness: Int = 1,
        mode: KeyboardBacklightMode = .staticColor,
        zones: [RGBColorValue] = [.legionBlue, .legionBlue, .legionBlue, .legionBlue],
        rawReportHex: String? = nil,
        statusMessage: String = "Chưa kiểm tra thiết bị",
        lastError: String? = nil
    ) {
        self.deviceDetected = deviceDetected
        self.canOpenHID = canOpenHID
        self.permissionDenied = permissionDenied
        self.isWhiteOnlyFallback = isWhiteOnlyFallback
        self.productName = productName
        self.vendorID = vendorID
        self.productID = productID
        self.usagePage = usagePage
        self.usage = usage
        self.maxFeatureReportSize = maxFeatureReportSize
        self.brightness = brightness
        self.mode = mode
        self.zones = zones.count == 4 ? zones : Array(repeating: .white, count: 4)
        self.rawReportHex = rawReportHex
        self.statusMessage = statusMessage
        self.lastError = lastError
    }
}

// MARK: - Battery, GPU, LaunchAgents & Power Automation

public struct BatterySnapshot: Equatable, Sendable {
    public var percent: Int
    public var currentCapacityMah: Int
    public var maxCapacityMah: Int
    public var designCapacityMah: Int
    public var cycleCount: Int
    public var voltageMV: Int
    public var instantAmperageMA: Int
    public var watts: Double
    public var temperatureC: Double
    public var externalConnected: Bool
    public var isCharging: Bool
    public var fullyCharged: Bool
    public var adapterWatts: Int?

    public init(
        percent: Int = 0,
        currentCapacityMah: Int = 0,
        maxCapacityMah: Int = 0,
        designCapacityMah: Int = 0,
        cycleCount: Int = 0,
        voltageMV: Int = 0,
        instantAmperageMA: Int = 0,
        watts: Double = 0,
        temperatureC: Double = 0,
        externalConnected: Bool = false,
        isCharging: Bool = false,
        fullyCharged: Bool = false,
        adapterWatts: Int? = nil
    ) {
        self.percent = percent
        self.currentCapacityMah = currentCapacityMah
        self.maxCapacityMah = maxCapacityMah
        self.designCapacityMah = designCapacityMah
        self.cycleCount = cycleCount
        self.voltageMV = voltageMV
        self.instantAmperageMA = instantAmperageMA
        self.watts = watts
        self.temperatureC = temperatureC
        self.externalConnected = externalConnected
        self.isCharging = isCharging
        self.fullyCharged = fullyCharged
        self.adapterWatts = adapterWatts
    }

    public var healthPercent: Double {
        guard designCapacityMah > 0 else { return 0 }
        return min(100.0, (Double(maxCapacityMah) / Double(designCapacityMah)) * 100.0)
    }

    public var stateDescriptionVI: String {
        if !externalConnected {
            return "Đang dùng pin"
        }
        if isCharging {
            return "Đang sạc"
        }
        if fullyCharged {
            return "Đã sạc đầy"
        }
        return "Đang cắm sạc (Giữ pin)"
    }
}

public struct GPUStatus: Equatable, Sendable {
    public var cpuName: String
    public var dgpuName: String
    public var dgpuVendorID: String
    public var dgpuDeviceID: String
    public var vramGB: Int
    public var metalSupport: String
    public var igpuName: String
    public var igpuDriverLoaded: Bool
    public var utilizationPct: Int?
    public var memoryUtilizationPct: Int?
    public var vramUsedMB: Int?
    public var vramTotalMB: Int?
    public var powerWatts: Double?
    public var powerLimitWatts: Double?
    public var coreClockMHz: Int?
    public var memClockMHz: Int?
    public var performanceState: Int?
    public var tempC: Int?
    public var nvdecUtilPct: Int?
    public var nvencUtilPct: Int?

    public init(
        cpuName: String = "CPU",
        dgpuName: String = "Unknown GPU",
        dgpuVendorID: String = "",
        dgpuDeviceID: String = "",
        vramGB: Int = 0,
        metalSupport: String = "Unknown",
        igpuName: String = "",
        igpuDriverLoaded: Bool = false,
        utilizationPct: Int? = nil,
        memoryUtilizationPct: Int? = nil,
        vramUsedMB: Int? = nil,
        vramTotalMB: Int? = nil,
        powerWatts: Double? = nil,
        powerLimitWatts: Double? = nil,
        coreClockMHz: Int? = nil,
        memClockMHz: Int? = nil,
        performanceState: Int? = nil,
        tempC: Int? = nil,
        nvdecUtilPct: Int? = nil,
        nvencUtilPct: Int? = nil
    ) {
        self.cpuName = cpuName
        self.dgpuName = dgpuName
        self.dgpuVendorID = dgpuVendorID
        self.dgpuDeviceID = dgpuDeviceID
        self.vramGB = vramGB
        self.metalSupport = metalSupport
        self.igpuName = igpuName
        self.igpuDriverLoaded = igpuDriverLoaded
        self.utilizationPct = utilizationPct
        self.memoryUtilizationPct = memoryUtilizationPct
        self.vramUsedMB = vramUsedMB
        self.vramTotalMB = vramTotalMB
        self.powerWatts = powerWatts
        self.powerLimitWatts = powerLimitWatts
        self.coreClockMHz = coreClockMHz
        self.memClockMHz = memClockMHz
        self.performanceState = performanceState
        self.tempC = tempC
        self.nvdecUtilPct = nvdecUtilPct
        self.nvencUtilPct = nvencUtilPct
    }
}

public struct UtilityStatus: Equatable, Sendable {
    public var mouseScrollFlipInstalled: Bool
    public var mouseScrollFlipRunning: Bool
    public var mouseScrollFlipBuiltIn: Bool
    public var mouseScrollFlipNeedsAccessibility: Bool
    public var legionDisplayInstalled: Bool
    public var legionDisplayLoaded: Bool
    public var legionDisplayLastExitCode: Int?
    public var autoHiDPIEnabled: Bool
    public var preferredHiDPILabel: String
    public var bootLoDPIThenHiDPI: Bool
    public var batteryLoDPISaver: Bool
    public var alc257DaemonRunning: Bool
    public var caffeinateActive: Bool

    public init(
        mouseScrollFlipInstalled: Bool = false,
        mouseScrollFlipRunning: Bool = false,
        mouseScrollFlipBuiltIn: Bool = false,
        mouseScrollFlipNeedsAccessibility: Bool = false,
        legionDisplayInstalled: Bool = false,
        legionDisplayLoaded: Bool = false,
        legionDisplayLastExitCode: Int? = nil,
        autoHiDPIEnabled: Bool = false,
        preferredHiDPILabel: String = "",
        bootLoDPIThenHiDPI: Bool = true,
        batteryLoDPISaver: Bool = false,
        alc257DaemonRunning: Bool = false,
        caffeinateActive: Bool = false
    ) {
        self.mouseScrollFlipInstalled = mouseScrollFlipInstalled
        self.mouseScrollFlipRunning = mouseScrollFlipRunning
        self.mouseScrollFlipBuiltIn = mouseScrollFlipBuiltIn
        self.mouseScrollFlipNeedsAccessibility = mouseScrollFlipNeedsAccessibility
        self.legionDisplayInstalled = legionDisplayInstalled
        self.legionDisplayLoaded = legionDisplayLoaded
        self.legionDisplayLastExitCode = legionDisplayLastExitCode
        self.autoHiDPIEnabled = autoHiDPIEnabled
        self.preferredHiDPILabel = preferredHiDPILabel
        self.bootLoDPIThenHiDPI = bootLoDPIThenHiDPI
        self.batteryLoDPISaver = batteryLoDPISaver
        self.alc257DaemonRunning = alc257DaemonRunning
        self.caffeinateActive = caffeinateActive
    }
}

public struct PowerAutomationRule: Equatable, Codable, Sendable {
    public var refreshRate: Int
    public var smartFanMode: SmartFanMode
    public var applyPowerLimits: Bool
    public var sustainedWatts: Int
    public var boostWatts: Int

    public init(
        refreshRate: Int,
        smartFanMode: SmartFanMode,
        applyPowerLimits: Bool = false,
        sustainedWatts: Int = 35,
        boostWatts: Int = 55
    ) {
        self.refreshRate = refreshRate
        self.smartFanMode = smartFanMode
        self.applyPowerLimits = applyPowerLimits
        self.sustainedWatts = sustainedWatts
        self.boostWatts = boostWatts
    }
}

public struct PowerAutomationConfig: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var onBattery: PowerAutomationRule
    public var onAC: PowerAutomationRule

    public init(
        enabled: Bool = false,
        onBattery: PowerAutomationRule = PowerAutomationRule(
            refreshRate: 60,
            smartFanMode: .quiet,
            applyPowerLimits: false,
            sustainedWatts: 25,
            boostWatts: 45
        ),
        onAC: PowerAutomationRule = PowerAutomationRule(
            refreshRate: 0,
            smartFanMode: .balanced,
            applyPowerLimits: false,
            sustainedWatts: 45,
            boostWatts: 75
        )
    ) {
        self.enabled = enabled
        self.onBattery = onBattery
        self.onAC = onAC
    }
}

public struct SystemSnapshot: Equatable, Sendable {
    public var ideaVPC: IdeaVPCSnapshot
    public var zenPM: ZenPMSnapshot
    public var battery: BatterySnapshot
    public var display: DisplaySnapshot
    public var keyboard: KeyboardBacklightState
    public var gpu: GPUStatus
    public var utilities: UtilityStatus
    public var automation: PowerAutomationConfig
    public var lastUpdated: Date

    public init(
        ideaVPC: IdeaVPCSnapshot = IdeaVPCSnapshot(),
        zenPM: ZenPMSnapshot = ZenPMSnapshot(),
        battery: BatterySnapshot = BatterySnapshot(),
        display: DisplaySnapshot = DisplaySnapshot(),
        keyboard: KeyboardBacklightState = KeyboardBacklightState(),
        gpu: GPUStatus = GPUStatus(),
        utilities: UtilityStatus = UtilityStatus(),
        automation: PowerAutomationConfig = PowerAutomationConfig(),
        lastUpdated: Date = Date()
    ) {
        self.ideaVPC = ideaVPC
        self.zenPM = zenPM
        self.battery = battery
        self.display = display
        self.keyboard = keyboard
        self.gpu = gpu
        self.utilities = utilities
        self.automation = automation
        self.lastUpdated = lastUpdated
    }
}

// MARK: - Protocol Contracts

@MainActor
public protocol LegionHardwareProviding: AnyObject {
    var snapshot: SystemSnapshot { get }
    var lastActionResult: ControlActionResult? { get }

    func startMonitoring()
    func stopMonitoring()
    func refreshAll()

    // IdeaVPC Controls
    func setSmartFanMode(_ mode: SmartFanMode) -> ControlActionResult
    func setConservationMode(_ enabled: Bool) -> ControlActionResult
    func setRapidChargeMode(_ enabled: Bool) -> ControlActionResult
    func setAlwaysOnUSBState(_ state: AlwaysOnUSBState) -> ControlActionResult
    func setFnLock(_ enabled: Bool) -> ControlActionResult
    func setDisplayOverDrive(_ enabled: Bool) -> ControlActionResult
    func setWinKeyLock(_ enabled: Bool) -> ControlActionResult
    func setTouchpadLock(_ enabled: Bool) -> ControlActionResult
    func setCPUPowerLimits(sustained: Int?, boost: Int?) -> ControlActionResult
    func setPowerLimit(key: String, value: Int) -> ControlActionResult
    func resetCPUPowerLimits() -> ControlActionResult
    func setFanFullSpeed(_ enabled: Bool) -> ControlActionResult
    func setCustomFanCurve(_ levels: [Int]) -> ControlActionResult
    func setZenPM(boost: Bool?, epp: Int?) -> ControlActionResult

    // Display Controls
    func setDisplayPreset(_ preset: DisplayPreset, refreshRate: Int?, persist: Bool) -> ControlActionResult
    func setRefreshRate(_ hz: Int, persist: Bool) -> ControlActionResult
    func setSoftwareBrightness(_ value: Double)

    // Keyboard Backlight Controls
    func refreshKeyboardBacklight()
    func setKeyboardBrightness(_ level: Int) -> ControlActionResult
    func setKeyboardMode(_ mode: KeyboardBacklightMode, zones: [RGBColorValue]?, brightness: Int?) -> ControlActionResult
    func openInputMonitoringSettings()

    // System Utilities & Automation
    func setMouseScrollFlipEnabled(_ enabled: Bool) -> ControlActionResult
    func setLegionDisplayAgentEnabled(_ enabled: Bool) -> ControlActionResult
    func setCaffeinateEnabled(_ enabled: Bool)
    func updateAutomationConfig(_ config: PowerAutomationConfig)
}
