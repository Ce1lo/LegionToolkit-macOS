import AppKit
import Combine
import SwiftUI

extension SmartFanMode {
    var accentColor: Color {
        switch self {
        case .quiet: return LegionTheme.quiet
        case .balanced: return LegionTheme.balanced
        case .performance: return LegionTheme.performance
        case .custom: return LegionTheme.custom
        }
    }

    var icon: String {
        switch self {
        case .quiet: return "leaf.fill"
        case .balanced: return "gauge.with.dots.needle.50percent"
        case .performance: return "flame.fill"
        case .custom: return "slider.horizontal.3"
        }
    }

    var descriptionVI: String {
        switch self {
        case .quiet: return "Quạt êm, tiết kiệm pin tối đa khi lướt web & văn phòng"
        case .balanced: return "Tự động cân bằng nhiệt độ, quạt và hiệu năng"
        case .performance: return "Mở tối đa công suất CPU/GPU cho tác vụ nặng & chơi game"
        case .custom: return "Đèn nguồn tím — Tùy chỉnh sâu CPU, GPU TGP & đường quạt 10 điểm"
        }
    }
}

extension RGBColorValue {
    var swiftUIColor: Color {
        Color(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0)
    }

    init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.init(
            r: UInt8(max(0, min(255, Int((converted.redComponent * 255.0).rounded())))),
            g: UInt8(max(0, min(255, Int((converted.greenComponent * 255.0).rounded())))),
            b: UInt8(max(0, min(255, Int((converted.blueComponent * 255.0).rounded()))))
        )
    }
}

@MainActor
final class LegionViewModel: ObservableObject {
    let hardware: LegionHardwareService

