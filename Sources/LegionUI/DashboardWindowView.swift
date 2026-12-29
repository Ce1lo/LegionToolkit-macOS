import SwiftUI

struct DashboardWindowView: View {
    @ObservedObject var viewModel: LegionViewModel

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                // Brand Header
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [LegionTheme.quiet, LegionTheme.accentCyan],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 28, height: 28)
                        Image(systemName: "bolt.shield.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Legion Toolkit")
                            .font(.system(size: 13, weight: .bold))
                        Text(viewModel.snapshot.ideaVPC.hardwareProfile.isEmpty ? "Lenovo Legion" : viewModel.snapshot.ideaVPC.hardwareProfile)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 10)

                List(DashboardTab.allCases, selection: $viewModel.selectedTab) { tab in
                    Label(tab.title, systemImage: tab.icon)
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.vertical, 3)
                        .tag(tab)
                }
                .listStyle(.sidebar)

                Divider()

                // Compact live footer in sidebar
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(viewModel.snapshot.ideaVPC.connected ? LegionTheme.batteryGood : LegionTheme.batteryWarn)
                            .frame(width: 7, height: 7)
                        Text(viewModel.snapshot.ideaVPC.connected ? "IdeaVPC Đã kết nối" : "Chưa kết nối SMC")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        if let cpu = viewModel.snapshot.ideaVPC.cpuTempC {
                            Text("CPU \(cpu)°C")
                        }
                        if let gpu = viewModel.snapshot.ideaVPC.gpuTempC {
                            Text("GPU \(gpu)°C")
                        }
                        Text("\(viewModel.snapshot.battery.percent)%")
                    }
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)

                    if let rel = viewModel.latestRelease, rel.isUpdateAvailable {
                        Link(destination: rel.htmlURL) {
                            Label("Có bản mới \(rel.tagName)", systemImage: "arrow.down.circle.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(LegionTheme.accentCyan)
                        }
                    } else {
                        Text("v\(UpdateChecker.currentVersion)")
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 230)
        } detail: {
            ZStack(alignment: .bottom) {
                Group {
                    switch viewModel.selectedTab {
                    case .overview:
                        OverviewTab(viewModel: viewModel)
                    case .power:
                        PowerTab(viewModel: viewModel)
                    case .display:
                        DisplayTab(viewModel: viewModel)
                    case .keyboard:
                        KeyboardTab(viewModel: viewModel)
                    case .automation:
                        AutomationTab(viewModel: viewModel)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(viewModel.selectedTab.title)

                if let toast = viewModel.toastMessage {
                    HStack(spacing: 8) {
                        Image(systemName: viewModel.toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(viewModel.toastIsError ? LegionTheme.thermalHot : LegionTheme.batteryGood)
                        Text(toast)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        Capsule(style: .continuous)
                            .fill(.regularMaterial)
                            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder((viewModel.toastIsError ? LegionTheme.thermalHot : LegionTheme.batteryGood).opacity(0.4), lineWidth: 1)
                            )
                    )
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.toastMessage)
        }
        .frame(minWidth: 820, minHeight: 540)
    }
}
