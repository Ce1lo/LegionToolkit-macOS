// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

struct AMDZenPMCustomCard: View {
    @ObservedObject var manager: HardwareManager
    @ObservedObject private var zenpm = AMDZenPMManager.shared
    @State private var eppDraft: Double = 128

    private var inCustomMode: Bool {
        manager.powerProfile == PowerProfileID.custom
    }

    var body: some View {
        if zenpm.connected {
            ControlSection(
                localizedMessage("Ryzen PM & Custom Sub-Profiles"),
                help: "AMDZenPM Turbo Boost and EPP presets apply ONLY inside Custom Mode (0xFF) so Quiet, Balanced and Performance stay untouched."
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    // Live telemetry strip
                    HStack(spacing: 12) {
                        if let pkgW = zenpm.telemetry.packagePowerWatts {
                            metricPill("Pkg", String(format: "%.1f W", pkgW), "bolt.fill")
                        }
                        if let freq = zenpm.telemetry.avgFreqMHz {
                            metricPill("Freq", String(format: "%.2f GHz", Double(freq) / 1000.0), "waveform")
                        }
                        metricPill("EPP", "\(zenpm.telemetry.epp)", "gauge.medium")
                        if let lo = zenpm.telemetry.minPerf, let hi = zenpm.telemetry.maxPerf {
                            metricPill("Limits", "\(lo)–\(hi)", "slider.horizontal.3")
                        }
                        if let boost = zenpm.telemetry.boostEnabled {
                            metricPill("Boost", boost ? "ON" : "OFF", boost ? "flame.fill" : "leaf.fill")
                        }
                        Spacer()
                    }

                    if !inCustomMode {
                        Text(localizedMessage("Switch to Custom Mode (0xFF) to edit Ryzen PM Sub-Profiles, Boost or EPP."))
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }

                    // Sub-Profile chips
                    HStack(spacing: 8) {
                        ForEach(zenpm.subProfiles) { profile in
                            let selected = zenpm.activeSubProfileID == profile.id && inCustomMode
                            Button(action: {
                                eppDraft = Double(profile.epp)
                                zenpm.applySubProfile(profile)
                            }) {
                                HStack(spacing: 6) {
                                    Image(systemName: profile.symbol)
                                        .font(.system(size: 11))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(profile.name).font(.system(size: 11, weight: .semibold))
                                        Text("\(profile.boostEnabled ? "Boost ON" : "Boost OFF") · EPP \(profile.epp) · \(profile.minPerf)–\(profile.maxPerf)")
                                            .font(.system(size: 9)).foregroundColor(.secondary)
                                    }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(selected ? AppTheme.accent.opacity(0.16) : Color.primary.opacity(0.05))
                                .cornerRadius(8)
                            }
                            .buttonStyle(PlainButtonStyle())
                            .disabled(!inCustomMode || zenpm.isApplying || !zenpm.telemetry.helperAvailable)
                        }
                    }

                    Divider()

                    // Manual Boost + EPP controls
                    HStack {
                        Text(localizedMessage("Turbo Boost")).font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button(zenpm.telemetry.boostEnabled == true ? localizedMessage("Disable Boost") : localizedMessage("Enable Boost")) {
                            let target = !(zenpm.telemetry.boostEnabled ?? true)
                            zenpm.apply(boost: target)
                        }
                        .controlSize(.small)
                        .disabled(!inCustomMode || zenpm.isApplying || !zenpm.telemetry.helperAvailable)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(localizedMessage("Energy Performance Preference (EPP)")).font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text("\(Int(eppDraft))").font(.system(size: 12, weight: .semibold))
                            Button(loc(.coolingApply)) {
                                zenpm.apply(epp: Int(eppDraft))
                            }
                            .controlSize(.small)
                            .disabled(!inCustomMode || zenpm.isApplying || !zenpm.telemetry.helperAvailable)
                        }
                        Slider(value: $eppDraft, in: 0 ... 255, step: 1)
                            .disabled(!inCustomMode || zenpm.isApplying || !zenpm.telemetry.helperAvailable)
                        HStack {
                            Text("0 (Performance)").font(.system(size: 10)).foregroundColor(.secondary)
                            Spacer()
                            Text("255 (Battery)").font(.system(size: 10)).foregroundColor(.secondary)
                        }
                    }

                    if !zenpm.telemetry.helperAvailable {
                        Text(localizedMessage("Helper /usr/local/bin/zenpm-ctl not found (read-only telemetry)."))
                            .font(.system(size: 11)).foregroundColor(.orange)
                    } else if !zenpm.statusMessage.isEmpty {
                        Text(zenpm.statusMessage).font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }
            }
            .onAppear {
                eppDraft = Double(zenpm.telemetry.epp)
                zenpm.refresh()
            }
            .onChange(of: zenpm.telemetry.epp) { _, newEPP in
                eppDraft = Double(newEPP)
            }
        }
    }

    private func metricPill(_ label: String, _ value: String, _ symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundColor(AppTheme.accent)
            Text(label).font(.system(size: 10)).foregroundColor(.secondary)
            Text(value).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(6)
    }
}
