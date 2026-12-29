import SwiftUI

struct AutomationTab: View {
    @ObservedObject var viewModel: LegionViewModel

    @State private var config: PowerAutomationConfig = PowerAutomationConfig()
    @State private var didLoad = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Master Automation Switch
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SectionHeader(
                                "Tự động chuyển khi rút / cắm sạc",
                                icon: "bolt.horizontal.circle",
                                subtitle: "Tự động đổi tần số quét, chế độ quạt và giới hạn CPU theo nguồn điện"
                            )
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { config.enabled },
                                set: { newVal in
                                    config.enabled = newVal
                                    viewModel.updateAutomationConfig(config)
                                    viewModel.showToast(newVal ? "Đã bật tự động hóa theo nguồn điện" : "Đã tắt tự động hóa theo nguồn điện")
                                }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        Divider()

                        // On Battery Rule
                        ruleEditor(
                            title: "Khi dùng Pin (On Battery)",
                            icon: "battery.75percent",
                            tint: LegionTheme.quiet,
                            rule: $config.onBattery
                        )

                        Divider()

                        // On AC Rule
                        ruleEditor(
                            title: "Khi cắm sạc (On AC)",
                            icon: "powerplug.fill",
                            tint: LegionTheme.batteryGood,
                            rule: $config.onAC
                        )

                        HStack {
                            Spacer()
                            Button("Lưu quy tắc") {
                                viewModel.updateAutomationConfig(config)
                                viewModel.showToast("Đã lưu quy tắc tự động hóa")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }

                // App Preferences
                LegionCard(padding: 15) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Cài đặt ứng dụng", icon: "gearshape.fill")

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Hiện nhiệt độ & tốc độ quạt trên thanh Menu Bar")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Ví dụ: 52°C · 2.1k cạnh biểu tượng Legion Toolkit")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $viewModel.showMenuBarReadout)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Tự khởi động cùng macOS")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Tạo LaunchAgent tại ~/Library/LaunchAgents/\(LaunchAtLoginHelper.label).plist")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { viewModel.launchAtLogin },
                                set: { viewModel.setLaunchAtLogin($0) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Chống ngủ màn hình (Caffeinate)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Giữ màn hình luôn sáng khi tải dữ liệu hoặc trình chiếu")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { viewModel.snapshot.utilities.caffeinateActive },
                                set: { viewModel.setCaffeinateEnabled($0) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Đảo cuộn chuột độc lập (Tích hợp)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(scrollFlipStatusText)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if viewModel.snapshot.utilities.mouseScrollFlipNeedsAccessibility {
                                Button("Cấp quyền AX") {
                                    viewModel.requestScrollFlipAccessibility()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Toggle("", isOn: Binding(
                                get: { viewModel.snapshot.utilities.mouseScrollFlipRunning },
                                set: { viewModel.setMouseScrollFlipEnabled($0) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("ALC257 Combo-Jack Wake Fix (Daemon)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(viewModel.snapshot.utilities.alc257DaemonRunning
                                     ? "com.local.alc257jackfix đang chạy (tự fix tai nghe sau Sleep)"
                                     : "Không phát hiện daemon (chỉ cần cho codec Realtek ALC257)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Circle()
                                .fill(viewModel.snapshot.utilities.alc257DaemonRunning ? LegionTheme.batteryGood : Color.secondary.opacity(0.4))
                                .frame(width: 8, height: 8)
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Kiểm tra cập nhật (GitHub Releases)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(updateStatusText)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let rel = viewModel.latestRelease, rel.isUpdateAvailable {
                                Link("Tải \(rel.tagName)", destination: rel.htmlURL)
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Button("Kiểm tra") {
                                viewModel.checkForUpdates(userInitiated: true)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Divider()

                        HStack {
                            Text("Cập nhật lần cuối: \(viewModel.snapshot.lastUpdated, style: .time)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                viewModel.refreshAll()
                            } label: {
                                Label("Làm mới toàn bộ", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(18)
        }
        .onAppear {
            if !didLoad {
                config = viewModel.snapshot.automation
                didLoad = true
            }
        }
        .onChange(of: viewModel.snapshot.automation) { _, newConfig in
            config = newConfig
        }
    }

    private var scrollFlipStatusText: String {
        let u = viewModel.snapshot.utilities
        if u.mouseScrollFlipBuiltIn {
            return "Đang chạy tích hợp trong Legion Toolkit (giữ nguyên Trackpad)."
        }
        if u.mouseScrollFlipRunning {
            return "Đang chạy qua LaunchAgent dự phòng (cấp Accessibility để dùng bản tích hợp)."
        }
        if u.mouseScrollFlipNeedsAccessibility {
            return "Cần cấp quyền Accessibility để bật chế độ tích hợp."
        }
        return "Đang tắt (chỉ đảo cuộn con lăn chuột rời)."
    }

    private var updateStatusText: String {
        if let rel = viewModel.latestRelease {
            if rel.isUpdateAvailable {
                return "Có phiên bản mới \(rel.tagName) (hiện tại v\(UpdateChecker.currentVersion))."
            }
            return "Bạn đang dùng bản mới nhất (v\(UpdateChecker.currentVersion))."
        }
        return "Phiên bản hiện tại: v\(UpdateChecker.currentVersion)."
    }

    private func ruleEditor(title: String, icon: String, tint: Color, rule: Binding<PowerAutomationRule>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(tint)

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tần số quét")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Picker("", selection: rule.refreshRate) {
                        Text("Tự động").tag(0)
                        ForEach(viewModel.snapshot.display.availableRefreshRates.isEmpty ? [60] : viewModel.snapshot.display.availableRefreshRates, id: \.self) { hz in
                            Text("\(hz)Hz").tag(hz)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(minWidth: 150)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Chế độ hiệu năng")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Picker("", selection: rule.smartFanMode) {
                        ForEach(SmartFanMode.allCases) { m in
                            Text(m.displayNameVI).tag(m)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 145)
                }

                Toggle("Đặt công suất CPU", isOn: rule.applyPowerLimits)
                    .font(.system(size: 11.5))
                    .padding(.top, 14)

                Spacer()
            }

            if rule.wrappedValue.applyPowerLimits {
                HStack(spacing: 20) {
                    HStack(spacing: 6) {
                        Text("Sustained:")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Stepper("\(rule.wrappedValue.sustainedWatts)W", value: rule.sustainedWatts, in: 15...85, step: 5)
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    HStack(spacing: 6) {
                        Text("Boost:")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Stepper("\(rule.wrappedValue.boostWatts)W", value: rule.boostWatts, in: 30...95, step: 5)
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                }
            }
        }
        .opacity(config.enabled ? 1.0 : 0.65)
    }
}
