// SPDX-License-Identifier: GPL-2.0-only
import SwiftUI

struct RadeonControlsSection: View {
    @ObservedObject private var radeon = RadeonManager.shared
    private static let amdRed = Color(red: 0.90, green: 0.22, blue: 0.22)

    var body: some View {
        let t = radeon.telemetry
        ControlSection(
            localizedMessage("AMD Radeon 660M (Radeonized)"),
            help: "Live RBAMDFramebuffer, RembrandtGPUPeer, and LegionDGPUOff telemetry read directly from IOKit (no sudo)."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(t.available ? Self.amdRed : Color.secondary)
                                .frame(width: 8, height: 8)
                            Text(t.available ? t.model : localizedMessage("Radeon 660M not active in this boot"))
                                .font(.system(size: 13, weight: .semibold))
                        }
                        if t.available {
                            Text(String(
                                format: "%d MB UMA · %dx%d · Native %@ · Current %@",
                                t.vramTotalMB,
                                t.geoW,
                                t.geoH,
                                t.nativeHzText,
                                t.currentHzText
                            ))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        } else {
                            Text(localizedMessage("Switch boot mode below to Radeon 660M to activate live iGPU telemetry & battery savings."))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        if t.available {
                            Button(localizedMessage("Copy Diag")) {
                                radeon.copyDiagnostics()
                            }
                            .controlSize(.small)
                        }
                        Button(localizedMessage("Refresh")) {
                            radeon.refresh()
                        }
                        .controlSize(.small)
                    }
                }

                if t.available {
                    Divider()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                        tile("Display Modes", t.modeRefuse == 0 ? "\(t.modeCount) active" : "Refused (\(t.modeRefuse))")
                        tile("HiDPI (2x)", t.hidpiArmed ? "\(t.hidpiLogicalW)x\(t.hidpiLogicalH)" : "Off")
                        tile("Display Sleep", t.sleepArmed ? (t.sleepPMUp ? "PWM OK (\(t.sleepDarkens)↓/\(t.sleepLightens)↑)" : "No PM") : "Off")
                        tile("GPU IRQ", t.irqArmed ? "Active (\(t.irqTicks))" : "Polling")
                        tile("PAT WC", t.patState == 1 ? "Applied" : (t.patState == 2 ? "EFI OK" : "State \(t.patState)"))
                        tile("VCN 3.1", t.vcnStatic > 0 ? "Static OK" : (t.vcnPower > 0 ? "Powered" : "Off"))
                    }

                    if t.modeRefuse != 0 || t.modeCtl0 != 0 {
                        Text(String(
                            format: "DRR0: ctl0=0x%x min0=%u max0=%u · Modes: %@",
                            t.modeCtl0,
                            t.modeMin0,
                            t.modeMax0,
                            t.modeList.isEmpty ? "—" : t.modeList
                        ))
                        .font(.system(size: 11))
                        .foregroundColor(t.modeRefuse != 0 ? .orange : .secondary)
                    }

                    if t.dgpuOffPresent {
                        Divider()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(t.dgpuColdActive ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text("RTX 3060: \(t.dgpuStateSummary)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(t.dgpuColdActive ? .primary : .orange)
                        }
                    }

                    if !radeon.lastActionStatus.isEmpty {
                        Text(radeon.lastActionStatus)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .onAppear { radeon.startPolling() }
        .onDisappear { radeon.stopPolling() }
    }

    private func tile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundColor(.secondary)
            Text(value).font(.system(size: 12, weight: .semibold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }
}
