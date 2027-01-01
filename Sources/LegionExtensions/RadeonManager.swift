// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Combine
import Foundation
import IOKit

struct RadeonTelemetrySnapshot: Equatable {
    var available: Bool = false
    var model: String = "AMD Radeon 660M"
    var vramTotalMB: Int = 0
    var geoW: Int = 0
    var geoH: Int = 0

    // Native refresh & DRR mode table
    var nativeArmed: Bool = false
    var nativeMhz: Int = 0
    var nativeWhy: Int = 0
    var modeArmed: Bool = false
    var modeCount: Int = 0
    var modeRefuse: Int = 0
    var modeCurMhz: Int = 0
    var modeList: String = ""
    var modeCtl0: UInt32 = 0
    var modeMin0: UInt32 = 0
    var modeMax0: UInt32 = 0
    var modeSwitches: UInt64 = 0

    // HiDPI & Display Sleep Backlight & EDID
    var hidpiArmed: Bool = false
    var hidpiLogicalW: Int = 0
    var hidpiLogicalH: Int = 0
    var hidpiFlagsGiven: UInt64 = 0
    var blArmed: Bool = false
    var sleepArmed: Bool = false
    var sleepPMUp: Bool = false
    var sleepDark: Bool = false
    var sleepDarkens: UInt64 = 0
    var sleepLightens: UInt64 = 0
    var ddcArmed: Bool = false
    var ddcReady: Bool = false

    // Peer / Accelerator diagnostics (RBGPUDiag)
    var peerAvailable: Bool = false
    var irqArmed: Bool = false
    var irqTicks: UInt64 = 0
    var patState: Int = 0
    var vblRetArmed: Bool = false
    var vcnPower: Int = 0
    var vcnStatic: Int = 0
    var boardMatch82RD: Bool = false

    // LegionDGPUOff state (RTX 3060 powered down while running on 660M)
    var dgpuOffPresent: Bool = false
    var dgpuColdActive: Bool = false
    var dgpuVendorAfter: UInt32 = 0
    var dgpuGstaAfter: UInt32 = 0
    var dgpuWakeReapply: UInt32 = 0
    var dgpuRetriedS4FG: Bool = false

    var nativeHzText: String {
        nativeMhz > 0 ? String(format: "%.2f Hz", Double(nativeMhz) / 1000.0) : "—"
    }

    var currentHzText: String {
        modeCurMhz > 0 ? String(format: "%.2f Hz", Double(modeCurMhz) / 1000.0) : nativeHzText
    }

    var dgpuStateSummary: String {
        guard dgpuOffPresent else { return "LegionDGPUOff not loaded" }
        let vid = String(format: "0x%04x", dgpuVendorAfter)
        let state = dgpuColdActive ? "D3cold OFF" : "ACTIVE"
        return "\(state) (VID \(vid), GSTA \(dgpuGstaAfter), wake reapply \(dgpuWakeReapply))"
    }

    func formattedDiagnostics() -> String {
        var lines: [String] = []
        lines.append("=== Radeon 660M / Radeonized Diagnostics ===")
        lines.append("Model: \(model) | VRAM: \(vramTotalMB) MB | Raster: \(geoW)x\(geoH)")
        lines.append("Native: \(nativeHzText) (armed=\(nativeArmed), why=\(nativeWhy))")
        lines.append("Modes: count=\(modeCount) cur=\(currentHzText) armed=\(modeArmed) refuse=\(modeRefuse) switches=\(modeSwitches)")
        lines.append("ModeList: \(modeList.isEmpty ? "—" : modeList)")
        lines.append(String(format: "DRR0: ctl0=0x%x min0=%u max0=%u", modeCtl0, modeMin0, modeMax0))
        lines.append("HiDPI: armed=\(hidpiArmed) logical=\(hidpiLogicalW)x\(hidpiLogicalH) given=\(hidpiFlagsGiven)")
        lines.append("Backlight/Sleep: bl=\(blArmed) fbsleep=\(sleepArmed) pmUp=\(sleepPMUp) dark=\(sleepDark) darkens=\(sleepDarkens) lightens=\(sleepLightens)")
        lines.append("DDC EDID: armed=\(ddcArmed) ready=\(ddcReady)")
        lines.append("Peer: avail=\(peerAvailable) irq=\(irqArmed) (ticks=\(irqTicks)) pat=\(patState) vblret=\(vblRetArmed) vcnpower=\(vcnPower) vcnstatic=\(vcnStatic)")
        lines.append("RTX 3060 (LegionDGPUOff): \(dgpuStateSummary)")
        return lines.joined(separator: "\n")
    }
}

/// Reads live RBAMDFramebuffer, RembrandtGPUPeer, and LegionDGPUOff properties
/// directly from IOKit (zero sudo, relaxed 4s AC / 8s battery polling, no-op when inactive).
final class RadeonManager: ObservableObject {
    static let shared = RadeonManager()

    @Published private(set) var telemetry = RadeonTelemetrySnapshot()
    @Published private(set) var lastActionStatus: String = ""

