import SwiftUI

struct KeyboardTab: View {
    @ObservedObject var viewModel: LegionViewModel

    @State private var selectedColors: [Color] = [
        LegionTheme.quiet,
        LegionTheme.quiet,
        LegionTheme.quiet,
        LegionTheme.quiet
    ]
    @State private var didSyncColors = false

    private var kb: KeyboardBacklightState { viewModel.snapshot.keyboard }
    private var vpc: IdeaVPCSnapshot { viewModel.snapshot.ideaVPC }

    private var useVPCWhiteBacklight: Bool {
        viewModel.featureAvailable("BacklightLevel") && (!kb.deviceDetected || kb.isWhiteOnlyFallback)
    }

    private var activeBrightnessLevel: Int {
        useVPCWhiteBacklight ? (vpc.kbdBacklightLevel ?? kb.brightness) : kb.brightness
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Keyboard Backlight Control (WMI / ACPI White or ITE 4-Zone RGB 0xCC)
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SectionHeader(
                                useVPCWhiteBacklight ? "Đèn nền bàn phím trắng (WMI / ACPI)" : "Đèn nền bàn phím (\(kb.productName))",
                                icon: "keyboard.badge.ellipsis",
                                subtitle: useVPCWhiteBacklight
                                    ? "Điều khiển qua IdeaVPC BacklightLevel (\(vpc.features["BacklightLevel"]?.backend ?? "WMI Lighting"))"
                                    : String(format: "HID %04X:%04X · UsagePage 0x%04X / Usage 0x%02X", kb.vendorID, kb.productID, kb.usagePage, kb.usage)
                            )
                            Spacer()
                            Button {
                                viewModel.refreshKeyboardBacklight()
                            } label: {
                                Label("Quét lại", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        // Device status banner
                        HStack(spacing: 8) {
                            Image(systemName: useVPCWhiteBacklight ? "checkmark.seal.fill" : statusIcon)
                                .foregroundStyle(useVPCWhiteBacklight ? LegionTheme.batteryGood : statusTint)
                            Text(
                                useVPCWhiteBacklight
                                ? "Đã kết nối điều khiển đèn nền trắng qua IdeaVPC (\(vpc.features["BacklightLevel"]?.backend ?? "WMI Lighting"))."
                                : kb.statusMessage
                            )
                                .font(.system(size: 11.5))
                                .foregroundStyle(.primary)
                            Spacer()
                            if !useVPCWhiteBacklight && kb.permissionDenied {
                                Button("Mở Input Monitoring…") {
                                    viewModel.openInputMonitoringSettings()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                            }
                        }
                        .padding(9)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill((useVPCWhiteBacklight ? LegionTheme.batteryGood : statusTint).opacity(0.11))
                        )

                        // Brightness Levels
                        HStack {
                            Text("Mức độ sáng")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach([(0, "Tắt"), (1, "Thấp"), (2, "Cao")], id: \.0) { level, label in
                                    let active = activeBrightnessLevel == level
                                    Button {
                                        viewModel.setKeyboardBrightness(level)
                                    } label: {
                                        Text(label)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(active ? .white : .primary)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!useVPCWhiteBacklight && (!kb.deviceDetected || kb.isWhiteOnlyFallback))
                                }
                            }
                        }

                        // Backlight Mode
                        if !kb.isWhiteOnlyFallback {
                            Divider()

                            HStack {
                                Text("Hiệu ứng LED")
                                    .font(.system(size: 12, weight: .semibold))
                                Spacer()
                                HStack(spacing: 6) {
                                    ForEach(KeyboardBacklightMode.allCases) { mode in
                                        let active = kb.mode == mode
                                        Button {
                                            viewModel.setKeyboardMode(mode, zones: currentRGBValues(), brightness: kb.brightness)
                                        } label: {
                                            Text(mode.displayNameVI)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(active ? .white : .primary)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                                                )
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(!kb.deviceDetected)
                                    }
                                }
                            }

                            // 4-Zone RGB Pickers
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Màu 4 vùng bàn phím")
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                    // Quick presets
                                    HStack(spacing: 6) {
                                        presetDot("Trắng", .white)
                                        presetDot("Legion Blue", .legionBlue)
                                        presetDot("Legion Red", .legionRed)
                                        presetDot("Cyan", .cyan)
                                    }
                                }

                                HStack(spacing: 10) {
                                    ForEach(0..<4, id: \.self) { idx in
                                        VStack(spacing: 6) {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(selectedColors[idx])
                                                .frame(height: 18)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                                                )
                                            ColorPicker("Vùng \(idx + 1)", selection: $selectedColors[idx], supportsOpacity: false)
                                                .font(.system(size: 10.5))
                                                .labelsHidden()
                                            Text("Vùng \(idx + 1)")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(8)
                                        .frame(maxWidth: .infinity)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(Color.primary.opacity(0.04))
                                        )
                                    }
                                }

                                HStack {
                                    if let hex = kb.rawReportHex, !hex.isEmpty {
                                        Text("Report: \(hex)")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button("Áp dụng màu 4 vùng") {
                                        viewModel.setKeyboardMode(kb.mode == .off ? .staticColor : kb.mode, zones: currentRGBValues(), brightness: max(1, kb.brightness))
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(!kb.deviceDetected)
                                }
                            }
                        } else if !useVPCWhiteBacklight {
                            Text("Hiện chỉ phát hiện ma trận phím ITE 048D:C102 (không phải bộ điều khiển RGB 4 vùng 048D:C975). Bạn vẫn có thể bấm Fn + Space để đổi đèn; nếu thiếu 048D:C975 sau reboot, hãy thử EC Reset (tắt máy, rút sạc, giữ nút nguồn 60 giây).")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Keyboard & Input Hardware Locks
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Khóa phím & Thiết bị ngoại vi", icon: "switch.2")

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            QuickToggleTile(
                                title: "Fn Lock",
                                subtitle: vpc.fnLockMode ? "Ưu tiên F1–F12" : "Ưu tiên phím chức năng Legion",
                                icon: "fn",
                                isOn: vpc.fnLockMode,
                                isAvailable: viewModel.featureAvailable("FnlockMode"),
                                accent: LegionTheme.quiet
                            ) {
                                viewModel.setFnLock(!vpc.fnLockMode)
                            }

                            QuickToggleTile(
                                title: "Khóa phím Windows / Cmd",
                                subtitle: vpc.winKeyLock ? "Đang khóa khi chơi game" : "Hoạt động bình thường",
                                icon: "command",
                                isOn: vpc.winKeyLock,
                                isAvailable: viewModel.featureAvailable("WinKeyLock"),
                                accent: LegionTheme.performance
                            ) {
                                viewModel.setWinKeyLock(!vpc.winKeyLock)
                            }

                            QuickToggleTile(
                                title: "Khóa Touchpad",
                                subtitle: vpc.touchpadLock ? "Đã tắt bàn di chuột" : "Đang bật bàn di chuột",
                                icon: "hand.draw",
                                isOn: vpc.touchpadLock,
                                isAvailable: viewModel.featureAvailable("TouchpadLock"),
                                accent: LegionTheme.performance
                            ) {
                                viewModel.setTouchpadLock(!vpc.touchpadLock)
                            }

                            QuickToggleTile(
                                title: "Đảo cuộn chuột ngoài",
                                subtitle: viewModel.snapshot.utilities.mouseScrollFlipBuiltIn
                                    ? "Tích hợp trong app: Bật"
                                    : (viewModel.snapshot.utilities.mouseScrollFlipRunning ? "LaunchAgent dự phòng: Bật" : "Tắt"),
                                icon: "computermouse",
                                isOn: viewModel.snapshot.utilities.mouseScrollFlipRunning,
                                isAvailable: true,
                                accent: LegionTheme.accentCyan
                            ) {
                                viewModel.setMouseScrollFlipEnabled(!viewModel.snapshot.utilities.mouseScrollFlipRunning)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .onAppear {
            if !didSyncColors {
                selectedColors = kb.zones.map { $0.swiftUIColor }
                didSyncColors = true
            }
        }
        .onChange(of: kb.zones) { _, newZones in
            if newZones.count == 4 {
                selectedColors = newZones.map { $0.swiftUIColor }
            }
        }
    }

    private var statusIcon: String {
        if !kb.deviceDetected { return "exclamationmark.triangle.fill" }
        if kb.permissionDenied { return "lock.shield.fill" }
        if kb.canOpenHID { return "checkmark.circle.fill" }
        return "info.circle.fill"
    }

    private var statusTint: Color {
        if !kb.deviceDetected { return LegionTheme.batteryWarn }
        if kb.permissionDenied { return LegionTheme.thermalHot }
        if kb.canOpenHID { return LegionTheme.batteryGood }
        return LegionTheme.quiet
    }

    private func currentRGBValues() -> [RGBColorValue] {
        selectedColors.map { color in
            RGBColorValue(nsColor: NSColor(color))
        }
    }

    private func presetDot(_ title: String, _ value: RGBColorValue) -> some View {
        Button {
            let c = value.swiftUIColor
            selectedColors = [c, c, c, c]
            viewModel.setKeyboardMode(kb.mode == .off ? .staticColor : kb.mode, zones: Array(repeating: value, count: 4), brightness: max(1, kb.brightness))
        } label: {
            Circle()
                .fill(value.swiftUIColor)
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(title)
        .disabled(!kb.deviceDetected)
    }
}
