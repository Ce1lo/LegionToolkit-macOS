// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

/// Sleek Legion Thermal Mode, Fan RPM telemetry, Full-Speed Fan, and Fn+Q Custom-Mode hook card.
struct LegionThermalAndFanCard: View {
    @ObservedObject var manager: HardwareManager

    private static let quietBlue = Color(red: 0.22, green: 0.74, blue: 0.97)
    private static let balancedTeal = Color(red: 0.20, green: 0.83, blue: 0.60)
    private static let perfRed = Color(red: 0.94, green: 0.27, blue: 0.27)
    private static let customPurple = Color(red: 0.66, green: 0.33, blue: 0.97)

    var body: some View {
        ControlSection(
            localizedMessage("Chế độ hiệu năng & Quạt Legion"),
            help: "Switches Legion GameZone thermal mode (including Custom 0xFF), shows live fan RPM, toggles WMI Full-Speed Fan, and optionally hooks Fn+Q to include Custom Mode."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if manager.hasPowerProfiles {
                    HStack(spacing: 8) {
                        modeChip(PowerProfileID.quiet, "Yên tĩnh", "leaf.fill", Self.quietBlue)
                        modeChip(PowerProfileID.balanced, "Cân bằng", "speedometer", Self.balancedTeal)
                        modeChip(PowerProfileID.performance, "Hiệu năng", "flame.fill", Self.perfRed)
                        if manager.supportsCustomThermalMode {
                            modeChip(PowerProfileID.custom, "Tùy chỉnh 0xFF", "slider.horizontal.3", Self.customPurple)
                        }
                    }
                }

                Divider()

                // Compact live fan row + Full-Speed Fan toggle
                HStack(spacing: 12) {
                    fanBadge("Quạt 1 (CPU)", manager.fan1RPM)
                    fanBadge("Quạt 2 (GPU)", manager.fan2RPM)
                    Spacer()
                    if manager.hasFanFullSpeed {
                        Toggle(isOn: Binding(
                            get: { manager.isFanFullSpeedOn },
                            set: { _ in manager.toggleFanFullSpeed() }
                        )) {
                            Label("Full Speed", systemImage: "wind")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .toggleStyle(.switch)
                        .disabled(manager.applyingControl == "FanFullSpeed")
                    }
                }

                if manager.supportsCustomThermalMode {
                    Divider()
                    Toggle(isOn: $manager.fnQIncludesCustomMode) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Hook Fn+Q bao gồm Custom Mode (0xFF)")
                                .font(.system(size: 12, weight: .medium))
                            Text("Bấm Fn+Q trên bàn phím sẽ xoay: Yên tĩnh → Cân bằng → Hiệu năng → Tùy chỉnh → Yên tĩnh (kèm popup màu).")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func modeChip(_ mode: Int, _ label: String, _ icon: String, _ color: Color) -> some View {
        let active = manager.powerProfilesReady && manager.selectedPowerProfile == mode
        let enabled = manager.powerProfilesReady && manager.isProfileAvailable(mode)
        return Button {
            manager.setPowerProfile(mode)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11.5, weight: .semibold))
                Text(label).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .foregroundColor(active ? .white : .primary)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? color : Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(active ? color.opacity(0.85) : Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(!enabled)
    }

    private func fanBadge(_ label: String, _ rpm: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "fan.fill")
                .font(.system(size: 12))
                .foregroundColor(rpm > 0 ? AppTheme.connected : .secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.system(size: 10)).foregroundColor(.secondary)
                Text(rpm >= 0 ? "\(rpm) RPM" : "—")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }
}
