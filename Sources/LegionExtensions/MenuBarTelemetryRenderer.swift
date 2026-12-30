// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Combine
import Darwin
import Foundation
import IOKit

/// Renders a crisp, Retina, color-coded 2-tier MenuBar readout for `NSStatusItem`:
///   [mode icon]   C 18%    G  8%
///                 52°      46°
/// Automatically adapts neutral colors to Light/Dark Menu Bar appearance.
final class MenuBarTelemetryRenderer {
    static let shared = MenuBarTelemetryRenderer()

    private weak var statusItem: NSStatusItem?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private let sampleQueue = DispatchQueue(label: "com.ce1lo.LegionToolkit.menubar-telemetry", qos: .utility)

    // Mach CPU tick snapshot for delta utilization calculation
    private var prevUser: UInt64 = 0
    private var prevSystem: UInt64 = 0
    private var prevIdle: UInt64 = 0
    private var prevNice: UInt64 = 0
    private var hasPrevTicks = false

    private var cpuLoadPct: Int?
    private var gpuLoadPct: Int?
    private var gpuFallbackTemp: Double = -1

    private init() {}

    func attach(to item: NSStatusItem?) {
        statusItem = item
        guard item != nil else {
            stop()
            return
        }

        cancellables.removeAll()
        let mgr = HardwareManager.shared
        Publishers.CombineLatest3(mgr.$powerProfile, mgr.$cpuTemp, mgr.$gpuTemp)
            .debounce(for: .milliseconds(120), scheduler: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.render()
            }
            .store(in: &cancellables)

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.sampleAndRender()
        }
        sampleAndRender()
    }

    func refreshNow() {
        sampleAndRender()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        cancellables.removeAll()
    }

    private func sampleAndRender() {
        sampleQueue.async { [weak self] in
            guard let self else { return }
            let cpu = self.sampleCPULoad()
            let (gpu, gpuTemp) = self.sampleGPUStats()
            DispatchQueue.main.async {
                if let cpu { self.cpuLoadPct = cpu }
                if let gpu { self.gpuLoadPct = gpu }
                if gpuTemp > 0 { self.gpuFallbackTemp = gpuTemp }
                self.render()
            }
        }
    }

    private func sampleCPULoad() -> Int? {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info_data_t()
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        let u = UInt64(info.cpu_ticks.0)
        let s = UInt64(info.cpu_ticks.1)
        let i = UInt64(info.cpu_ticks.2)
        let n = UInt64(info.cpu_ticks.3)

        defer {
            prevUser = u
            prevSystem = s
            prevIdle = i
            prevNice = n
            hasPrevTicks = true
        }

        guard hasPrevTicks else { return nil }
        let du = u >= prevUser ? u - prevUser : 0
        let ds = s >= prevSystem ? s - prevSystem : 0
        let di = i >= prevIdle ? i - prevIdle : 0
        let dn = n >= prevNice ? n - prevNice : 0
        let total = du + ds + di + dn
        guard total > 0 else { return nil }
        let busy = du + ds + dn
        return min(100, max(0, Int((Double(busy) / Double(total) * 100.0).rounded())))
    }

    private func sampleGPUStats() -> (util: Int?, temp: Double) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else {
            return (nil, -1)
        }
        defer { IOObjectRelease(iter) }

        var bestUtil: Int?
        var bestTemp: Double = -1
        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            if let props = IORegistryEntryCreateCFProperty(svc, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] {
                if let u = (props["Device Utilization %"] as? NSNumber)?.intValue {
                    bestUtil = max(bestUtil ?? 0, min(100, max(0, u)))
                }
                if let t = (props["Temperature(C)"] as? NSNumber)?.doubleValue, t > 0, t < 125 {
                    bestTemp = max(bestTemp, t)
                }
            }
        }
        return (bestUtil, bestTemp)
    }

    private func isDarkMenuBar(for button: NSStatusBarButton) -> Bool {
        let match = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }

    private func loadColor(_ pct: Int?, isDark: Bool) -> NSColor {
        guard let pct else {
            return isDark ? NSColor(white: 0.65, alpha: 1.0) : NSColor(white: 0.45, alpha: 1.0)
        }
        if pct >= 80 { return NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0) } // Red
        if pct >= 50 { return NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0) } // Amber
        return isDark ? .white : NSColor(white: 0.12, alpha: 1.0)
    }

    private func tempColor(_ celsius: Double, isGPU: Bool, isDark: Bool) -> NSColor {
        guard celsius > 0 else {
            return isDark ? NSColor(white: 0.60, alpha: 1.0) : NSColor(white: 0.45, alpha: 1.0)
        }
        let hotThreshold = isGPU ? 83.0 : 85.0
        let warmThreshold = isGPU ? 75.0 : 75.0
        if celsius >= hotThreshold { return NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0) } // Red
        if celsius >= warmThreshold { return NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0) } // Amber
        if celsius >= 60.0 { return NSColor(srgbRed: 0.20, green: 0.83, blue: 0.60, alpha: 1.0) } // Emerald
        return NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0) // Sky Blue
    }

    private func render() {
        guard let button = statusItem?.button else { return }
        let mgr = HardwareManager.shared
        let dark = isDarkMenuBar(for: button)
        let mode = mgr.powerProfile

        let cpuTemp = mgr.cpuTemp
        let gpuTemp = mgr.gpuTemp > 0 ? mgr.gpuTemp : gpuFallbackTemp

        let totalWidth: CGFloat = 104
        let height: CGFloat = 22
        let size = NSSize(width: totalWidth, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            // 1. Active thermal mode icon (tinted)
            let symbolName: String
            let tint: NSColor
            if mode == PowerProfileID.quiet || mode == PowerProfileID.balanced ||
                mode == PowerProfileID.performance || mode == PowerProfileID.custom {
                symbolName = ReYogaBrand.controlSymbol("SmartFanMode", value: mode)
                tint = ReYogaBrand.thermalAccentColor(mode) ?? (dark ? .white : .black)
            } else {
                symbolName = "bolt.shield.fill"
                tint = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
            }

            if let baseIcon = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Legion Toolkit") {
                let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
                let colored = baseIcon.withSymbolConfiguration(cfg) ?? baseIcon
                let iconSize = colored.size
                let aspect = iconSize.height > 0 ? iconSize.width / iconSize.height : 1.0
                let drawH: CGFloat = 13.5
                let drawW: CGFloat = min(15.0, drawH * aspect)
                let iconRect = NSRect(x: 1, y: (height - drawH) / 2, width: drawW, height: drawH)
                colored.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            let labelFont = NSFont.monospacedSystemFont(ofSize: 7.5, weight: .bold)
            let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold)
            let labelColor = dark ? NSColor(white: 0.72, alpha: 0.95) : NSColor(white: 0.35, alpha: 0.95)

            func drawColumn(x: CGFloat, tag: String, loadPct: Int?, tempC: Double, isGPU: Bool) {
                let loadText = loadPct.map { String(format: "%2d%%", $0) } ?? "--%"
                let tempText = tempC > 0 ? String(format: "%2d°C", Int(tempC.rounded())) : "--°"

                // Top row: Tag + Load %
                let topAttr = NSMutableAttributedString(
                    string: tag,
                    attributes: [.font: labelFont, .foregroundColor: labelColor]
                )
                topAttr.append(NSAttributedString(
                    string: loadText,
                    attributes: [.font: valueFont, .foregroundColor: self.loadColor(loadPct, isDark: dark)]
                ))
                topAttr.draw(at: NSPoint(x: x, y: 10.5))

                // Bottom row: Temp aligned under load
                let botAttr = NSAttributedString(
                    string: tempText,
                    attributes: [.font: valueFont, .foregroundColor: self.tempColor(tempC, isGPU: isGPU, isDark: dark)]
                )
                botAttr.draw(at: NSPoint(x: x + 6.5, y: 0.5))
            }

            drawColumn(x: 19, tag: "C", loadPct: self.cpuLoadPct, tempC: cpuTemp, isGPU: false)
            drawColumn(x: 62, tag: "G", loadPct: self.gpuLoadPct, tempC: gpuTemp, isGPU: true)
            return true
        }

        image.isTemplate = false
        button.image = image
        button.title = ""
        button.imagePosition = .imageOnly
    }
}
