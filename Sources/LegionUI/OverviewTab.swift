import SwiftUI

struct OverviewTab: View {
    @ObservedObject var viewModel: LegionViewModel

    private var vpc: IdeaVPCSnapshot { viewModel.snapshot.ideaVPC }
    private var bat: BatterySnapshot { viewModel.snapshot.battery }
    private var gpu: GPUStatus { viewModel.snapshot.gpu }
    private var disp: DisplaySnapshot { viewModel.snapshot.display }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header Status Banner
                LegionCard(padding: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [LegionTheme.quiet.opacity(0.9), Color(red: 0.12, green: 0.22, blue: 0.42)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 50, height: 50)
                            Image(systemName: "laptopcomputer")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(vpc.hardwareProfile.isEmpty ? "Lenovo Legion" : vpc.hardwareProfile)
                                .font(.system(size: 15, weight: .bold))
                            HStack(spacing: 8) {
                                Label(
                                    vpc.connected ? "ReYogaSMC v\(vpc.driverVersion.isEmpty ? "?" : vpc.driverVersion)" : "IdeaVPC chưa kết nối",
                                    systemImage: vpc.connected ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                                )
                                .font(.system(size: 11.5))
                                .foregroundStyle(vpc.connected ? LegionTheme.batteryGood : LegionTheme.batteryWarn)

                                if !vpc.telemetrySource.isEmpty {
                                    Text("• \(vpc.telemetrySource)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Spacer()

                        Button {
                            viewModel.refreshAll()
                        } label: {
                            Label("Làm mới", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                // Quick Power Mode Switcher
                LegionCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader("Chế độ hiệu năng nhanh", icon: "gauge.with.dots.needle.67percent")
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(SmartFanMode.allCases) { mode in
                                let selected = vpc.smartFanMode == mode
                                Button {
                                    viewModel.setSmartFanMode(mode)
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: mode.icon)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(selected ? .white : mode.accentColor)
                                            .frame(width: 30, height: 30)
                                            .background(
                                                Circle().fill(selected ? Color.white.opacity(0.2) : mode.accentColor.opacity(0.14))
                                            )
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(mode.displayNameVI)
                                                .font(.system(size: 12.5, weight: .bold))
                                                .foregroundStyle(selected ? .white : .primary)
                                            Text(mode.englishName)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(selected ? .white.opacity(0.82) : .secondary)
                                        }
                                        Spacer()
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(selected ? mode.accentColor : Color.primary.opacity(0.045))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(selected ? mode.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(!vpc.connected)
                            }
                        }
                    }
                }

                // Live Metric Grid
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ], spacing: 12) {
                    MetricCard(
                        title: "CPU",
                        value: vpc.cpuTempC.map { "\($0)°C" } ?? "—",
                        detail: powerLimitSummary,
                        icon: "cpu",
                        tint: vpc.cpuTempC.map { LegionTheme.tempColor(Double($0)) } ?? .secondary,
                        progress: vpc.cpuTempC.map { Double($0) / 100.0 }
                    )

                    MetricCard(
                        title: "GPU",
                        value: (vpc.gpuTempC ?? gpu.tempC).map { "\($0)°C" } ?? "—",
                        detail: gpuMetricDetail,
                        icon: "memorychip",
                        tint: (vpc.gpuTempC ?? gpu.tempC).map { LegionTheme.tempColor(Double($0)) } ?? .secondary,
                        progress: (gpu.utilizationPct.map { Double($0) / 100.0 }) ?? (vpc.gpuTempC ?? gpu.tempC).map { Double($0) / 100.0 }
                    )

                    MetricCard(
                        title: "Quạt tản nhiệt",
                        value: fanHeadline,
                        detail: fanDetail,
                        icon: "fan.fill",
                        tint: LegionTheme.accentCyan,
                        progress: viewModel.maxFanRPM.map { Double($0) / 5500.0 }
                    )
                }

                // Second Row: Battery + Display + GPU Cards
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ], spacing: 12) {
                    LegionCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Pin & Nguồn điện", systemImage: bat.externalConnected ? "battery.100percent.bolt" : "battery.75percent")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(bat.stateDescriptionVI)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(bat.externalConnected ? LegionTheme.batteryGood : LegionTheme.batteryColor(bat.percent))
                            }

                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(bat.percent)%")
                                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                                Text(viewModel.activeBatteryWattsLabel)
                                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if let adapterW = bat.adapterWatts, bat.externalConnected {
                                    StatPill(icon: "powerplug.fill", value: "\(adapterW)W AC", tint: LegionTheme.batteryGood)
                                }
                            }

                            ProgressView(value: Double(bat.percent), total: 100)
                                .tint(LegionTheme.batteryColor(bat.percent))

                            HStack {
                                Text("Chu kỳ: \(bat.cycleCount)")
                                Spacer()
                                Text(String(format: "Sức khỏe: %.1f%%", bat.healthPercent))
                                Spacer()
                                Text("\(String(bat.currentCapacityMah))/\(String(bat.maxCapacityMah)) mAh")
                            }
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                    }

                    LegionCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Đồ họa & Màn hình", systemImage: "display")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if disp.currentMode?.isHiDPI == true {
                                    StatPill(icon: "sparkles", value: "HiDPI", tint: LegionTheme.quiet)
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(disp.currentMode.map { "\($0.displayBadge) @ \($0.refreshRate)Hz" } ?? "Không đọc được chế độ màn hình")
                                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                                if let cur = disp.currentMode {
                                    Text("Framebuffer: \(String(cur.pixelWidth))×\(String(cur.pixelHeight))")
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(gpu.dgpuName)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(gpu.metalSupport)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(LegionTheme.batteryGood.opacity(0.14)))
                                        .foregroundStyle(LegionTheme.batteryGood)
                                }
                                Text(gpuExtraSummary)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private var gpuMetricDetail: String {
        var parts: [String] = []
        if let util = gpu.utilizationPct {
            parts.append("Util \(util)%")
        }
        if let pW = gpu.powerWatts {
            parts.append(String(format: "%.1fW", pW))
        }
        if let used = gpu.vramUsedMB, let total = gpu.vramTotalMB, total > 0 {
            parts.append(String(format: "%.1f/%.0fGB", Double(used) / 1024.0, Double(total) / 1024.0))
        } else if gpu.vramGB > 0 {
            parts.append("\(gpu.vramGB)GB VRAM")
        }
        if parts.isEmpty {
            return "\(gpu.metalSupport)"
        }
        return parts.joined(separator: " · ")
    }

    private var gpuExtraSummary: String {
        var parts: [String] = []
        if let c = gpu.coreClockMHz, let m = gpu.memClockMHz {
            parts.append("Core \(c) / Mem \(m) MHz")
        }
        if let ps = gpu.performanceState {
            parts.append("P\(ps)")
        }
        if let dec = gpu.nvdecUtilPct, dec > 0 {
            parts.append("NVDEC \(dec)%")
        }
        if let enc = gpu.nvencUtilPct, enc > 0 {
            parts.append("NVENC \(enc)%")
        }
        if !gpu.dgpuVendorID.isEmpty {
            parts.append("\(gpu.dgpuVendorID):\(gpu.dgpuDeviceID)")
        }
        parts.append("iGPU: \(gpu.igpuDriverLoaded ? (gpu.igpuName.isEmpty ? "Bật" : gpu.igpuName) : "Tắt")")
        return parts.joined(separator: " · ")
    }

    private var powerLimitSummary: String {
        let s = vpc.powerLimits.sustainedWatts.map { "\($0)W" } ?? "—"
        let b = vpc.powerLimits.boostWatts.map { "\($0)W" } ?? "—"
        return "Sustained \(s) · Boost \(b)"
    }

    private var fanHeadline: String {
        if let f = viewModel.maxFanRPM {
            return "\(f) RPM"
        }
        if vpc.fan1RPM == 0 && vpc.fan2RPM == 0 {
            return "0 RPM"
        }
        return "—"
    }

    private var fanDetail: String {
        let f1 = vpc.fan1RPM.map { "\($0)" } ?? "—"
        let f2 = vpc.fan2RPM.map { "\($0)" } ?? "—"
        return "Quạt 1: \(f1) · Quạt 2: \(f2) RPM"
    }
}
