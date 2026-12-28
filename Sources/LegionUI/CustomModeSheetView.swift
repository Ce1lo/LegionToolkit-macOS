import SwiftUI

struct CustomModeSheetView: View {
    @ObservedObject var viewModel: LegionViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showCreateAlert = false
    @State private var showRenameAlert = false
    @State private var profileNameInput = ""

    private var vpc: IdeaVPCSnapshot { viewModel.snapshot.ideaVPC }
    private var zen: ZenPMSnapshot { viewModel.snapshot.zenPM }
    private var limits: PowerLimitState { vpc.powerLimits }
    private var isCustomActive: Bool { vpc.smartFanMode == .custom }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LegionTheme.custom)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LegionTheme.custom.opacity(0.15)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Cấu hình chi tiết Sub-Profile Custom Mode (0xFF)")
                            .font(.system(size: 16, weight: .bold))
                        Text(isCustomActive ? "Đang ở Custom (0xFF)" : "Chưa bật Custom")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill((isCustomActive ? LegionTheme.custom : LegionTheme.batteryWarn).opacity(0.18)))
                            .foregroundStyle(isCustomActive ? LegionTheme.custom : LegionTheme.batteryWarn)
                    }
                    HStack(spacing: 12) {
                        Label("CPU: \(vpc.cpuTempC.map { "\($0)°C" } ?? "—")", systemImage: "cpu")
                        Label("GPU: \(vpc.gpuTempC.map { "\($0)°C" } ?? "—")", systemImage: "display")
                        Label("F1: \(vpc.fan1RPM.map { "\($0) RPM" } ?? "—")", systemImage: "fan.fill")
                        Label("F2: \(vpc.fan2RPM.map { "\($0) RPM" } ?? "—")", systemImage: "fan.fill")
                    }
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            // Profile picker bar (macOS-only profiles)
            HStack(spacing: 8) {
                Text("Profile macOS:")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Picker("", selection: Binding(
                    get: { viewModel.selectedCustomProfileID ?? viewModel.customProfiles.first?.id ?? UUID() },
                    set: { viewModel.selectCustomProfile($0) }
                )) {
                    ForEach(viewModel.customProfiles) { profile in
                        Text("\(profile.name) (\(profile.summaryLabel))").tag(profile.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)

                Button {
                    profileNameInput = ""
                    showCreateAlert = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Tạo profile mới (nhân bản hiện tại)")

                Button {
                    profileNameInput = viewModel.selectedCustomProfile?.name ?? ""
                    showRenameAlert = true
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Đổi tên profile")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.03))

            Divider()

            // Body
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 0. Ryzen CPU (AMDZenPM) & Refresh Rate
                    LegionCard(padding: 15) {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader("CPU Ryzen (AMDZenPM) & Tần số quét", icon: "bolt.shield.fill", subtitle: "Cấu hình độc lập trên macOS — áp dụng trực tiếp khi chọn Profile")

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Turbo Boost (CPB)")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("Tắt để hạ nhiệt mạnh khi lướt web, văn phòng, nghe nhạc.")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: $viewModel.cpuBoostDraft)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .onChange(of: viewModel.cpuBoostDraft) { _, _ in
                                        viewModel.eppDirty = true
                                    }
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("EPP (Energy Performance Preference)")
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                    Text("\(Int(viewModel.cpuEPPDraft.rounded()))")
                                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                                        .foregroundStyle(LegionTheme.quiet)
                                    Text("(0–255)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Slider(value: $viewModel.cpuEPPDraft, in: 0...255, step: 1) { editing in
                                    viewModel.isDraggingEPP = editing
                                    if editing { viewModel.eppDirty = true }
                                }
                            }

                            HStack {
                                Text("Tần số quét màn hình kèm theo")
                                    .font(.system(size: 12, weight: .semibold))
                                Spacer()
                                Picker("", selection: $viewModel.profileRefreshRateDraft) {
                                    Text("Giữ nguyên").tag(Int?.none)
                                    ForEach(viewModel.snapshot.display.availableRefreshRates.isEmpty ? [60] : viewModel.snapshot.display.availableRefreshRates, id: \.self) { hz in
                                        Text("\(hz) Hz").tag(Int?.some(hz))
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 190)
                            }
                        }
                    }

                    // 1. CPU Card
                    LegionCard(padding: 15) {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader("CPU (\(viewModel.snapshot.gpu.cpuName))", icon: "cpu.fill", subtitle: "Công suất & ngưỡng nhiệt qua LENOVO_CPU_METHOD")

                            // Sustained (PL1 / SPL)
                            VStack(alignment: .leading, spacing: 5) {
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
                                        if editing { viewModel.powerLimitsDirty = true }
                                    }
                                )
                                .disabled(!viewModel.featureAvailable("CPUSustainedPower"))
                            }

                            // Boost (PL2 / fPPT)
                            VStack(alignment: .leading, spacing: 5) {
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
                                        if editing { viewModel.powerLimitsDirty = true }
                                    }
                                )
                                .disabled(!viewModel.featureAvailable("CPUBoostPower"))
                            }

                            Divider()

                            extendedRow(key: "CPUPeakPower", title: "CPU Peak Power (PL3 / pPPT)", unit: "W", tint: LegionTheme.custom, isOffset: false, pendingRebootIfMissing: true)
                            extendedRow(key: "CPUCrossLoadPower", title: "CPU Cross-Loading Power", unit: "W", tint: LegionTheme.batteryWarn, isOffset: false, pendingRebootIfMissing: true)
                            extendedRow(key: "CPUTempLimit", title: "Giới hạn nhiệt CPU", unit: "°C", tint: LegionTheme.batteryWarn, isOffset: false, pendingRebootIfMissing: true)
                            if limits.extendedRanges["APUsPPTPower"] != nil {
                                extendedRow(key: "APUsPPTPower", title: "APU sPPT Power", unit: "W", tint: LegionTheme.accentCyan, isOffset: false, pendingRebootIfMissing: false)
                            }
                        }
                    }

                    // 2. GPU Card
                    LegionCard(padding: 15) {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader("GPU (\(viewModel.snapshot.gpu.dgpuName))", icon: "display", subtitle: "TGP mở rộng, Dynamic Boost & ngưỡng nhiệt qua LENOVO_GPU_METHOD")

                            extendedRow(key: "GPUcTGPPower", title: "GPU Configurable TGP (cTGP)", unit: "W", tint: LegionTheme.custom, isOffset: true, pendingRebootIfMissing: false)
                            extendedRow(key: "GPUPPABPower", title: "GPU Dynamic Boost (PPAB)", unit: "W", tint: LegionTheme.performance, isOffset: false, pendingRebootIfMissing: false)
                            extendedRow(key: "GPUTempLimit", title: "Giới hạn nhiệt GPU", unit: "°C", tint: LegionTheme.batteryWarn, isOffset: false, pendingRebootIfMissing: true)
                        }
                    }

                    // 3. Fan Control Card
                    LegionCard(padding: 15) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                SectionHeader("Quạt (Custom Fan Control)", icon: "fan.fill", subtitle: "Chế độ quay tối đa & đường cong 10 mốc (0–10)")
                                Toggle("Quạt tối đa (Full Speed)", isOn: Binding(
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
                                if !viewModel.featureAvailable("CustomFanTable") {
                                    Text(isCustomActive ? "Driver chưa mở FanTable" : "Cần bật Custom (0xFF)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                                        .foregroundStyle(.secondary)
                                }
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
                            .padding(.top, 2)
                        }
                    }
                }
                .padding(18)
            }

            Divider()

            // Sticky footer bar
            HStack(spacing: 10) {
                Button("Đặt lại mẫu") {
                    viewModel.resetCustomProfileDrafts()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("Đóng") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button("Lưu vào Sub-Profile") {
                    viewModel.saveCurrentDraftsToSelectedProfile()
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.selectedCustomProfile == nil)

                Button {
                    viewModel.applyFullCustomProfile()
                } label: {
                    Label("Bật Custom (0xFF) & Áp dụng", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .tint(LegionTheme.custom)
                .disabled(!vpc.connected && !zen.connected)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 700, height: 680)
        .alert("Tạo profile macOS mới", isPresented: $showCreateAlert) {
            TextField("Tên profile mới", text: $profileNameInput)
            Button("Hủy", role: .cancel) {}
            Button("Tạo") {
                viewModel.createCustomProfile(name: profileNameInput, duplicateCurrent: true)
            }
        }
        .alert("Đổi tên profile", isPresented: $showRenameAlert) {
            TextField("Tên profile mới", text: $profileNameInput)
            Button("Hủy", role: .cancel) {}
            Button("Lưu") {
                if let id = viewModel.selectedCustomProfile?.id {
                    viewModel.renameCustomProfile(id: id, newName: profileNameInput)
                }
            }
        }
    }

    @ViewBuilder
    private func extendedRow(
        key: String,
        title: String,
        unit: String,
        tint: Color,
        isOffset: Bool,
        pendingRebootIfMissing: Bool
    ) -> some View {
        if let range = limits.extendedRanges[key] {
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
            let displayVal = Int(binding.wrappedValue.rounded())
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(isOffset ? "+\(displayVal) \(unit)" : "\(displayVal) \(unit)")
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(tint)
                    Text("(\(range.min)–\(range.max)\(unit))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    if !isCustomActive {
                        Text("Bật 0xFF")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .foregroundStyle(.secondary)
                    }
                }
                Slider(
                    value: binding,
                    in: Double(range.min)...Double(range.max),
                    step: Double(max(1, range.step))
                )
                .disabled(!viewModel.featureAvailable(key))
            }
        } else if pendingRebootIfMissing {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Chờ nạp kext mới sau reboot")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(LegionTheme.batteryWarn.opacity(0.16)))
                    .foregroundStyle(LegionTheme.batteryWarn)
            }
            .padding(.vertical, 3)
        }
    }
}