    private var timer: Timer?
    private var pollCount = 0

    private init() {
        refresh()
    }

    func startPolling() {
        guard timer == nil else { return }
        refresh()
        // 4s tick; on battery we only refresh every other tick (8s effective).
        timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.pollCount &+= 1
            let onBattery = HardwareManager.shared.liveBattery?.externalPower.map { !$0 } ?? false
            if onBattery && (self.pollCount % 2 != 0) {
                return
            }
            if !self.telemetry.available && !self.telemetry.dgpuOffPresent && (self.pollCount % 4 != 0) {
                return
            }
            self.refresh()
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        var snap = RadeonTelemetrySnapshot()

        if let props = readServiceProps("RBAMDFramebuffer") {
            snap.available = true
            snap.model = (props["model"] as? String) ?? "AMD Radeon 660M"
            snap.vramTotalMB = intVal(props["VRAM,totalMB"])
            snap.geoW = intVal(props["RBFBGeoW"])
            snap.geoH = intVal(props["RBFBGeoH"])

            snap.nativeArmed = boolVal(props["RBFBNativeArmed"])
            snap.nativeMhz = intVal(props["RBFBNativeMhz"])
            snap.nativeWhy = intVal(props["RBFBNativeWhy"])
            snap.modeArmed = boolVal(props["RBFBModeArmed"])
            snap.modeCount = intVal(props["RBFBModeCount"])
            snap.modeRefuse = intVal(props["RBFBModeRefuse"])
            snap.modeCurMhz = intVal(props["RBFBModeCurMhz"])
            snap.modeList = (props["RBFBModeList"] as? String) ?? ""
            snap.modeCtl0 = u32Val(props["RBFBModeCtl0"])
            snap.modeMin0 = u32Val(props["RBFBModeMin0"])
            snap.modeMax0 = u32Val(props["RBFBModeMax0"])
            snap.modeSwitches = u64Val(props["RBFBModeSwitches"])

            snap.hidpiArmed = boolVal(props["RBFBHiDpiArmed"])
            snap.hidpiLogicalW = intVal(props["RBFBHiDpiLogicalW"])
            snap.hidpiLogicalH = intVal(props["RBFBHiDpiLogicalH"])
            snap.hidpiFlagsGiven = u64Val(props["RBFBHiDpiGiven"])
            snap.blArmed = boolVal(props["RBFBBlArmed"])
            snap.sleepArmed = boolVal(props["RBFBSlArmed"])
            snap.sleepPMUp = boolVal(props["RBFBSlPMUp"])
            snap.sleepDark = u64Val(props["RBFBSlDark"]) != 0
            snap.sleepDarkens = u64Val(props["RBFBSlDarkens"])
            snap.sleepLightens = u64Val(props["RBFBSlLightens"])
            snap.ddcArmed = boolVal(props["RBFBDDCArmed"])
            snap.ddcReady = boolVal(props["RBFBDDCReady"])
        }

        if let peer = readServiceProps("RembrandtGPUPeer") {
            snap.peerAvailable = true
            if let diag = peer["RBGPUDiag"] as? [String: Any] {
                snap.irqArmed = u64Val(diag["irqboot_armed"]) != 0
                snap.irqTicks = u64Val(diag["irqboot_ticks"])
                snap.patState = intVal(diag["pat_state"])
                snap.vblRetArmed = u64Val(diag["vblret_armed"]) != 0
                snap.vcnPower = intVal(diag["vcnpower_ok"])
                snap.vcnStatic = intVal(diag["vcnstatic_applied"])
            }
        }

        if let off = readServiceProps("LegionDGPUOff") {
            snap.dgpuOffPresent = true
            snap.dgpuColdActive = boolVal(off["D3ColdActive"])
            snap.dgpuVendorAfter = u32Val(off["PCI_VendorID_After"])
            snap.dgpuGstaAfter = u32Val(off["GSTA_After"])
            snap.dgpuWakeReapply = u32Val(off["WakeReapplyCount"])
            snap.dgpuRetriedS4FG = boolVal(off["RetriedS4FG"])
        }

        DispatchQueue.main.async {
            if self.telemetry != snap {
                self.telemetry = snap
            }
        }
    }

    func copyDiagnostics() {
        let text = telemetry.formattedDiagnostics()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastActionStatus = localizedMessage("Copied Radeon 660M diagnostics to clipboard.")
    }

    private func readServiceProps(_ className: String) -> [String: Any]? {
        let matching = IOServiceMatching(className)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return dict
    }

    private func boolVal(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.intValue != 0 }
        return false
    }

    private func intVal(_ v: Any?) -> Int {
        (v as? NSNumber)?.intValue ?? 0
    }

    private func u32Val(_ v: Any?) -> UInt32 {
        (v as? NSNumber)?.uint32Value ?? 0
    }

    private func u64Val(_ v: Any?) -> UInt64 {
        (v as? NSNumber)?.uint64Value ?? 0
    }
}
