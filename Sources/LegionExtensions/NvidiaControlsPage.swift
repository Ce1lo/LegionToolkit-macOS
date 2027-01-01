// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

struct NvidiaControlsPage: View {
    @ObservedObject var manager: HardwareManager
    @ObservedObject private var nvidia = NvidiaManager.shared

    private static let nvGreen = Color(red: 0.46, green: 0.72, blue: 0.0)

    var body: some View {
        let t = nvidia.telemetry
        VStack(alignment: .leading, spacing: 12) {
            if nvidia.activeBootGpuMode == "660m" {
                RadeonControlsSection()
            }

            ControlSection(localizedMessage("NVIDIA GPU Status"), help: "Reads live NVAccelerator and NVRMOpen properties directly from IOKit.") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(t.available ? Self.nvGreen : Color.secondary)
                                    .frame(width: 8, height: 8)
                                Text(t.available ? t.chipName : localizedMessage("NVAccelerator not detected"))
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            if t.available {
                                Text(String(
                                    format: "BAR1 %.1f GB (static %.2f GB) · %d RT · %d TPC · %@ · Wake gen %d",
                                    t.bar1LengthGB,
                                    t.bar1StaticGB,
                                    t.rtCoreCount,
                                    t.tpcCount,
                                    t.hasTensorCores ? "Tensor" : "Standard",
                                    t.pmResumeGen
                                ))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        Button(localizedMessage("Refresh")) { nvidia.refreshAll() }.controlSize(.small)
                    }

                    if t.available {
                        Divider()
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(localizedMessage("Power Draw")).font(.system(size: 11)).foregroundColor(.secondary)
                                Text(String(format: "%.1f W / %.0f W", t.totalPowerW, t.powerLimitW))
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(localizedMessage("Performance State")).font(.system(size: 11)).foregroundColor(.secondary)
                                Text(t.pState >= 0 ? "P\(t.pState)" : "—")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundColor(t.pState <= 2 ? Self.nvGreen : .primary)
                            }
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(localizedMessage("Temperature")).font(.system(size: 11)).foregroundColor(.secondary)
                                Text("\(t.temperatureC) °C")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundColor(t.temperatureC >= 80 ? .orange : .primary)
                            }
                        }
                    }
                }
            }

            if t.available {
                ControlSection(localizedMessage("Live Telemetry")) {
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                            metricTile("Core Clock", "\(t.coreClockMHz) MHz")
                            metricTile("Memory Clock", "\(t.memClockMHz) MHz")
                            metricTile("GPU Load", "\(t.gpuUtilPct)%")
                            metricTile("Memory Load", "\(t.memUtilPct)%")
                            metricTile("NVDEC", "\(t.nvdecUtilPct)%")
                            metricTile("NVENC", "\(t.nvencUtilPct)%")
                        }

                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("VRAM").font(.system(size: 11, weight: .medium))
                                Spacer()
                                Text(String(
                                    format: "%.2f GB / %.2f GB (%.0f%%)",
                                    Double(t.vramUsedBytes) / 1_073_741_824.0,
                                    Double(t.vramTotalBytes) / 1_073_741_824.0,
                                    t.vramUsedFraction * 100.0
                                ))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            }
                            ProgressView(value: t.vramUsedFraction)
                                .tint(Self.nvGreen)
                        }

                        if !t.throttleLabels.isEmpty {
                            HStack(spacing: 6) {
                                Text(localizedMessage("Throttle:")).font(.system(size: 11)).foregroundColor(.secondary)
                                ForEach(t.throttleLabels, id: \.self) { label in
                                    Text(label)
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.16))
                                        .foregroundColor(.orange)
                                        .cornerRadius(5)
                                }
                            }
                        }
                    }
                }
            }

            ControlSection(localizedMessage("Performance & Sleep Controls"), help: "Runtime NVRMOpen sysctls apply immediately with no reboot required.") {
                VStack(alignment: .leading, spacing: 12) {
                    if !nvidia.boostSysctlAvailable || !nvidia.d3SysctlAvailable {
                        let msg: String = (!nvidia.boostSysctlAvailable && !nvidia.d3SysctlAvailable)
                            ? "Showing boot-args fallback. Install an NVRMOpen.kext with debug.nvrm.* sysctls to toggle live."
                            : (!nvidia.boostSysctlAvailable
                                ? "S0ix Sleep Policy is live. GPU Boost Mode is controlled via boot-args on this NVRMOpen build."
                                : "GPU Boost Mode is live. S0ix Sleep Policy is controlled via boot-args on this NVRMOpen build.")
                        Label(localizedMessage(msg), systemImage: "info.circle")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(localizedMessage("GPU Boost Mode")).font(.system(size: 12, weight: .medium))
                        Picker("", selection: Binding(
                            get: { nvidia.boostMode },
                            set: { _ = nvidia.setBoostMode($0) }
                        )) {
                            ForEach(NvidiaBoostMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(!nvidia.boostSysctlAvailable)
                        Text(nvidia.boostMode.subtitle).font(.system(size: 11)).foregroundColor(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(localizedMessage("S0ix dGPU Sleep Policy")).font(.system(size: 12, weight: .medium))
                        Picker("", selection: Binding(
                            get: { nvidia.d3Mode },
                            set: { _ = nvidia.setD3Mode($0) }
                        )) {
                            ForEach(NvidiaD3Mode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .disabled(!nvidia.d3SysctlAvailable)
                        Text(localizedMessage("D3cold powers down the RTX 3060 during S0ix sleep (~21 W saved on Legion 5 82RD)."))
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }

                    Divider()
                    Toggle(isOn: $nvidia.autoEcoOnBattery) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(localizedMessage("Auto-Eco on Battery (60Hz HiDPI + GPU Eco)"))
                                .font(.system(size: 12, weight: .medium))
                            Text(localizedMessage("Drops display refresh to 60Hz while keeping HiDPI sharp and disables GPU boost on unplug; restores both on AC."))
                                .font(.system(size: 11)).foregroundColor(.secondary)
                        }
                    }

                    if !nvidia.lastStatus.isEmpty {
                        Text(nvidia.lastStatus).font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }
            }

            if nvidia.activeBootGpuMode != "660m" {
                RadeonControlsSection()
            }

            ControlSection(localizedMessage("Dual-GPU Boot Mode (Reboot)"), help: "Switches OpenCore config between RTX 3060 (Metal 4, max performance) and Radeon 660M (Metal 3, battery life + LegionDGPUOff D3cold).") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(localizedMessage("Active Mode:")).font(.system(size: 12, weight: .medium))
                        Text(nvidia.activeBootGpuMode == "660m"
                             ? localizedMessage("Radeon 660M (Battery)")
                             : localizedMessage("RTX 3060 (Performance)"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(nvidia.activeBootGpuMode == "660m" ? .blue : Self.nvGreen)
                        Spacer()
                    }
                    if !nvidia.dgpuOffStatus.isEmpty {
                        Text(nvidia.dgpuOffStatus)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    HStack(spacing: 10) {
                        Button(localizedMessage("Switch to RTX 3060 (Reboot)")) {
                            nvidia.switchBootGpuMode("rtx3060")
                        }
                        .disabled(nvidia.activeBootGpuMode == "rtx3060")

                        Button(localizedMessage("Switch to Radeon 660M (Reboot)")) {
                            nvidia.switchBootGpuMode("660m")
                        }
                        .disabled(nvidia.activeBootGpuMode == "660m")
                    }
                }
            }
        }
        .onAppear { nvidia.startPolling() }
        .onDisappear { nvidia.stopPolling() }
    }

    private func metricTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundColor(.secondary)
            Text(value).font(.system(size: 13, weight: .semibold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }
}
