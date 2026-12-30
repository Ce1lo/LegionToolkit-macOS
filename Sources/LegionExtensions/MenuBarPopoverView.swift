// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import SwiftUI

/// Rich v1-inspired MenuBar Popover built on top of ReYogaSMC's HardwareManager
/// and Legion Toolkit extensions (AMDZenPM, Display, ScrollFlip, Caffeinate).
struct LegionMenuBarPopoverView: View {
    @ObservedObject var manager: HardwareManager
    @ObservedObject private var zen = AMDZenPMManager.shared
    @ObservedObject private var display = DisplayManager.shared
    @ObservedObject private var util = SystemUtilitiesManager.shared

    let openDashboard: () -> Void
    let quitApp: () -> Void

    private static let quietBlue = Color(red: 0.22, green: 0.74, blue: 0.97)
    private static let balancedTeal = Color(red: 0.20, green: 0.83, blue: 0.60)
    private static let perfRed = Color(red: 0.94, green: 0.27, blue: 0.27)
    private static let customPurple = Color(red: 0.66, green: 0.33, blue: 0.97)
    private static let cyan = Color(red: 0.02, green: 0.71, blue: 0.83)
    private static let amber = Color(red: 0.96, green: 0.62, blue: 0.04)

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection
            if manager.hasPowerProfiles {
                powerModeSection
            }
            if manager.powerProfile == PowerProfileID.custom && zen.connected {
                customSubProfileSection
            }
            displaySection
            quickTogglesGrid
            Divider().padding(.vertical, 1)
            footerSection
        }
        .padding(14)
        .frame(width: 364)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            manager.refreshAll()
            display.refresh()
            zen.refresh()
            util.refreshLaunchAgentStatus()
        }
    }

    // MARK: - Header & Telemetry Pills

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                HStack(spacing: 7) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Self.quietBlue, Self.cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    VStack(alignment: .leading, spacing: 0) {
                        Text(manager.localizedModelName.isEmpty ? "Legion Toolkit" : manager.localizedModelName)
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(1)
                        Text(batterySubtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    manager.refreshAll()
                    display.refresh()
                    zen.refresh()
                    util.refreshLaunchAgentStatus()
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

            HStack(spacing: 6) {
                if zen.connected, let pkgW = zen.telemetry.packagePowerWatts {
                    statPill(icon: "bolt.fill", value: String(format: "%.1fW", pkgW), tint: Self.balancedTeal)
                }
                if manager.cpuTemp > 0 {
                    statPill(icon: "cpu", value: "\(Int(manager.cpuTemp.rounded()))°C", tint: tempColor(manager.cpuTemp))
                }
                if manager.gpuTemp > 0 {
                    statPill(icon: "display", value: "\(Int(manager.gpuTemp.rounded()))°C", tint: tempColor(manager.gpuTemp))
                }
                if manager.fan1RPM >= 0 {
                    let k = Double(manager.fan1RPM) / 1000.0
                    statPill(icon: "fan.fill", value: String(format: "%.1fk", k), tint: .secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var batterySubtitle: String {
        guard let live = manager.liveBattery else {
            return manager.isConnected ? "Đã kết nối driver" : "Chưa kết nối driver"
        }
        let pct = live.percent.map { "\($0)%" } ?? "—"
        return "\(localizedMessage(live.state)) · \(pct)"
    }

    private func tempColor(_ c: Double) -> Color {
        if c >= 85 { return Self.perfRed }
        if c >= 70 { return Self.amber }
        return Self.quietBlue
    }

    private func statPill(icon: String, value: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(tint.opacity(0.12)))
    }

    // MARK: - 2×2 Thermal Mode Grid

    private var powerModeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Chế độ hiệu năng")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if manager.fnQIncludesCustomMode && manager.supportsCustomThermalMode {
                    Text("Fn+Q gồm Custom")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Self.customPurple)
                }
            }

            let columns = [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)]
            LazyVGrid(columns: columns, spacing: 7) {
                modeButton(mode: PowerProfileID.quiet, title: "Yên tĩnh", icon: "leaf.fill", color: Self.quietBlue)
                modeButton(mode: PowerProfileID.balanced, title: "Cân bằng", icon: "speedometer", color: Self.balancedTeal)
                modeButton(mode: PowerProfileID.performance, title: "Hiệu năng", icon: "flame.fill", color: Self.perfRed)
                if manager.supportsCustomThermalMode {
                    modeButton(mode: PowerProfileID.custom, title: "Tùy chỉnh", icon: "slider.horizontal.3", color: Self.customPurple)
                }
            }
        }
    }

    private func modeButton(mode: Int, title: String, icon: String, color: Color) -> some View {
        let active = manager.powerProfilesReady && manager.selectedPowerProfile == mode
        let enabled = manager.powerProfilesReady && manager.isProfileAvailable(mode)
        return Button {
            manager.setPowerProfile(mode)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .foregroundColor(active ? .white : .primary)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? color : Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(active ? color.opacity(0.8) : Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Custom Sub-Profile (AMDZenPM)

    private var customSubProfileSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Sub-Profile Custom Mode (0xFF)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Self.customPurple)
                Spacer()
                let boostStr = (zen.telemetry.boostEnabled == true) ? "Boost" : "No Boost"
                let pkgStr = zen.telemetry.packagePowerWatts.map { String(format: " · %.1fW", $0) } ?? ""
                Text("\(boostStr) · EPP \(zen.telemetry.epp)\(pkgStr)")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 7) {
                Menu {
                    ForEach(zen.subProfiles) { profile in
                        Button {
                            zen.applySubProfile(profile)
                        } label: {
                            Label(
                                "\(profile.name) (\(profile.boostEnabled ? "Boost" : "No Boost") · EPP \(profile.epp))",
                                systemImage: profile.symbol
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: zen.activeSubProfile.symbol)
                            .font(.system(size: 11))
                        Text(zen.activeSubProfile.name)
                            .font(.system(size: 11.5, weight: .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Self.customPurple.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Self.customPurple.opacity(0.35), lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .disabled(!zen.telemetry.helperAvailable || zen.isApplying)

                Button {
                    let next = !(zen.telemetry.boostEnabled ?? true)
                    zen.apply(boost: next)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill").font(.system(size: 10.5))
                        Text("Boost").font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundColor(zen.telemetry.boostEnabled == true ? .white : .primary)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(zen.telemetry.boostEnabled == true ? Self.perfRed : Color.primary.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .disabled(!zen.telemetry.helperAvailable || zen.isApplying)
            }
        }
    }

    // MARK: - Display & HiDPI

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Màn hình & HiDPI")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let cur = display.currentMode {
                    Text("\(cur.badge) · \(cur.refreshRate)Hz")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 7) {
                Menu {
                    ForEach(display.presets) { preset in
                        Button {
                            let curHz = display.currentMode?.refreshRate
                            let useHz = (curHz != nil && preset.availableHz.contains(curHz!))
                                ? curHz : preset.availableHz.max()
                            _ = display.switchMode(
                                width: preset.width,
                                height: preset.height,
                                refreshRate: useHz,
                                hiDPI: preset.isHiDPI
                            )
                        } label: {
                            Text(preset.label)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "rectangle.on.rectangle").font(.system(size: 10.5))
                        Text(display.currentMode?.badge ?? "Chọn độ phân giải")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .menuStyle(.borderlessButton)

                if !display.availableRefreshRates.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(display.availableRefreshRates.prefix(2), id: \.self) { hz in
                            let active = display.currentMode?.refreshRate == hz
                            Button {
                                _ = display.setRefreshRate(hz)
                            } label: {
                                Text("\(hz)Hz")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .foregroundColor(active ? .white : .primary)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if manager.hasOverDrive {
                Button {
                    manager.toggleOverDrive()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "display")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(manager.isOverDriveOn ? Self.cyan : .secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill((manager.isOverDriveOn ? Self.cyan : Color.gray).opacity(0.16)))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Display Overdrive").font(.system(size: 11.5, weight: .semibold))
                            Text(manager.isOverDriveOn ? "Giảm bóng mờ 165Hz (Bật)" : "Đã tắt")
                                .font(.system(size: 9.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(manager.isOverDriveOn ? Self.cyan.opacity(0.12) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(manager.isOverDriveOn ? Self.cyan.opacity(0.4) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 2×3 Quick Toggles Grid

    private var quickTogglesGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)]
        return LazyVGrid(columns: columns, spacing: 7) {
            if manager.hasConservation {
                toggleTile(
                    icon: "battery.100percent.bolt",
                    title: "Bảo vệ pin",
                    subtitle: manager.isConservationOn ? "Đang bật" : "Đã tắt",
                    active: manager.isConservationOn,
                    tint: Self.balancedTeal
                ) { manager.toggleConservation() }
            }
            if manager.hasRapidCharge {
                toggleTile(
                    icon: "bolt.fill",
                    title: "Sạc nhanh",
                    subtitle: manager.isRapidChargeOn ? "Đang bật" : "Rapid Charge",
                    active: manager.isRapidChargeOn,
                    tint: Self.amber
                ) { manager.toggleRapidCharge() }
            }
            if manager.featureStatus["FnlockMode"]?.available == true {
                toggleTile(
                    icon: "fn",
                    title: "Fn Lock",
                    subtitle: manager.isFnLocked ? "F1–F12" : "Chức năng nhanh",
                    active: manager.isFnLocked,
                    tint: Self.quietBlue
                ) { manager.toggleFnLock() }
            }
            if manager.hasTouchpadLock {
                toggleTile(
                    icon: "hand.point.up.left.fill",
                    title: "Khóa Touchpad",
                    subtitle: manager.isTouchpadLocked ? "Đang khóa" : "Đang mở",
                    active: manager.isTouchpadLocked,
                    tint: Self.amber
                ) { manager.toggleTouchpad() }
            }
            toggleTile(
                icon: "computermouse.fill",
                title: "Đảo cuộn chuột",
                subtitle: util.isAnyScrollFlipActive ? util.scrollFlipModeBadge : "Đã tắt",
                active: util.isAnyScrollFlipActive,
                tint: Self.cyan
            ) { util.toggleScrollFlip() }

            toggleTile(
                icon: "cup.and.saucer.fill",
                title: "Chống ngủ",
                subtitle: util.caffeinateActive ? "Đang chạy" : "Caffeinate",
                active: util.caffeinateActive,
                tint: Self.customPurple
            ) { util.toggleCaffeinate() }
        }
    }

    private func toggleTile(
        icon: String,
        title: String,
        subtitle: String,
        active: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(active ? .white : .secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(active ? tint : Color.primary.opacity(0.08)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? tint.opacity(0.14) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(active ? tint.opacity(0.40) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Button {
                openDashboard()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow").font(.system(size: 11))
                    Text("Mở bảng điều khiển…").font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundColor(.white)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor))
            }
            .buttonStyle(.plain)

            Spacer()

            Button("Thoát") {
                quitApp()
            }
            .controlSize(.small)
        }
    }
}
