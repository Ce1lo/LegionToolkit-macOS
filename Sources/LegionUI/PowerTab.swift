import SwiftUI

struct PowerTab: View {
    @ObservedObject var viewModel: LegionViewModel
    @State private var showCustomModeSheet = false
    @State private var showCreateProfileAlert = false
    @State private var showRenameProfileAlert = false
    @State private var newProfileName = ""
    @State private var renameProfileName = ""

    private var vpc: IdeaVPCSnapshot { viewModel.snapshot.ideaVPC }
    private var zen: ZenPMSnapshot { viewModel.snapshot.zenPM }
    private var limits: PowerLimitState { vpc.powerLimits }
    private var bat: BatterySnapshot { viewModel.snapshot.battery }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Power Mode Cards
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Chế độ nguồn & Quạt", icon: "flame.fill", subtitle: "Điều khiển trực tiếp qua ReYogaSMC IdeaVPC")

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(SmartFanMode.allCases) { mode in
                                let selected = vpc.smartFanMode == mode
                                let isCustomNeedsReboot = mode == .custom && vpc.connected && !vpc.customModeSupported
                                Button {
                                    viewModel.setSmartFanMode(mode)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Image(systemName: mode.icon)
                                                .font(.system(size: 16, weight: .semibold))
                                                .foregroundStyle(selected ? .white : mode.accentColor)
                                            Spacer()
                                            if isCustomNeedsReboot {
                                                Text("Cần reboot")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Capsule().fill(LegionTheme.batteryWarn.opacity(0.2)))
                                                    .foregroundStyle(LegionTheme.batteryWarn)
                                            } else if selected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(.white)
                                            }
                                        }
                                        Text("\(mode.displayNameVI) (\(mode.englishName))")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(selected ? .white : .primary)
                                        Text(isCustomNeedsReboot ? "Cần reboot để nạp ReYogaSMC mới hỗ trợ 0xFF (đèn tím)" : mode.descriptionVI)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(selected ? .white.opacity(0.86) : .secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(selected ? mode.accentColor : Color.primary.opacity(0.045))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .strokeBorder(selected ? mode.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(!vpc.connected || isCustomNeedsReboot)
                                .opacity(isCustomNeedsReboot ? 0.72 : 1.0)
                            }
                        }

                        if vpc.customModeSupported {
                            HStack {
                                Text("Sub-profile (TDP, Boost, EPP, quạt) chỉ áp dụng khi ở Custom Mode (0xFF) — 3 chế độ gốc giữ chuẩn.")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    showCustomModeSheet = true
                                } label: {
                                    Label("Cấu hình chi tiết...", systemImage: "slider.horizontal.3")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                Button {
                                    viewModel.applyFullCustomProfile()
                                } label: {
                                    Label("Bật Custom & Áp dụng", systemImage: "wand.and.stars")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LegionTheme.custom)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                // Multi-Profile macOS Custom Mode (scoped strictly to Custom Mode 0xFF)
                LegionCard(padding: 15) {
                    let isCustomActive = vpc.smartFanMode == .custom
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SectionHeader("Sub-Profile của Custom Mode (0xFF)", icon: "square.stack.3d.up.fill", subtitle: "Tách biệt hoàn toàn với Windows / LLT · Chỉ áp dụng & chỉnh nóng Boost/EPP trong Custom Mode")
                            Toggle("Tự nạp khi đang ở Custom", isOn: $viewModel.applyProfileOnLaunch)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .help("Khi mở app nếu máy đang ở Custom Mode (0xFF), tự áp dụng sub-profile macOS đã chọn (không đè lên Quiet/Balanced/Performance)")
                        }

                        if !isCustomActive {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(LegionTheme.custom)
                                Text("Đang ở chế độ gốc (\(vpc.smartFanMode?.displayNameVI ?? "—")) — Boost & EPP đang chạy theo mức chuẩn, không bị sub-profile Custom đè lên.")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LegionTheme.custom.opacity(0.08)))
                        }

                        // Live Ryzen CPU Telemetry strip (read-only)
                        if zen.connected {
                            HStack(spacing: 8) {
                                StatPill(
                                    icon: "bolt.fill",
                                    value: zen.packagePowerWatts.map { String(format: "Pkg %.1fW", $0) } ?? "Pkg —",
                                    tint: (zen.packagePowerWatts ?? 0) > 20 ? LegionTheme.thermalWarm : LegionTheme.batteryGood
                                )
                                StatPill(
                                    icon: "cpu",
                                    value: zen.coresPowerWatts.map { String(format: "Cores %.1fW", $0) } ?? "Cores —",
                                    tint: LegionTheme.accentCyan
                                )
                                StatPill(
                                    icon: "speedometer",
                                    value: {
                                        if let avg = zen.avgFreqMHz, let maxF = zen.maxFreqMHz {
                                            return String(format: "%.2f / %.2f GHz", Double(avg) / 1000.0, Double(maxF) / 1000.0)
                                        }
                                        return "— GHz"
                                    }(),
                                    tint: (zen.boostEnabled ?? false) ? LegionTheme.performance : LegionTheme.quiet
                                )
                                StatPill(
                                    icon: "thermometer.medium",
                                    value: zen.tdieC.map { String(format: "Tdie %.1f°C", $0) } ?? "Tdie —",
                                    tint: zen.tdieC.map { LegionTheme.tempColor($0) } ?? .secondary
                                )
                                Spacer()
                                Text("Hiện tại: EPP \(zen.epp) · Boost \(zen.boostEnabled == true ? "Bật" : (zen.boostEnabled == false ? "Tắt" : "—"))")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(viewModel.customProfiles) { profile in
                                let isSelected = viewModel.selectedCustomProfileID == profile.id
                                Button {
                                    viewModel.selectCustomProfile(profile.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Image(systemName: profile.icon)
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(isSelected ? .white : LegionTheme.custom)
                                            Text(profile.name)
                                                .font(.system(size: 12.5, weight: .bold))
                                                .foregroundStyle(isSelected ? .white : .primary)
                                                .lineLimit(1)
                                            Spacer()
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 12.5))
                                                    .foregroundStyle(.white)
                                            }
                                        }
                                        Text(profile.summaryLabel)
                                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(isSelected ? .white.opacity(0.92) : LegionTheme.custom)
                                        if !profile.note.isEmpty {
                                            Text(profile.note)
                                                .font(.system(size: 10))
                                                .foregroundStyle(isSelected ? .white.opacity(0.82) : .secondary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                    .padding(11)
                                    .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isSelected ? LegionTheme.custom : Color.primary.opacity(0.045))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(isSelected ? LegionTheme.custom : Color.primary.opacity(0.08), lineWidth: 1)
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        // Inline Boost & EPP (strictly gated to Custom Mode 0xFF)
                        if zen.connected {
                            Divider()
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Turbo Boost (CPB — chỉ Custom Mode 0xFF)")
                                            .font(.system(size: 12, weight: .semibold))
                                        Text("Tắt Boost giữ CPU tối đa 3.30 GHz base clock, hạ 10–15W & giảm nhiệt tức thì.")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { zen.boostEnabled ?? viewModel.cpuBoostDraft },
                                        set: { viewModel.setZenPMBoost($0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                    .disabled(!isCustomActive || !zen.helperAvailable)
                                }

                                HStack {
                                    Text("EPP của sub-profile")
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                    Text("\(Int(viewModel.cpuEPPDraft.rounded()))")
                                        .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(LegionTheme.quiet)
                                    Text("(0–255)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Slider(
                                    value: $viewModel.cpuEPPDraft,
                                    in: 0...255,
                                    step: 1,
                                    onEditingChanged: { editing in
                                        viewModel.isDraggingEPP = editing
                                        if editing {
                                            viewModel.eppDirty = true
                                        } else if isCustomActive {
                                            viewModel.setZenPMEPP(Int(viewModel.cpuEPPDraft.rounded()))
                                        }
                                    }
                                )
                                .disabled(!isCustomActive || !zen.helperAvailable)

                                HStack(spacing: 6) {
                                    Text("Mốc nhanh:")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    ForEach([("Hiệu năng 32", 32), ("Cân bằng 128", 128), ("Mát 192", 192), ("Siêu mát 220", 220)], id: \.1) { label, val in
                                        let active = isCustomActive && zen.epp == val
                                        Button(label) {
                                            viewModel.setZenPMEPP(val)
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(active ? LegionTheme.quiet : nil)
                                        .controlSize(.mini)
                                        .disabled(!isCustomActive || !zen.helperAvailable)
                                    }
                                    Spacer()
                                }
                            }
                        }

                        Divider()

                        HStack(spacing: 6) {
                            Button {
                                newProfileName = ""
                                showCreateProfileAlert = true
                            } label: {
                                Label("Tạo mới / Nhân bản", systemImage: "plus")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                renameProfileName = viewModel.selectedCustomProfile?.name ?? ""
                                showRenameProfileAlert = true
                            } label: {
                                Label("Đổi tên", systemImage: "pencil")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(viewModel.selectedCustomProfile == nil)

                            Button {
                                if let id = viewModel.selectedCustomProfile?.id {
                                    viewModel.deleteCustomProfile(id: id)
                                }
                            } label: {
                                Label("Xóa", systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(viewModel.customProfiles.count <= 1)

                            Button("Khôi phục mẫu") {
                                viewModel.restoreBuiltInProfiles()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Spacer()

                            Button("Lưu thay đổi") {
                                viewModel.saveCurrentDraftsToSelectedProfile()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(viewModel.selectedCustomProfile == nil)

                            Button {
                                viewModel.applyFullCustomProfile()
                            } label: {
                                Label("Áp dụng Profile", systemImage: "bolt.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(LegionTheme.custom)
                            .controlSize(.small)
                            .disabled(viewModel.selectedCustomProfile == nil)
                        }
                    }
                }

                // CPU Power Limits
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            SectionHeader("Giới hạn công suất CPU (PL1 / PL2)", icon: "bolt.badge.clock", subtitle: "Áp dụng cho \(viewModel.snapshot.gpu.cpuName) qua EC/IdeaVPC")
                            if limits.isModified {
                                Text("Tùy chỉnh")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(LegionTheme.batteryWarn.opacity(0.18)))
                                    .foregroundStyle(LegionTheme.batteryWarn)
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("CPU Sustained Power (PL1 / SPL)")
                                    .font(.system(size: 12, weight: .semibold))
                                Spacer()
                                Text("\(Int(viewModel.sustainedWattsDraft.rounded())) W")
                                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                                    .foregroundStyle(LegionTheme.quiet)
                                Text("(\(limits.sustainedRange.min)–\(limits.sustainedRange.max)W)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Slider(
                                value: $viewModel.sustainedWattsDraft,
                                in: Double(limits.sustainedRange.min)...Double(limits.sustainedRange.max),
                                onEditingChanged: { editing in
                                    viewModel.isDraggingPowerLimits = editing
                                    if editing {
                                        viewModel.powerLimitsDirty = true
                                    }
                                }
                            )
                            .disabled(!viewModel.featureAvailable("CPUSustainedPower"))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("CPU Boost Power (PL2 / fPPT)")
                                    .font(.system(size: 12, weight: .semibold))
                                Spacer()
                                Text("\(Int(viewModel.boostWattsDraft.rounded())) W")
                                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                                    .foregroundStyle(LegionTheme.performance)
                                Text("(\(limits.boostRange.min)–\(limits.boostRange.max)W)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Slider(
                                value: $viewModel.boostWattsDraft,
                                in: Double(limits.boostRange.min)...Double(limits.boostRange.max),
                                onEditingChanged: { editing in
                                    viewModel.isDraggingPowerLimits = editing
                                    if editing {
                                        viewModel.powerLimitsDirty = true
                                    }
                                }
                            )
                            .disabled(!viewModel.featureAvailable("CPUBoostPower"))
                        }

                        HStack {
                            Text("Hiện tại: Sustained \(limits.sustainedWatts.map { "\($0)W" } ?? "—") · Boost \(limits.boostWatts.map { "\($0)W" } ?? "—")")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Mặc định (Reset)") {
                                viewModel.resetPowerLimits()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!viewModel.featureAvailable("CPUPowerReset"))

                            Button("Áp dụng") {
                                viewModel.applyPowerLimits()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(!viewModel.featureAvailable("CPUSustainedPower") && !viewModel.featureAvailable("CPUBoostPower"))
                        }

                        let cpuExtDefs: [(key: String, label: String, unit: String, color: Color)] = [
                            ("CPUPeakPower", "CPU Peak Power (PL3 / pPPT)", "W", LegionTheme.custom),
                            ("CPUTempLimit", "Giới hạn nhiệt CPU", "°C", LegionTheme.batteryWarn),
                            ("APUsPPTPower", "APU sPPT Power", "W", LegionTheme.accentCyan),
                            ("CPUCrossLoadPower", "CPU Cross-Loading Power", "W", LegionTheme.batteryWarn)
                        ]
                        let activeCPUExt = cpuExtDefs.filter { limits.extendedRanges[$0.key] != nil }
                        if !activeCPUExt.isEmpty {
                            Divider()
                            ForEach(activeCPUExt, id: \.key) { item in
                                if let range = limits.extendedRanges[item.key] {
                                    extendedLimitSlider(
                                        key: item.key,
                                        title: item.label,
                                        unit: item.unit,
                                        range: range,
                                        tint: item.color
                                    )
                                }
                            }
                            HStack {
                                Spacer()
                                Button("Áp dụng CPU mở rộng") {
                                    viewModel.applyExtendedLimits(activeCPUExt.map(\.key))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LegionTheme.custom)
                                .controlSize(.small)
                                .disabled(vpc.smartFanMode != .custom)
                            }
                        }
                    }
                }

                // GPU Custom Mode Power & Temp Limits
                let gpuExtDefs: [(key: String, label: String, unit: String, color: Color)] = [
                    ("GPUcTGPPower", "GPU Configurable TGP (cTGP)", "W", LegionTheme.custom),
                    ("GPUPPABPower", "GPU Dynamic Boost (PPAB)", "W", LegionTheme.performance),
                    ("GPUTempLimit", "Giới hạn nhiệt GPU", "°C", LegionTheme.batteryWarn)
                ]
                let activeGPUExt = gpuExtDefs.filter { limits.extendedRanges[$0.key] != nil }
                if !activeGPUExt.isEmpty {
                    LegionCard(padding: 15) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                SectionHeader("Giới hạn GPU (\(viewModel.snapshot.gpu.dgpuName) — Custom Mode)", icon: "display", subtitle: "Điều khiển qua LENOVO_GPU_METHOD (chỉ khả dụng ở chế độ Tùy chỉnh 0xFF)")
                                if vpc.smartFanMode != .custom {
                                    Text("Bật Tùy chỉnh")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(LegionTheme.custom.opacity(0.16)))
                                        .foregroundStyle(LegionTheme.custom)
                                }
                            }
                            ForEach(activeGPUExt, id: \.key) { item in
                                if let range = limits.extendedRanges[item.key] {
                                    extendedLimitSlider(
                                        key: item.key,
                                        title: item.label,
                                        unit: item.unit,
                                        range: range,
                                        tint: item.color
                                    )
                                }
                            }
                            HStack {
                                Spacer()
                                Button("Áp dụng GPU") {
                                    viewModel.applyExtendedLimits(activeGPUExt.map(\.key))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LegionTheme.custom)
                                .controlSize(.small)
                                .disabled(vpc.smartFanMode != .custom)
                            }
                        }
                    }
                }

                // Custom Fan Curve & Full Speed
                if vpc.customModeSupported {
                    LegionCard(padding: 15) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                SectionHeader("Quạt tùy chỉnh (Custom Fan Curve)", icon: "fan.fill", subtitle: "Chỉ áp dụng khi ở chế độ Tùy chỉnh (0xFF) · 10 mốc tốc độ 0–10")
                                Toggle("Tối đa", isOn: Binding(
                                    get: { vpc.fanFullSpeed },
                                    set: { viewModel.setFanFullSpeed($0) }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .disabled(!viewModel.featureAvailable("FanFullSpeed"))
                            }

                            HStack(spacing: 8) {
                                Text("Mẫu nhanh:")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Button("Êm ái") {
                                    viewModel.selectFanCurvePreset(CustomPowerProfile.quietFanCurve)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Button("Mặc định") {
                                    viewModel.selectFanCurvePreset(CustomPowerProfile.defaultFanCurve)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Button("Mát tối đa") {
                                    viewModel.selectFanCurvePreset(CustomPowerProfile.coolFanCurve)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                Spacer()
                                Button("Áp dụng đường quạt") {
                                    viewModel.applyCustomFanCurve()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(LegionTheme.custom)
                                .controlSize(.small)
                                .disabled(!viewModel.featureAvailable("CustomFanTable") || vpc.fanFullSpeed)
                            }

                            let curve = viewModel.fanCurveDraft.count == 10 ? viewModel.fanCurveDraft : CustomPowerProfile.defaultFanCurve
                            HStack(alignment: .bottom, spacing: 6) {
                                ForEach(0..<10, id: \.self) { idx in
                                    let val = curve[idx]
                                    let floor = CustomPowerProfile.minFanFloor[idx]
                                    VStack(spacing: 4) {
                                        Text("\(val)")
                                            .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                            .foregroundStyle(LegionTheme.custom)
                                        ZStack(alignment: .bottom) {
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(Color.primary.opacity(0.06))
                                                .frame(width: 24, height: 70)
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(LegionTheme.custom.gradient)
                                                .frame(width: 24, height: max(4, CGFloat(val) * 7.0))
                                        }
                                        HStack(spacing: 2) {
                                            Button("-") {
                                                viewModel.setFanCurvePoint(index: idx, level: val - 1)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                            .disabled(val <= floor || vpc.fanFullSpeed)
                                            Button("+") {
                                                viewModel.setFanCurvePoint(index: idx, level: val + 1)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                            .disabled(val >= 10 || vpc.fanFullSpeed)
                                        }
                                        Text("P\(idx + 1)")
                                            .font(.system(size: 9.5).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.top, 4)

                            if vpc.smartFanMode != .custom {
                                Text("Mẹo: chuyển sang chế độ Tùy chỉnh (Custom 0xFF) phía trên để mở khóa Quạt tối đa, GPU TGP và đường quạt 10 điểm.")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // Battery Care & Always-On USB
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Chăm sóc pin & Nguồn USB", icon: "battery.100percent.bolt")

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            QuickToggleTile(
                                title: "Bảo vệ pin (Conservation Mode)",
                                subtitle: vpc.conservationMode ? "Giới hạn mức sạc để tăng tuổi thọ pin" : "Cho phép sạc đầy 100%",
                                icon: "shield.lefthalf.filled",
                                isOn: vpc.conservationMode,
                                isAvailable: viewModel.featureAvailable("ConservationMode"),
                                accent: LegionTheme.batteryGood
                            ) {
                                viewModel.setConservationMode(!vpc.conservationMode)
                            }

                            QuickToggleTile(
                                title: "Sạc nhanh (Rapid Charge)",
                                subtitle: vpc.rapidChargeMode ? "Đang bật sạc nhanh công suất cao" : "Sạc tiêu chuẩn, ít nóng pin",
                                icon: "bolt.fill",
                                isOn: vpc.rapidChargeMode,
                                isAvailable: viewModel.featureAvailable("RapidChargeMode"),
                                accent: LegionTheme.batteryWarn
                            ) {
                                viewModel.setRapidChargeMode(!vpc.rapidChargeMode)
                            }
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Always-On USB")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Cấp nguồn cổng USB sau máy ngay cả khi tắt / ngủ")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: Binding(
                                get: { vpc.alwaysOnUSBState },
                                set: { viewModel.setAlwaysOnUSBState($0) }
                            )) {
                                ForEach(AlwaysOnUSBState.allCases) { state in
                                    Text(state.displayNameVI).tag(state)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                            .disabled(!viewModel.featureAvailable("AlwaysOnUSBState"))
                        }

                        Divider()

                        HStack(spacing: 16) {
                            Label("\(bat.percent)% (\(String(bat.currentCapacityMah)) mAh)", systemImage: "battery.100percent")
                            Label(String(format: "Điện áp: %.2fV", Double(bat.voltageMV) / 1000.0), systemImage: "waveform.path.ecg")
                            Label(String(format: "Nhiệt pin: %.1f°C", bat.temperatureC), systemImage: "thermometer.medium")
                            Label("Chu kỳ: \(bat.cycleCount)", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(18)
        }
        .sheet(isPresented: $showCustomModeSheet) {
            CustomModeSheetView(viewModel: viewModel)
        }
        .alert("Tạo profile macOS mới", isPresented: $showCreateProfileAlert) {
            TextField("Ví dụ: Học bài ban đêm", text: $newProfileName)
            Button("Hủy", role: .cancel) {}
            Button("Tạo (nhân bản cấu hình hiện tại)") {
                viewModel.createCustomProfile(name: newProfileName, duplicateCurrent: true)
            }
        } message: {
            Text("Profile mới sẽ lưu các thông số TDP, quạt, Boost, EPP hiện tại riêng trên macOS (không ảnh hưởng Windows).")
        }
        .alert("Đổi tên profile", isPresented: $showRenameProfileAlert) {
            TextField("Tên profile mới", text: $renameProfileName)
            Button("Hủy", role: .cancel) {}
            Button("Lưu tên") {
                if let id = viewModel.selectedCustomProfile?.id {
                    viewModel.renameCustomProfile(id: id, newName: renameProfileName)
                }
            }
        }
    }

    @ViewBuilder
    private func extendedLimitSlider(key: String, title: String, unit: String, range: PowerLimitRange, tint: Color) -> some View {
        let binding = Binding<Double>(
            get: {
                let raw = viewModel.extendedDrafts[key] ?? Double(limits.extendedValues[key] ?? range.min)
                return min(Double(range.max), max(Double(range.min), raw))
            },
            set: { newVal in
                viewModel.extendedDrafts[key] = newVal
                viewModel.extendedDirty.insert(key)
            }
        )
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(Int(binding.wrappedValue.rounded())) \(unit)")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(tint)
                Text("(\(range.min)–\(range.max)\(unit))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: binding,
                in: Double(range.min)...Double(range.max),
                step: Double(max(1, range.step))
            )
            .disabled(!viewModel.featureAvailable(key))
        }
    }
}