    @Published var snapshot: SystemSnapshot
    @Published var selectedTab: DashboardTab = .overview
    @Published var toastMessage: String?
    @Published var toastIsError: Bool = false
    @Published var latestRelease: AppReleaseInfo?
    @Published var launchAtLogin: Bool = LaunchAtLoginHelper.isEnabled
    @Published var showMenuBarReadout: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarReadout, forKey: Self.showMenuBarReadoutKey)
        }
    }

    // Editable drafts for sliders (avoids hammering hardware while dragging)
    @Published var sustainedWattsDraft: Double = 30
    @Published var boostWattsDraft: Double = 45
    @Published var extendedDrafts: [String: Double] = [:]
    @Published var extendedDirty: Set<String> = []
    @Published var fanCurveDraft: [Int] = CustomPowerProfile.defaultFanCurve
    @Published var fanCurveDirty: Bool = false
    @Published var isDraggingPowerLimits: Bool = false
    @Published var powerLimitsDirty: Bool = false

    // Independent macOS Custom Mode profiles & AMDZenPM drafts
    @Published var customProfiles: [NamedCustomProfile] = []
    @Published var selectedCustomProfileID: UUID?
    @Published var applyProfileOnLaunch: Bool {
        didSet {
            UserDefaults.standard.set(applyProfileOnLaunch, forKey: Self.applyProfileOnLaunchKey)
        }
    }
    @Published var cpuBoostDraft: Bool = true
    @Published var cpuEPPDraft: Double = 192
    @Published var isDraggingEPP: Bool = false
    @Published var eppDirty: Bool = false
    @Published var profileRefreshRateDraft: Int? = nil

    private static let showMenuBarReadoutKey = "com.local.legion-toolkit.showMenuBarReadout"
    private static let customProfileKey = "com.local.legion-toolkit.customPowerProfile"
    private static let macProfilesKey = "com.local.legion-toolkit.macCustomProfiles.v1"
    private static let selectedProfileIDKey = "com.local.legion-toolkit.selectedCustomProfileID.v1"
    private static let applyProfileOnLaunchKey = "com.local.legion-toolkit.applyMacProfileOnLaunch.v1"
    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?

    init(hardware: LegionHardwareService? = nil) {
        let service = hardware ?? LegionHardwareService()
        self.hardware = service
        self.snapshot = service.snapshot

        if UserDefaults.standard.object(forKey: Self.showMenuBarReadoutKey) == nil {
            self.showMenuBarReadout = true
        } else {
            self.showMenuBarReadout = UserDefaults.standard.bool(forKey: Self.showMenuBarReadoutKey)
        }

        if UserDefaults.standard.object(forKey: Self.applyProfileOnLaunchKey) == nil {
            self.applyProfileOnLaunch = true
        } else {
            self.applyProfileOnLaunch = UserDefaults.standard.bool(forKey: Self.applyProfileOnLaunchKey)
        }

        syncDrafts(from: service.snapshot)
        loadCustomProfiles()

        service.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newSnap in
                guard let self else { return }
                self.snapshot = newSnap
                self.syncDrafts(from: newSnap)
            }
            .store(in: &cancellables)

        service.startMonitoring()
        checkForUpdates(userInitiated: false)

        if applyProfileOnLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self else { return }
                let mode = self.hardware.snapshot.ideaVPC.smartFanMode
                if mode == .custom {
                    // When booted into Custom Mode (e.g. after Windows), enforce macOS's selected Custom sub-profile.
                    if let profile = self.selectedCustomProfile {
                        self.applyCustomProfile(profile, silentIfPartial: true)
                    }
                } else if let mode, self.hardware.snapshot.zenPM.connected && self.hardware.snapshot.zenPM.helperAvailable {
                    // Respect stock mode (Quiet / Balanced / Performance) and ensure Custom sub-profile never bleeds into it.
                    let stock = Self.stockZenPMDefaults(for: mode)
                    _ = self.hardware.setZenPM(boost: stock.boost, epp: stock.epp)
                }
            }
        }
    }

    static func stockZenPMDefaults(for mode: SmartFanMode) -> (boost: Bool, epp: Int) {
        switch mode {
        case .quiet: return (true, 200)
        case .balanced: return (true, 128)
        case .performance: return (true, 32)
        case .custom: return (true, 192)
        }
    }

    var selectedCustomProfile: NamedCustomProfile? {
        if let id = selectedCustomProfileID, let found = customProfiles.first(where: { $0.id == id }) {
            return found
        }
        return customProfiles.first
    }

    private func syncDrafts(from snap: SystemSnapshot) {
        if !isDraggingPowerLimits && !powerLimitsDirty {
            if let s = snap.ideaVPC.powerLimits.sustainedWatts {
                sustainedWattsDraft = Double(s)
            }
            if let b = snap.ideaVPC.powerLimits.boostWatts {
                boostWattsDraft = Double(b)
            }
        }
        for (key, value) in snap.ideaVPC.powerLimits.extendedValues where !extendedDirty.contains(key) {
            extendedDrafts[key] = Double(value)
        }
        for (key, range) in snap.ideaVPC.powerLimits.extendedRanges where extendedDrafts[key] == nil {
            extendedDrafts[key] = Double(range.min)
        }
        if !fanCurveDirty && snap.ideaVPC.customFanCurve.count == 10 && snap.ideaVPC.isAvailable("CustomFanTable") {
            fanCurveDraft = snap.ideaVPC.customFanCurve
        }
        if snap.zenPM.connected {
            if !isDraggingEPP && !eppDirty {
                cpuEPPDraft = Double(snap.zenPM.epp)
            }
            if let boost = snap.zenPM.boostEnabled, !powerLimitsDirty && !eppDirty {
                cpuBoostDraft = boost
            }
        }
    }

    private func loadCustomProfiles() {
        var loaded: [NamedCustomProfile] = []
        if let data = UserDefaults.standard.data(forKey: Self.macProfilesKey),
           let decoded = try? JSONDecoder().decode([NamedCustomProfile].self, from: data),
           !decoded.isEmpty {
            loaded = decoded
        } else {
            loaded = NamedCustomProfile.builtInPresets
            // Migrate legacy single custom profile if present
            if let legacyData = UserDefaults.standard.data(forKey: Self.customProfileKey),
               let legacy = try? JSONDecoder().decode(CustomPowerProfile.self, from: legacyData) {
                let migrated = NamedCustomProfile(
                    name: "Profile cũ đã lưu",
                    icon: "clock.arrow.circlepath",
                    note: "Được nhập tự động từ cấu hình Custom Mode trước đó.",
                    isBuiltIn: false,
                    sustainedWatts: legacy.sustainedWatts ?? 35,
                    boostWatts: legacy.boostWatts ?? 55,
                    extendedValues: legacy.extendedValues,
                    fanFullSpeed: legacy.fanFullSpeed,
                    fanCurve: legacy.fanCurve,
                    cpuBoostEnabled: true,
                    cpuEPP: 192,
                    targetRefreshRate: nil
                )
                loaded.append(migrated)
            }
            customProfiles = loaded
            persistCustomProfiles()
        }
        customProfiles = loaded

        if let rawID = UserDefaults.standard.string(forKey: Self.selectedProfileIDKey),
           let parsed = UUID(uuidString: rawID),
           customProfiles.contains(where: { $0.id == parsed }) {
            selectedCustomProfileID = parsed
        } else {
            selectedCustomProfileID = customProfiles.first?.id
        }

        if let active = selectedCustomProfile {
            loadDrafts(from: active)
        }
    }

    private func persistCustomProfiles() {
        if let data = try? JSONEncoder().encode(customProfiles) {
            UserDefaults.standard.set(data, forKey: Self.macProfilesKey)
        }
        if let id = selectedCustomProfileID {
            UserDefaults.standard.set(id.uuidString, forKey: Self.selectedProfileIDKey)
        }
    }

    private func loadDrafts(from profile: NamedCustomProfile) {
        sustainedWattsDraft = Double(profile.sustainedWatts)
        boostWattsDraft = Double(profile.boostWatts)
        powerLimitsDirty = true
        extendedDrafts = profile.extendedValues.mapValues { Double($0) }
        extendedDirty = Set(profile.extendedValues.keys)
        fanCurveDraft = CustomPowerProfile.sanitizeCurve(profile.fanCurve)
        fanCurveDirty = true
        cpuBoostDraft = profile.cpuBoostEnabled
        cpuEPPDraft = Double(profile.cpuEPP)
        eppDirty = true
        profileRefreshRateDraft = profile.targetRefreshRate
    }

    private func saveCustomProfile() {
        saveCurrentDraftsToSelectedProfile(showMessage: false)
    }

    // MARK: - Menu Bar Helpers

    var menuBarSymbol: String {
        switch snapshot.ideaVPC.smartFanMode {
        case .quiet: return "leaf.fill"
        case .performance: return "flame.fill"
        case .custom: return "slider.horizontal.3"
        case .balanced, .none: return "gauge.with.dots.needle.50percent"
        }
    }

    var menuBarNSColor: NSColor {
        switch snapshot.ideaVPC.smartFanMode {
        case .quiet:
            return NSColor(srgbRed: 0.22, green: 0.60, blue: 1.00, alpha: 1.0)
        case .performance:
            return NSColor(srgbRed: 0.96, green: 0.28, blue: 0.30, alpha: 1.0)
        case .custom:
            return NSColor(srgbRed: 0.68, green: 0.40, blue: 0.98, alpha: 1.0)
        case .balanced, .none:
            return NSColor(srgbRed: 0.24, green: 0.78, blue: 0.76, alpha: 1.0)
        }
    }

    var menuBarCPUTemp: String? {
        guard showMenuBarReadout, let cpu = snapshot.ideaVPC.cpuTempC, cpu > 0 else { return nil }
        return "\(cpu)°"
    }

    var menuBarGPUTemp: String? {
        guard showMenuBarReadout, let gpu = snapshot.ideaVPC.gpuTempC, gpu > 0 else { return nil }
        return "\(gpu)°"
    }

    var menuBarReadout: String? {
        guard showMenuBarReadout else { return nil }
        var parts: [String] = []
        if let cpu = snapshot.ideaVPC.cpuTempC, cpu > 0 {
            parts.append("CPU \(cpu)°")
        }
        if let gpu = snapshot.ideaVPC.gpuTempC, gpu > 0 {
            parts.append("GPU \(gpu)°")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var maxFanRPM: Int? {
        let f1 = snapshot.ideaVPC.fan1RPM ?? 0
        let f2 = snapshot.ideaVPC.fan2RPM ?? 0
        let m = max(f1, f2)
        return m > 0 ? m : nil
    }

    var activeBatteryWattsLabel: String {
        let b = snapshot.battery
        let w = abs(b.watts)
        let prefix = b.externalConnected ? (b.isCharging ? "+" : "") : "-"
        return String(format: "%@%.1fW", prefix, w)
    }

    func featureAvailable(_ key: String) -> Bool {
        if let cap = snapshot.ideaVPC.features[key] {
            return cap.available
        }
        return snapshot.ideaVPC.connected
    }

    // MARK: - Toast Feedback

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        toastMessage = message
        toastIsError = isError
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.0))
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }

    private func handle(_ result: ControlActionResult) {
        if result.success {
            if !result.message.isEmpty {
                showToast(result.message, isError: false)
            }
        } else {
            showToast(result.message.isEmpty ? "Không thể thực hiện: \(result.property)" : result.message, isError: true)
        }
    }

    // MARK: - Actions

    func refreshAll() {
        powerLimitsDirty = false
        extendedDirty.removeAll()
        fanCurveDirty = false
        eppDirty = false
        hardware.refreshAll()
        launchAtLogin = LaunchAtLoginHelper.isEnabled
        showToast("Đã làm mới dữ liệu phần cứng")
    }

    func setSmartFanMode(_ mode: SmartFanMode) {
        if mode == .custom {
            if let profile = selectedCustomProfile {
                applyCustomProfile(profile)
            } else {
                handle(hardware.setSmartFanMode(.custom))
            }
            return
        }
        let res = hardware.setSmartFanMode(mode)
        if res.success && hardware.snapshot.zenPM.connected && hardware.snapshot.zenPM.helperAvailable {
            let stock = Self.stockZenPMDefaults(for: mode)
            _ = hardware.setZenPM(boost: stock.boost, epp: stock.epp)
            eppDirty = false
        }
        handle(res)
    }

    func setConservationMode(_ enabled: Bool) {
        handle(hardware.setConservationMode(enabled))
    }

    func setRapidChargeMode(_ enabled: Bool) {
        handle(hardware.setRapidChargeMode(enabled))
    }

    func setAlwaysOnUSBState(_ state: AlwaysOnUSBState) {
        handle(hardware.setAlwaysOnUSBState(state))
    }

    func setFnLock(_ enabled: Bool) {
        handle(hardware.setFnLock(enabled))
    }

    func setDisplayOverDrive(_ enabled: Bool) {
        handle(hardware.setDisplayOverDrive(enabled))
    }

    func setWinKeyLock(_ enabled: Bool) {
        handle(hardware.setWinKeyLock(enabled))
    }

    func setTouchpadLock(_ enabled: Bool) {
        handle(hardware.setTouchpadLock(enabled))
    }

    func applyPowerLimits() {
        let s = Int(sustainedWattsDraft.rounded())
        let b = Int(boostWattsDraft.rounded())
        isDraggingPowerLimits = false
        powerLimitsDirty = false
        saveCustomProfile()
        handle(hardware.setCPUPowerLimits(sustained: s, boost: b))
    }

    func applyExtendedLimits(_ keys: [String]) {
        var allOK = true
        var messages: [String] = []
        for key in keys {
            guard featureAvailable(key), let val = extendedDrafts[key] else { continue }
            extendedDirty.remove(key)
            let res = hardware.setPowerLimit(key: key, value: Int(val.rounded()))
            allOK = allOK && res.success
            if !res.message.isEmpty {
                messages.append(res.message)
            }
        }
        saveCustomProfile()
        if messages.isEmpty {
            showToast("Không có giới hạn nào khả dụng (cần bật Custom Mode).", isError: true)
        } else {
            showToast(messages.joined(separator: " "), isError: !allOK)
        }
    }

    func resetPowerLimits() {
        isDraggingPowerLimits = false
        powerLimitsDirty = false
        handle(hardware.resetCPUPowerLimits())
    }

    func setFanFullSpeed(_ enabled: Bool) {
        saveCustomProfile()
        handle(hardware.setFanFullSpeed(enabled))
    }

    func setFanCurvePoint(index: Int, level: Int) {
        guard index >= 0, index < 10 else { return }
        var next = fanCurveDraft.count == 10 ? fanCurveDraft : CustomPowerProfile.defaultFanCurve
        let floor = CustomPowerProfile.minFanFloor[index]
        let clamped = min(10, max(floor, level))
        next[index] = clamped
        // Keep curve non-decreasing around the adjusted point.
        for i in stride(from: index - 1, through: 0, by: -1) where next[i] > next[i + 1] {
            next[i] = max(CustomPowerProfile.minFanFloor[i], next[i + 1])
        }
        for i in (index + 1)..<10 where next[i] < next[i - 1] {
            next[i] = max(CustomPowerProfile.minFanFloor[i], next[i - 1])
        }
        fanCurveDraft = CustomPowerProfile.sanitizeCurve(next)
        fanCurveDirty = true
    }

    func selectFanCurvePreset(_ preset: [Int]) {
        fanCurveDraft = CustomPowerProfile.sanitizeCurve(preset)
        fanCurveDirty = true
    }

    func applyCustomFanCurve() {
        fanCurveDirty = false
        saveCustomProfile()
        handle(hardware.setCustomFanCurve(fanCurveDraft))
    }

    // MARK: - AMDZenPM Live Controls (Scoped to Custom Mode 0xFF)

    func setZenPMBoost(_ enabled: Bool) {
        guard hardware.snapshot.ideaVPC.smartFanMode == .custom else {
            showToast("Chỉnh Turbo Boost & EPP chỉ áp dụng trong Custom Mode (0xFF).", isError: true)
            return
        }
        cpuBoostDraft = enabled
        eppDirty = true
        saveCurrentDraftsToSelectedProfile(showMessage: false)
        handle(hardware.setZenPM(boost: enabled, epp: nil))
    }

    func setZenPMEPP(_ epp: Int) {
        guard hardware.snapshot.ideaVPC.smartFanMode == .custom else {
            showToast("Chỉnh Turbo Boost & EPP chỉ áp dụng trong Custom Mode (0xFF).", isError: true)
            return
        }
        let clamped = min(255, max(0, epp))
        cpuEPPDraft = Double(clamped)
        isDraggingEPP = false
        eppDirty = false
        saveCurrentDraftsToSelectedProfile(showMessage: false)
        handle(hardware.setZenPM(boost: nil, epp: clamped))
    }

    // MARK: - Multi-Profile macOS Custom Mode

    func selectCustomProfile(_ id: UUID) {
        guard let profile = customProfiles.first(where: { $0.id == id }) else { return }
        selectedCustomProfileID = id
        loadDrafts(from: profile)
        persistCustomProfiles()
    }

    func saveCurrentDraftsToSelectedProfile(showMessage: Bool = true) {
        guard let targetID = selectedCustomProfile?.id,
              let idx = customProfiles.firstIndex(where: { $0.id == targetID }) else {
            return
        }
        var ext: [String: Int] = [:]
        for (k, v) in extendedDrafts {
            ext[k] = Int(v.rounded())
        }
        customProfiles[idx].sustainedWatts = Int(sustainedWattsDraft.rounded())
        customProfiles[idx].boostWatts = Int(boostWattsDraft.rounded())
        customProfiles[idx].extendedValues = ext
        customProfiles[idx].fanFullSpeed = snapshot.ideaVPC.fanFullSpeed
        customProfiles[idx].fanCurve = CustomPowerProfile.sanitizeCurve(fanCurveDraft)
        customProfiles[idx].cpuBoostEnabled = cpuBoostDraft
        customProfiles[idx].cpuEPP = min(255, max(0, Int(cpuEPPDraft.rounded())))
        customProfiles[idx].targetRefreshRate = profileRefreshRateDraft
        persistCustomProfiles()
        if showMessage {
            showToast("Đã lưu thay đổi vào profile \"\(customProfiles[idx].name)\".")
        }
    }

    func createCustomProfile(name: String, duplicateCurrent: Bool = true) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            showToast("Tên profile không được để trống.", isError: true)
            return
        }
        var ext: [String: Int] = [:]
        if duplicateCurrent {
            for (k, v) in extendedDrafts { ext[k] = Int(v.rounded()) }
        }
        let newProfile = NamedCustomProfile(
            name: clean,
            icon: duplicateCurrent ? (selectedCustomProfile?.icon ?? "slider.horizontal.3") : "slider.horizontal.3",
            note: "Profile tùy chỉnh riêng trên macOS (độc lập Windows).",
            isBuiltIn: false,
            sustainedWatts: duplicateCurrent ? Int(sustainedWattsDraft.rounded()) : 30,
            boostWatts: duplicateCurrent ? Int(boostWattsDraft.rounded()) : 45,
            extendedValues: ext,
            fanFullSpeed: duplicateCurrent ? snapshot.ideaVPC.fanFullSpeed : false,
            fanCurve: duplicateCurrent ? fanCurveDraft : CustomPowerProfile.defaultFanCurve,
            cpuBoostEnabled: duplicateCurrent ? cpuBoostDraft : true,
            cpuEPP: duplicateCurrent ? min(255, max(0, Int(cpuEPPDraft.rounded()))) : 192,
            targetRefreshRate: duplicateCurrent ? profileRefreshRateDraft : nil
        )
        customProfiles.append(newProfile)
        selectedCustomProfileID = newProfile.id
        persistCustomProfiles()
        loadDrafts(from: newProfile)
        showToast("Đã tạo profile \"\(clean)\".")
    }

    func renameCustomProfile(id: UUID, newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = customProfiles.firstIndex(where: { $0.id == id }) else {
            return
        }
        customProfiles[idx].name = clean
        persistCustomProfiles()
        showToast("Đã đổi tên thành \"\(clean)\".")
    }

    func deleteCustomProfile(id: UUID) {
        guard customProfiles.count > 1,
              let idx = customProfiles.firstIndex(where: { $0.id == id }) else {
            showToast("Phải giữ lại ít nhất 1 profile.", isError: true)
            return
        }
        let removedName = customProfiles[idx].name
        customProfiles.remove(at: idx)
        if selectedCustomProfileID == id {
            selectedCustomProfileID = customProfiles.first?.id
            if let next = selectedCustomProfile {
                loadDrafts(from: next)
            }
        }
        persistCustomProfiles()
        showToast("Đã xóa profile \"\(removedName)\".")
    }

    func restoreBuiltInProfiles() {
        for preset in NamedCustomProfile.builtInPresets {
            if let idx = customProfiles.firstIndex(where: { $0.id == preset.id }) {
                customProfiles[idx] = preset
            } else {
                customProfiles.append(preset)
            }
        }
        persistCustomProfiles()
        if let active = selectedCustomProfile {
            loadDrafts(from: active)
        }
        showToast("Đã khôi phục 4 profile mẫu cho macOS.")
    }

    func applyCustomProfile(_ profile: NamedCustomProfile, silentIfPartial: Bool = false) {
        selectedCustomProfileID = profile.id
        loadDrafts(from: profile)
        persistCustomProfiles()

        var ok = true
        var lastErr: String?

        // 1. Switch IdeaVPC to Custom Mode (0xFF)
        if hardware.snapshot.ideaVPC.connected && hardware.snapshot.ideaVPC.customModeSupported {
            if hardware.snapshot.ideaVPC.smartFanMode != .custom {
                let modeRes = hardware.setSmartFanMode(.custom)
                ok = ok && modeRes.success
                if !modeRes.success { lastErr = modeRes.message }
            }
            // Read directly from hardware.snapshot (not self.snapshot) because Combine delivers self.snapshot asynchronously.
            let freshVPC = hardware.snapshot.ideaVPC
            if freshVPC.isAvailable("CPUSustainedPower") || freshVPC.isAvailable("CPUBoostPower") {
                let r = hardware.setCPUPowerLimits(sustained: profile.sustainedWatts, boost: profile.boostWatts)
                ok = ok && r.success
                if !r.success { lastErr = r.message }
            }
            for key in ["CPUPeakPower", "CPUTempLimit", "APUsPPTPower", "CPUCrossLoadPower", "GPUcTGPPower", "GPUPPABPower", "GPUTempLimit"] {
                if freshVPC.isAvailable(key), let v = profile.extendedValues[key] {
                    let r = hardware.setPowerLimit(key: key, value: v)
                    ok = ok && r.success
                    if !r.success { lastErr = r.message }
                }
            }
            if freshVPC.isAvailable("FanFullSpeed") && hardware.snapshot.ideaVPC.fanFullSpeed != profile.fanFullSpeed {
                let r = hardware.setFanFullSpeed(profile.fanFullSpeed)
                ok = ok && r.success
                if !r.success { lastErr = r.message }
            }
            if freshVPC.isAvailable("CustomFanTable") && !profile.fanFullSpeed {
                let r = hardware.setCustomFanCurve(profile.fanCurve)
                ok = ok && r.success
                if !r.success { lastErr = r.message }
            }
        }

        // 2. Apply AMDZenPM Boost + EPP (independent macOS CPU policy)
        if snapshot.zenPM.connected && snapshot.zenPM.helperAvailable {
            let z = hardware.setZenPM(boost: profile.cpuBoostEnabled, epp: profile.cpuEPP)
            ok = ok && z.success
            if !z.success { lastErr = z.message }
        }

        // 3. Optional refresh rate override
        if let hz = profile.targetRefreshRate, snapshot.display.currentMode?.refreshRate != hz {
            let d = hardware.setRefreshRate(hz, persist: false)
            ok = ok && d.success
            if !d.success { lastErr = d.message }
        }

        powerLimitsDirty = false
        extendedDirty.removeAll()
        fanCurveDirty = false
        eppDirty = false

        if !silentIfPartial || !ok {
            showToast(ok ? "Đã áp dụng profile \"\(profile.name)\" (macOS)." : (lastErr ?? "Một số thông số chưa áp dụng được."), isError: !ok)
        }
    }

    func applyFullCustomProfile() {
        saveCurrentDraftsToSelectedProfile(showMessage: false)
        guard let profile = selectedCustomProfile else {
            showToast("Chưa chọn profile Custom Mode.", isError: true)
            return
        }
        applyCustomProfile(profile)
    }

    func resetCustomProfileDrafts() {
        if let active = selectedCustomProfile,
           let preset = NamedCustomProfile.builtInPresets.first(where: { $0.id == active.id }) {
            loadDrafts(from: preset)
            saveCurrentDraftsToSelectedProfile(showMessage: false)
            showToast("Đã đặt lại \"\(preset.name)\" về thông số mẫu.")
            return
        }
        let ranges = snapshot.ideaVPC.powerLimits
        sustainedWattsDraft = Double(ranges.sustainedRange.clamped(30))
        boostWattsDraft = Double(ranges.boostRange.clamped(45))
        powerLimitsDirty = false
        isDraggingPowerLimits = false
        extendedDirty.removeAll()
        for (key, range) in ranges.extendedRanges {
            let fallback: Int
            if let current = ranges.extendedValues[key], current >= range.min && current <= range.max {
                fallback = current
            } else {
                fallback = range.min + ((range.max - range.min) / 2)
            }
            extendedDrafts[key] = Double(range.clamped(fallback))
        }
        fanCurveDraft = CustomPowerProfile.defaultFanCurve
        fanCurveDirty = false
        cpuBoostDraft = true
        cpuEPPDraft = 192
        eppDirty = false
        profileRefreshRateDraft = nil
        saveCustomProfile()
        showToast("Đã đặt lại bản nháp Custom Mode về mặc định.")
    }

    func setDisplayPreset(_ preset: DisplayPreset, refreshRate: Int? = nil, persist: Bool = true) {
        let targetHz = refreshRate ?? snapshot.display.currentMode?.refreshRate
        handle(hardware.setDisplayPreset(preset, refreshRate: targetHz, persist: persist))
    }

    func setRefreshRate(_ hz: Int, persist: Bool = true) {
        handle(hardware.setRefreshRate(hz, persist: persist))
    }

    func refreshKeyboardBacklight() {
        hardware.refreshKeyboardBacklight()
    }

    func setKeyboardBrightness(_ level: Int) {
        handle(hardware.setKeyboardBrightness(level))
    }

    func setKeyboardMode(_ mode: KeyboardBacklightMode, zones: [RGBColorValue]? = nil, brightness: Int? = nil) {
        handle(hardware.setKeyboardMode(mode, zones: zones, brightness: brightness))
    }

    func openInputMonitoringSettings() {
        hardware.openInputMonitoringSettings()
    }

    func setMouseScrollFlipEnabled(_ enabled: Bool) {
        handle(hardware.setMouseScrollFlipEnabled(enabled))
    }

    func setAutoHiDPIEnabled(_ enabled: Bool) {
        handle(hardware.setAutoHiDPIEnabled(enabled))
    }

    func setBootLoDPIThenHiDPI(_ enabled: Bool) {
        handle(hardware.setBootLoDPIThenHiDPI(enabled))
    }

    func setBatteryLoDPISaver(_ enabled: Bool) {
        handle(hardware.setBatteryLoDPISaver(enabled))
    }

    func requestScrollFlipAccessibility() {
        hardware.system.scrollFlip.requestAccessibilityPrompt()
        showToast("Đã mở yêu cầu Accessibility — cấp quyền cho Legion Toolkit rồi bật lại công tắc.")
    }

    func checkForUpdates(userInitiated: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let info = await UpdateChecker.checkLatest()
            self.latestRelease = info
            if userInitiated {
                if let info {
                    self.showToast(info.isUpdateAvailable
                        ? "Có bản cập nhật mới \(info.tagName)!"
                        : "Bạn đang dùng bản mới nhất (v\(UpdateChecker.currentVersion)).")
                } else {
                    self.showToast("Không kiểm tra được cập nhật lúc này.", isError: true)
                }
            }
        }
    }

    func setLegionDisplayAgentEnabled(_ enabled: Bool) {
        handle(hardware.setLegionDisplayAgentEnabled(enabled))
    }

    func setCaffeinateEnabled(_ enabled: Bool) {
        hardware.setCaffeinateEnabled(enabled)
        showToast(enabled ? "Đã bật chống ngủ màn hình" : "Đã tắt chống ngủ màn hình")
    }

    func updateAutomationConfig(_ config: PowerAutomationConfig) {
        hardware.updateAutomationConfig(config)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginHelper.setEnabled(enabled)
            launchAtLogin = enabled
            showToast(enabled ? "Đã bật tự khởi động cùng macOS" : "Đã tắt tự khởi động cùng macOS")
        } catch {
            showToast("Lỗi LaunchAgent: \(error.localizedDescription)", isError: true)
        }
    }
}
