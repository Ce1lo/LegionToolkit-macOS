// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

struct UtilitiesControlsCard: View {
    @ObservedObject private var utilities = SystemUtilitiesManager.shared

    var body: some View {
        ControlSection(localizedMessage("Mouse & Power Utilities"), help: "Inverts discrete external mouse wheel scroll without affecting trackpad natural scrolling, and toggles sleep prevention.") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localizedMessage("Reverse external mouse scroll")).font(.system(size: 12, weight: .medium))
                        Text(localizedMessage("Keeps trackpad natural scroll intact."))
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    Spacer()
                    if !utilities.accessibilityGranted {
                        Button(localizedMessage("Grant Accessibility")) {
                            utilities.requestAccessibility()
                        }
                        .controlSize(.small)
                    }
                    Toggle("", isOn: $utilities.scrollFlipEnabled).labelsHidden()
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localizedMessage("Prevent Sleep (Caffeinate)")).font(.system(size: 12, weight: .medium))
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
    }
}
