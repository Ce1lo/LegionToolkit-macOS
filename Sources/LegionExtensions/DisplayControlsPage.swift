// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

struct DisplayControlsPage: View {
    @ObservedObject var manager: HardwareManager
    @ObservedObject private var display = DisplayManager.shared
    @ObservedObject private var project = ProjectModeManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ControlSection(localizedMessage("Chiếu màn hình (Win+P · ⌃⌥P)"), help: "Nhấn Control+Option+P ở bất kỳ đâu để mở bảng chọn nhanh 4 chế độ như Windows Win+P. Chế độ 'Chỉ màn rời' ngắt hẳn màn lap (0 nits, khóa chuột, tiết kiệm GPU/VRAM).") {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(ProjectDisplayMode.allCases) { mode in
                            let active = project.currentMode == mode
                            let enabled = project.isModeAvailable(mode)
                            Button {
                                _ = project.applyMode(mode)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: mode.symbol)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(active ? .white : AppTheme.accent)
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(mode.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(active ? .white : .primary)
                                        Text(mode.subtitle)
                                            .font(.system(size: 9.5))
                                            .foregroundColor(active ? .white.opacity(0.85) : .secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(active ? AppTheme.accent : Color.primary.opacity(0.05))
                                )
                            }
                            .buttonStyle(PlainButtonStyle())
                            .disabled(!enabled)
                            .opacity(enabled ? 1 : 0.4)
                        }
                    }
                    HStack {
                        if !project.lastStatus.isEmpty {
                            Text(project.lastStatus).font(.system(size: 11)).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(localizedMessage("Mở HUD (⌃⌥P)")) { project.showHUD() }.controlSize(.small)
                    }
                }
            }

            ControlSection(localizedMessage("Built-in Display & HiDPI"), help: "Switches SkyLight display modes directly without changing software brightness.") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(display.currentMode.map { "\($0.badge) · \($0.refreshRate) Hz" } ?? localizedMessage("Reading display mode…"))
                                .font(.system(size: 13, weight: .semibold))
                            if let cur = display.currentMode {
                                Text(localizedMessage("Framebuffer: %@ × %@", String(cur.pixelWidth), String(cur.pixelHeight)))
                                    .font(.system(size: 11)).foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        Button(localizedMessage("Refresh")) { display.refresh() }.controlSize(.small)
                    }

                    if !display.availableRefreshRates.isEmpty {
                        Divider()
                        HStack {
                            Text(localizedMessage("Refresh Rate")).font(.system(size: 12, weight: .medium))
                            Spacer()
                            ForEach(display.availableRefreshRates, id: \.self) { hz in
                                let active = display.currentMode?.refreshRate == hz
                                Button("\(hz) Hz") {
                                    _ = display.setRefreshRate(hz)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(active ? AppTheme.accent : Color.gray.opacity(0.35))
                                .controlSize(.small)
                            }
                        }
                    }

                    if !display.presets.isEmpty {
                        Divider()
                        Text(localizedMessage("Resolution Presets")).font(.system(size: 12, weight: .medium))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 8)], spacing: 8) {
                            ForEach(display.presets) { preset in
                                let active = display.currentMode?.width == preset.width &&
                                    display.currentMode?.height == preset.height &&
                                    display.currentMode?.isHiDPI == preset.isHiDPI
                                Button(action: {
                                    let targetHz = display.currentMode?.refreshRate
                                    let useHz = (targetHz != nil && preset.availableHz.contains(targetHz!))
                                        ? targetHz : preset.availableHz.max()
                                    _ = display.switchMode(
                                        width: preset.width,
                                        height: preset.height,
                                        refreshRate: useHz,
                                        hiDPI: preset.isHiDPI
                                    )
                                }) {
                                    HStack {
                                        Image(systemName: active ? "checkmark.circle.fill" : "display")
                                            .foregroundColor(active ? AppTheme.connected : .secondary)
                                        Text(preset.label).font(.system(size: 11, weight: active ? .semibold : .regular))
                                        Spacer()
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity)
                                    .background(active ? AppTheme.accent.opacity(0.14) : Color.primary.opacity(0.05))
                                    .cornerRadius(8)
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                    }

                    if !display.lastStatus.isEmpty {
                        Text(display.lastStatus).font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }
            }

            if manager.hasOverDrive {
                ControlSection(loc(.deviceDisplayOverdrive)) {
                    ControlFeatureRow(
                        manager,
                        .deviceDisplayOverdrive,
                        "DisplayOverDrive",
                        "display",
                        manager.isOverDriveOn,
                        true
                    ) { manager.toggleOverDrive() }
                }
            }

            ControlSection(localizedMessage("Startup & Battery Display Rules"), help: "Keeps login light on LoDPI before switching to HiDPI, and optionally drops to lightweight LoDPI 60Hz on battery.") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $display.bootLoDPIThenHiDPI) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(localizedMessage("Boot LoDPI → HiDPI delay (1.5s)")).font(.system(size: 12, weight: .medium))
                            Text(localizedMessage("Starts login at lighter LoDPI resolution before switching to your saved HiDPI mode."))
                                .font(.system(size: 11)).foregroundColor(.secondary)
                        }
                    }
                    Divider()
                    Toggle(isOn: $display.batteryLoDPISaver) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(localizedMessage("Battery LoDPI 60Hz saver")).font(.system(size: 12, weight: .medium))
                            Text(localizedMessage("Automatically switches to lightweight LoDPI 60Hz on battery and restores HiDPI on AC."))
                                .font(.system(size: 11)).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .onAppear {
            display.refresh()
            project.refreshState()
        }
    }
}
