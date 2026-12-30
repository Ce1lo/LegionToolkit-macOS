// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

struct UtilitiesControlsCard: View {
    @ObservedObject private var utilities = SystemUtilitiesManager.shared

    var body: some View {
        ControlSection(
            localizedMessage("Mouse & Power Utilities"),
            help: "Inverts discrete external mouse wheel scroll without affecting trackpad natural scrolling, falling back to com.local.mouse-scroll-flip LaunchAgent if Accessibility is not granted."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(localizedMessage("Reverse external mouse scroll"))
                                .font(.system(size: 12, weight: .medium))
                            Text(utilities.scrollFlipModeBadge)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .foregroundColor(utilities.isAnyScrollFlipActive ? AppTheme.connected : .secondary)
                                .background(
                                    (utilities.isAnyScrollFlipActive ? AppTheme.connected : Color.gray)
                                        .opacity(0.14)
                                )
                                .cornerRadius(5)
                        }
                        Text(utilities.scrollFlipStatusText)
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    Spacer()
                    if !utilities.accessibilityGranted && !utilities.launchAgentRunning {
                        Button(localizedMessage("Grant Accessibility")) {
                            utilities.requestAccessibility()
                        }
                        .controlSize(.small)
                    }
                    Toggle("", isOn: Binding(
                        get: { utilities.isAnyScrollFlipActive },
                        set: { utilities.setScrollFlipEnabled($0) }
                    )).labelsHidden()
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localizedMessage("Prevent Sleep (Caffeinate)"))
                            .font(.system(size: 12, weight: .medium))
                        Text(localizedMessage("Runs caffeinate -di while enabled; stops cleanly when the app quits."))
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { utilities.caffeinateActive },
                        set: { enabled in
                            if enabled { utilities.startCaffeinate() } else { utilities.stopCaffeinate() }
                        }
                    )).labelsHidden()
                }
                if !utilities.lastStatus.isEmpty {
                    Text(utilities.lastStatus).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
        }
        .onAppear {
            utilities.refreshLaunchAgentStatus()
        }
    }
}
