// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import SwiftUI

/// Native Apple Liquid Glass MenuBar Popover for macOS Tahoe (26+)
/// with automatic translucent material fallback for macOS 14–15.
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
        popoverBody
            .padding(14)
            .frame(width: 368)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear {
                manager.refreshAll()
                display.refresh()
                zen.refresh()
                util.refreshLaunchAgentStatus()
            }
    }

    @ViewBuilder
    private var popoverBody: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                contentStack
            }
        } else {
            contentStack
        }
        #else
        contentStack
        #endif
    }

    private var contentStack: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if manager.hasPowerProfiles {
                powerModeSection
            }
            if manager.powerProfile == PowerProfileID.custom && zen.connected {
                customSubProfileSection
            }
            displaySection
            quickTogglesGrid
            Divider()
                .opacity(0.35)
                .padding(.vertical, 1)
            footerSection
        }
    }

    // MARK: - Header & Telemetry Pills

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center) {
                HStack(spacing: 9) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Self.quietBlue, Self.cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 32, height: 32)
                        .legionGlass(in: Circle(), tint: Self.cyan.opacity(0.18), interactive: false)

                    VStack(alignment: .leading, spacing: 1) {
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
                        .foregroundStyle(.primary.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .legionGlass(in: Circle(), interactive: true)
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
                .monospacedDigit()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .legionGlass(in: Capsule(), tint: tint == .secondary ? nil : tint.opacity(0.16), interactive: false)
    }

    // MARK: - 2×2 Thermal Mode Grid

    private var powerModeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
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

            let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
            LazyVGrid(columns: columns, spacing: 8) {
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
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(active ? .white : color)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(active ? .white : .primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .legionGlass(
                in: RoundedRectangle(cornerRadius: 12, style: .continuous),
                tint: active ? color.opacity(0.85) : nil,
                interactive: true
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    // MARK: - Custom Sub-Profile (AMDZenPM)

    private var customSubProfileSection: some View {
        VStack(alignment: .leading, spacing: 7) {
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
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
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
                            .foregroundStyle(Self.customPurple)
                        Text(zen.activeSubProfile.name)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .legionGlass(
                        in: Capsule(),
                        tint: Self.customPurple.opacity(0.22),
                        interactive: true
                    )
                }
                .menuStyle(.borderlessButton)
                .disabled(!zen.telemetry.helperAvailable || zen.isApplying)

                Button {
                    let next = !(zen.telemetry.boostEnabled ?? true)
                    zen.apply(boost: next)
                } label: {
                    let boostOn = zen.telemetry.boostEnabled == true
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Boost")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(boostOn ? .white : .primary)
                    .legionGlass(
                        in: Capsule(),
                        tint: boostOn ? Self.perfRed.opacity(0.88) : nil,
                        interactive: true
                    )
                }
                .buttonStyle(.plain)
                .disabled(!zen.telemetry.helperAvailable || zen.isApplying)
            }
        }
    }

    // MARK: - Display & HiDPI

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Màn hình & HiDPI")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    ProjectModeManager.shared.showHUD()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "display.2").font(.system(size: 9.5, weight: .semibold))
                        Text("⌃⌥P").font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(Color.accentColor)
                    .legionGlass(in: Capsule(), tint: Color.accentColor.opacity(0.16), interactive: true)
                }
                .buttonStyle(.plain)
                .help("Mở bảng chọn màn hình kiểu Win+P (⌃⌥P)")
                if let cur = display.currentMode {
                    Text("\(cur.badge) · \(cur.refreshRate)Hz")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            HStack(spacing: 8) {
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
                        Image(systemName: "rectangle.on.rectangle")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(display.currentMode?.badge ?? "Chọn độ phân giải")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .legionGlass(in: Capsule(), interactive: true)
                }
                .menuStyle(.borderlessButton)

                if !display.availableRefreshRates.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(display.availableRefreshRates.prefix(2), id: \.self) { hz in
                            let active = display.currentMode?.refreshRate == hz
                            Button {
                                _ = display.setRefreshRate(hz)
                            } label: {
                                Text("\(hz)Hz")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .foregroundStyle(active ? .white : .primary)
                                    .legionGlass(
                                        in: Capsule(),
                                        tint: active ? Color.accentColor.opacity(0.90) : nil,
                                        interactive: true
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
                    let active = manager.isOverDriveOn
                    HStack(spacing: 9) {
                        Image(systemName: "display")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(active ? .white : .secondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(active ? Self.cyan : Color.primary.opacity(0.10)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Display Overdrive")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(active ? "Giảm bóng mờ 165Hz (Bật)" : "Đã tắt")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 13))
                            .foregroundStyle(active ? Self.cyan : .secondary.opacity(0.4))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .legionGlass(
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous),
                        tint: active ? Self.cyan.opacity(0.22) : nil,
                        interactive: true
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 2×3 Quick Toggles Grid

    private var quickTogglesGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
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
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active ? .white : .secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(active ? tint : Color.primary.opacity(0.10)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .legionGlass(
                in: RoundedRectangle(cornerRadius: 14, style: .continuous),
                tint: active ? tint.opacity(0.24) : nil,
                interactive: true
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
                HStack(spacing: 6) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Mở bảng điều khiển…")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(.white)
                .legionGlass(
                    in: Capsule(),
                    tint: Color.accentColor.opacity(0.90),
                    interactive: true
                )
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                quitApp()
            } label: {
                Text("Thoát")
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(.primary.opacity(0.9))
                    .legionGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Native Liquid Glass helper (macOS 26+) with Material fallback (macOS 14–15)

private extension View {
    @ViewBuilder
    func legionGlass<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if let tint {
                if interactive {
                    self.glassEffect(.regular.tint(tint).interactive(), in: shape)
                } else {
                    self.glassEffect(.regular.tint(tint), in: shape)
                }
            } else {
                if interactive {
                    self.glassEffect(.regular.interactive(), in: shape)
                } else {
                    self.glassEffect(.regular, in: shape)
                }
            }
        } else {
            self.background(
                shape.fill(.ultraThinMaterial)
                    .overlay(tint.map { shape.fill($0) })
            )
            .overlay(
                shape.stroke(Color.primary.opacity(tint != nil ? 0.25 : 0.08), lineWidth: 0.75)
            )
        }
        #else
        self.background(
            shape.fill(.ultraThinMaterial)
                .overlay(tint.map { shape.fill($0) })
        )
        .overlay(
            shape.stroke(Color.primary.opacity(tint != nil ? 0.25 : 0.08), lineWidth: 0.75)
        )
        #endif
    }
}
