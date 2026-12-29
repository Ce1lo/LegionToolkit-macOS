import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: LegionViewModel
    let openDashboard: () -> Void
    let quitApp: () -> Void

    private var quickPresets: [DisplayPreset] {
        let all = viewModel.snapshot.display.presets
        if !all.isEmpty {
            return Array(all.prefix(8))
        }
        return DisplayPreset.standardLegionPresets
    }

    private var refreshRateOptions: [Int] {
        let rates = viewModel.snapshot.display.availableRefreshRates
        if !rates.isEmpty {
            return rates
        }
        if let cur = viewModel.snapshot.display.currentMode?.refreshRate, cur > 0 {
            return [cur]
        }
        return [60]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection
            powerModeSection
            if viewModel.snapshot.ideaVPC.smartFanMode == .custom {
                customSubProfileSection
            } else if viewModel.snapshot.zenPM.connected {
                zenTelemetryStrip
            }
            displaySection
            quickTogglesGrid

            if let toast = viewModel.toastMessage {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(viewModel.toastIsError ? LegionTheme.thermalHot : LegionTheme.batteryGood)
                    Text(toast)
                        .font(.system(size: 11))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((viewModel.toastIsError ? LegionTheme.thermalHot : LegionTheme.batteryGood).opacity(0.12))
                )
            }

            Divider()
                .padding(.vertical, 1)

            footerSection
        }
        .padding(14)
        .frame(width: 364)
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                HStack(spacing: 7) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [LegionTheme.quiet, LegionTheme.accentCyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    VStack(alignment: .leading, spacing: 0) {
                        Text(viewModel.snapshot.ideaVPC.hardwareProfile.isEmpty ? "Lenovo Legion" : viewModel.snapshot.ideaVPC.hardwareProfile)
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(1)
                        Text(viewModel.snapshot.battery.stateDescriptionVI + " · \(viewModel.snapshot.battery.percent)%")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    viewModel.refreshAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Làm mới thông số")
            }

            // Live telemetry pill badges
            HStack(spacing: 6) {
                StatPill(
                    icon: viewModel.snapshot.battery.externalConnected ? "bolt.fill" : "battery.75percent",
                    value: viewModel.activeBatteryWattsLabel,
                    tint: viewModel.snapshot.battery.externalConnected ? LegionTheme.batteryGood : LegionTheme.batteryColor(viewModel.snapshot.battery.percent)
                )
                StatPill(
                    icon: "cpu",
                    value: viewModel.snapshot.ideaVPC.cpuTempC.map { "\($0)°C" } ?? "—",
                    tint: viewModel.snapshot.ideaVPC.cpuTempC.map { LegionTheme.tempColor(Double($0)) } ?? .secondary
                )
                StatPill(
                    icon: "display",
                    value: viewModel.snapshot.ideaVPC.gpuTempC.map { "\($0)°C" } ?? "—",
                    tint: viewModel.snapshot.ideaVPC.gpuTempC.map { LegionTheme.tempColor(Double($0)) } ?? .secondary
                )
                StatPill(
                    icon: "fan.fill",
                    value: viewModel.maxFanRPM.map { String(format: "%.1fk", Double($0) / 1000.0) } ?? "—",
                    tint: .secondary
                )
            }
        }
    }

    private var powerModeSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Chế độ hiệu năng")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(SmartFanMode.allCases) { mode in
                    let isSelected = viewModel.snapshot.ideaVPC.smartFanMode == mode
                    Button {
                        viewModel.setSmartFanMode(mode)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(mode.displayNameVI)
                                .font(.system(size: 11.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSelected ? mode.accentColor : Color.primary.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(isSelected ? mode.accentColor.opacity(0.8) : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.snapshot.ideaVPC.connected)
                }
            }
        }
    }

    private var customSubProfileSection: some View {
        let zen = viewModel.snapshot.zenPM
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Sub-Profile Custom Mode (0xFF)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LegionTheme.custom)
                Spacer()
                if zen.connected {
                    let pkgTxt = zen.packagePowerWatts.map { String(format: "%.1fW", $0) } ?? "—"
                    let boostTxt = zen.boostEnabled == true ? "Boost" : "Mát"
                    Text("\(boostTxt) · EPP \(zen.epp) · \(pkgTxt)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                Menu {
                    ForEach(viewModel.customProfiles) { profile in
                        let isCur = viewModel.selectedCustomProfileID == profile.id
                        Button {
                            viewModel.applyCustomProfile(profile)
                        } label: {
                            HStack {
                                Text("\(profile.name) — \(profile.summaryLabel)")
                                if isCur {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.selectedCustomProfile?.icon ?? "slider.horizontal.3")
                            .font(.system(size: 11))
                            .foregroundStyle(LegionTheme.custom)
                        Text(viewModel.selectedCustomProfile?.name ?? "Chọn sub-profile")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LegionTheme.custom.opacity(0.10))
                )

                let boostOn = zen.boostEnabled ?? viewModel.cpuBoostDraft
                Button {
                    viewModel.setZenPMBoost(!boostOn)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: boostOn ? "bolt.fill" : "snowflake")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(boostOn ? "Boost" : "Mát")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(boostOn ? Color.white : LegionTheme.quiet)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(boostOn ? LegionTheme.performance : LegionTheme.quiet.opacity(0.16))
                    )
                }
                .buttonStyle(.plain)
                .disabled(!zen.connected || !zen.helperAvailable)
                .help("Bật / tắt Turbo Boost nhanh trong Custom Mode (0xFF)")
            }
        }
    }

    private var zenTelemetryStrip: some View {
        let zen = viewModel.snapshot.zenPM
        let pkgTxt = zen.packagePowerWatts.map { String(format: "Pkg %.1fW", $0) } ?? "Pkg —"
        let boostTxt = zen.boostEnabled == true ? "Boost Bật" : (zen.boostEnabled == false ? "Boost Tắt" : "Boost —")
        return HStack(spacing: 6) {
            Image(systemName: "cpu")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Ryzen chuẩn theo chế độ:")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(boostTxt) · EPP \(zen.epp) · \(pkgTxt)")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Màn hình & HiDPI")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let cur = viewModel.snapshot.display.currentMode {
                    Text("\(cur.displayBadge) · \(cur.refreshRate)Hz")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                Menu {
                    ForEach(quickPresets) { preset in
                        let isCur = viewModel.snapshot.display.currentMode?.width == preset.width
                            && viewModel.snapshot.display.currentMode?.height == preset.height
                            && viewModel.snapshot.display.currentMode?.isHiDPI == preset.isHiDPI
                        Button {
                            viewModel.setDisplayPreset(preset)
                        } label: {
                            HStack {
                                Text(preset.label)
                                if isCur {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.on.rectangle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(viewModel.snapshot.display.currentMode?.displayBadge ?? "Chọn độ phân giải")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

                // Dynamic refresh rate segmented toggle
                HStack(spacing: 2) {
                    ForEach(refreshRateOptions, id: \.self) { hz in
                        let active = viewModel.snapshot.display.currentMode?.refreshRate == hz
                        Button {
                            viewModel.setRefreshRate(hz)
                        } label: {
                            Text("\(hz)Hz")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(active ? Color.white : Color.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(active ? Color.accentColor : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }

            // Overdrive quick row
            QuickToggleTile(
                title: "Display Overdrive",
                subtitle: viewModel.snapshot.ideaVPC.displayOverDrive ? "Giảm bóng mờ (Bật)" : "Tắt",
                icon: "sparkles.tv",
                isOn: viewModel.snapshot.ideaVPC.displayOverDrive,
                isAvailable: viewModel.featureAvailable("DisplayOverDrive"),
                accent: LegionTheme.accentCyan
            ) {
                viewModel.setDisplayOverDrive(!viewModel.snapshot.ideaVPC.displayOverDrive)
            }
        }
    }

    private var quickTogglesGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
            QuickToggleTile(
                title: "Bảo vệ pin",
                subtitle: viewModel.snapshot.ideaVPC.conservationMode ? "Đang bật" : "Sạc đầy",
                icon: "battery.100percent.bolt",
                isOn: viewModel.snapshot.ideaVPC.conservationMode,
                isAvailable: viewModel.featureAvailable("ConservationMode"),
                accent: LegionTheme.batteryGood
            ) {
                viewModel.setConservationMode(!viewModel.snapshot.ideaVPC.conservationMode)
            }

            QuickToggleTile(
                title: "Sạc nhanh",
                subtitle: "Rapid Charge",
                icon: "bolt.fill",
                isOn: viewModel.snapshot.ideaVPC.rapidChargeMode,
                isAvailable: viewModel.featureAvailable("RapidChargeMode"),
                accent: LegionTheme.batteryWarn
            ) {
                viewModel.setRapidChargeMode(!viewModel.snapshot.ideaVPC.rapidChargeMode)
            }

            QuickToggleTile(
                title: "Fn Lock",
                subtitle: viewModel.snapshot.ideaVPC.fnLockMode ? "F1–F12" : "Phím tắt",
                icon: "fn",
                isOn: viewModel.snapshot.ideaVPC.fnLockMode,
                isAvailable: viewModel.featureAvailable("FnlockMode"),
                accent: LegionTheme.quiet
            ) {
                viewModel.setFnLock(!viewModel.snapshot.ideaVPC.fnLockMode)
            }

            QuickToggleTile(
                title: "Khóa Touchpad",
                subtitle: viewModel.snapshot.ideaVPC.touchpadLock ? "Đang khóa" : "Đang mở",
                icon: "hand.draw",
                isOn: viewModel.snapshot.ideaVPC.touchpadLock,
                isAvailable: viewModel.featureAvailable("TouchpadLock"),
                accent: LegionTheme.performance
            ) {
                viewModel.setTouchpadLock(!viewModel.snapshot.ideaVPC.touchpadLock)
            }

            QuickToggleTile(
                title: "Đảo cuộn chuột",
                subtitle: viewModel.snapshot.utilities.mouseScrollFlipBuiltIn
                    ? "Tích hợp"
                    : (viewModel.snapshot.utilities.mouseScrollFlipRunning ? "Đang chạy" : "Tắt"),
                icon: "computermouse",
                isOn: viewModel.snapshot.utilities.mouseScrollFlipRunning,
                isAvailable: true,
                accent: LegionTheme.accentCyan
            ) {
                viewModel.setMouseScrollFlipEnabled(!viewModel.snapshot.utilities.mouseScrollFlipRunning)
            }

            QuickToggleTile(
                title: "Chống ngủ",
                subtitle: "Caffeinate",
                icon: "cup.and.saucer.fill",
                isOn: viewModel.snapshot.utilities.caffeinateActive,
                isAvailable: true,
                accent: LegionTheme.batteryWarn
            ) {
                viewModel.setCaffeinateEnabled(!viewModel.snapshot.utilities.caffeinateActive)
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Button {
                openDashboard()
            } label: {
                Label("Mở bảng điều khiển…", systemImage: "macwindow")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer()

            Button("Thoát") {
                quitApp()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
