import SwiftUI

struct DisplayTab: View {
    @ObservedObject var viewModel: LegionViewModel

    private var disp: DisplaySnapshot { viewModel.snapshot.display }
    private var vpc: IdeaVPCSnapshot { viewModel.snapshot.ideaVPC }

    private var activeHz: Int {
        disp.currentMode?.refreshRate ?? disp.availableRefreshRates.max() ?? 60
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Current Display Summary + Refresh Rate + Overdrive
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SectionHeader("Trạng thái màn hình tích hợp", icon: "display")
                            Spacer()
                            if let cur = disp.currentMode {
                                StatPill(
                                    icon: cur.isHiDPI ? "sparkles" : "rectangle.inset.filled",
                                    value: "\(cur.displayBadge) · \(cur.refreshRate)Hz",
                                    tint: cur.isHiDPI ? LegionTheme.quiet : .secondary
                                )
                            }
                        }

                        if disp.hasDeferredHiDPIFlags {
                            HStack(spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(LegionTheme.batteryWarn)
                                Text("Phát hiện chế độ HiDPI cờ tạm (0x80000000). Nếu đổi độ phân giải báo lỗi 1007, hãy khởi động lại máy để macOS nạp đủ chế độ.")
                                    .font(.system(size: 11))
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(LegionTheme.batteryWarn.opacity(0.12))
                            )
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Tần số quét (Refresh Rate)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 6) {
                                    ForEach(disp.availableRefreshRates.isEmpty ? [activeHz] : disp.availableRefreshRates, id: \.self) { hz in
                                        let isCur = disp.currentMode?.refreshRate == hz
                                        Button {
                                            viewModel.setRefreshRate(hz)
                                        } label: {
                                            Text("\(hz)Hz")
                                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                                .foregroundStyle(isCur ? .white : .primary)
                                                .padding(.horizontal, 16)
                                                .padding(.vertical, 7)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .fill(isCur ? Color.accentColor : Color.primary.opacity(0.06))
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            Spacer()

                            QuickToggleTile(
                                title: "Display Overdrive",
                                subtitle: vpc.displayOverDrive ? "Phản hồi nhanh (Bật)" : "Tắt",
                                icon: "sparkles.tv",
                                isOn: vpc.displayOverDrive,
                                isAvailable: viewModel.featureAvailable("DisplayOverDrive"),
                                accent: LegionTheme.accentCyan
                            ) {
                                viewModel.setDisplayOverDrive(!vpc.displayOverDrive)
                            }
                            .frame(width: 220)
                        }
                    }
                }

                // HiDPI & Native Presets
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 11) {
                        SectionHeader("Chế độ độ phân giải (HiDPI & Gốc)", icon: "rectangle.on.rectangle.angled", subtitle: "Chuyển trực tiếp qua SkyLight — giữ nguyên \(activeHz)Hz khi có hỗ trợ")

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(disp.presets) { preset in
                                let isCurrent = disp.currentMode?.width == preset.width
                                    && disp.currentMode?.height == preset.height
                                    && disp.currentMode?.isHiDPI == preset.isHiDPI

                                Button {
                                    viewModel.setDisplayPreset(preset, refreshRate: activeHz, persist: true)
                                } label: {
                                    HStack(spacing: 10) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(isCurrent ? Color.accentColor : Color.primary.opacity(0.07))
                                                .frame(width: 34, height: 34)
                                            Image(systemName: preset.isHiDPI ? "sparkles" : "viewfinder")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(isCurrent ? .white : .secondary)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(preset.label)
                                                .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                                .foregroundStyle(.primary)
                                            Text(preset.availableHz.isEmpty ? "Chưa xác định Hz" : preset.availableHz.map { "\($0)Hz" }.joined(separator: " / "))
                                                .font(.system(size: 10.5).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if isCurrent {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .padding(10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isCurrent ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(isCurrent ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.07), lineWidth: 1)
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Integrated Auto HiDPI Persistence & Smart Modes
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Tự áp dụng HiDPI tích hợp (Đăng nhập & Wake)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(
                                    viewModel.snapshot.utilities.autoHiDPIEnabled
                                    ? "Đang lưu: \(viewModel.snapshot.utilities.preferredHiDPILabel.isEmpty ? "Theo chế độ HiDPI hiện tại" : viewModel.snapshot.utilities.preferredHiDPILabel) (không cần LaunchAgent riêng)"
                                    : "Tự lưu và khôi phục chế độ HiDPI khi mở app hoặc thức dậy từ Sleep."
                                )
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { viewModel.snapshot.utilities.autoHiDPIEnabled },
                                set: { viewModel.setAutoHiDPIEnabled($0) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Đăng nhập ở LoDPI nhẹ rồi tự chuyển sang HiDPI")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Luôn dùng session mode (không ép permanent HiDPI) và đợi 1.5s sau khi mở app mới bật HiDPI.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { viewModel.snapshot.utilities.bootLoDPIThenHiDPI },
                                set: { viewModel.setBootLoDPIThenHiDPI($0) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Chế độ màn nhẹ khi dùng pin")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Tự về LoDPI 60Hz khi rút sạc, tự khôi phục HiDPI 165Hz khi cắm sạc.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { viewModel.snapshot.utilities.batteryLoDPISaver },
                                set: { viewModel.setBatteryLoDPISaver($0) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}
