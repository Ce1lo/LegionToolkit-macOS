// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Combine
import Darwin
import Foundation
import IOKit

/// Renders a crisp, Retina, color-coded 2-tier MenuBar readout for `NSStatusItem`:
///   [mode icon]  [cpu icon] 18%   [display icon]  8%
///                           52°C                  46°C
/// Automatically adapts neutral colors to Light/Dark Menu Bar appearance.
final class MenuBarTelemetryRenderer {
    static let shared = MenuBarTelemetryRenderer()

    private weak var statusItem: NSStatusItem?
    private var timer: Timer?
    private var pollTick = 0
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
            guard let self else { return }
            self.pollTick &+= 1
            let onBattery = HardwareManager.shared.liveBattery?.externalPower.map { !$0 } ?? false
            if onBattery && self.pollTick % 3 != 0 { return }
            self.sampleAndRender()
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

        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold)
        let metricIconColor = dark ? NSColor(white: 0.85, alpha: 0.95) : NSColor(white: 0.25, alpha: 0.95)
        let metricIconCfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [metricIconColor]))
        let cpuSymbol = NSImage(systemSymbolName: "cpu", accessibilityDescription: "CPU")?
            .withSymbolConfiguration(metricIconCfg)
        let gpuSymbol = NSImage(systemSymbolName: "display", accessibilityDescription: "GPU")?
            .withSymbolConfiguration(metricIconCfg)

        let cpuLoadText = cpuLoadPct.map { String(format: "%2d%%", $0) } ?? "--%"
        let cpuTempText = cpuTemp > 0 ? String(format: "%2d°C", Int(cpuTemp.rounded())) : "--°"
        let gpuLoadText = gpuLoadPct.map { String(format: "%2d%%", $0) } ?? "--%"
        let gpuTempText = gpuTemp > 0 ? String(format: "%2d°C", Int(gpuTemp.rounded())) : "--°"

        let textAttrs: [NSAttributedString.Key: Any] = [.font: valueFont]
        let minTextColW: CGFloat = 23.0
        let cpuTextW = max(
            minTextColW,
            ceil(max(
                (cpuLoadText as NSString).size(withAttributes: textAttrs).width,
                (cpuTempText as NSString).size(withAttributes: textAttrs).width
            ))
        )
        let gpuTextW = max(
            minTextColW,
            ceil(max(
                (gpuLoadText as NSString).size(withAttributes: textAttrs).width,
                (gpuTempText as NSString).size(withAttributes: textAttrs).width
            ))
        )

        func scaledIconSize(_ img: NSImage?, targetH: CGFloat, maxW: CGFloat) -> NSSize {
            guard let img, img.size.height > 0 else { return NSSize(width: 12.0, height: targetH) }
            let aspect = img.size.width / img.size.height
            return NSSize(width: min(maxW, targetH * aspect), height: targetH)
        }

        let modeSymbolName: String
        let modeTint: NSColor
        if mode == PowerProfileID.quiet || mode == PowerProfileID.balanced ||
            mode == PowerProfileID.performance || mode == PowerProfileID.custom {
            modeSymbolName = ReYogaBrand.controlSymbol("SmartFanMode", value: mode)
            modeTint = ReYogaBrand.thermalAccentColor(mode) ?? (dark ? .white : .black)
        } else {
            modeSymbolName = "bolt.shield.fill"
            modeTint = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
        }

        let modeColored = NSImage(systemSymbolName: modeSymbolName, accessibilityDescription: "Legion Toolkit").map { base in
            let cfg = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [modeTint]))
            return base.withSymbolConfiguration(cfg) ?? base
        }

        let modeDrawSize = scaledIconSize(modeColored, targetH: 16.5, maxW: 19.0)
        let cpuDrawSize = scaledIconSize(cpuSymbol, targetH: 14.5, maxW: 16.5)
        let gpuDrawSize = scaledIconSize(gpuSymbol, targetH: 14.5, maxW: 16.5)

        let modeX: CGFloat = 2.0
        let modeGap: CGFloat = 7.0
        let groupGap: CGFloat = 6.0
        let iconTextGap: CGFloat = 3.0
        let cpuX = modeX + modeDrawSize.width + modeGap
        let gpuX = cpuX + cpuDrawSize.width + iconTextGap + cpuTextW + groupGap
        let totalWidth = ceil(gpuX + gpuDrawSize.width + iconTextGap + gpuTextW + 2.0)
        let height: CGFloat = 22
        let size = NSSize(width: totalWidth, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            // 1. Active thermal mode icon (tinted)
            if let colored = modeColored {
                let iconRect = NSRect(x: modeX, y: (height - modeDrawSize.height) / 2, width: modeDrawSize.width, height: modeDrawSize.height)
                colored.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            func drawColumn(
                x: CGFloat,
                symbol: NSImage?,
                drawSize: NSSize,
                loadText: String,
                loadPct: Int?,
                tempText: String,
                tempC: Double,
                isGPU: Bool
            ) {
                if let symbol {
                    let iconRect = NSRect(x: x, y: (height - drawSize.height) / 2, width: drawSize.width, height: drawSize.height)
                    symbol.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                }

                let textX = x + drawSize.width + iconTextGap

                // Top row: Load %
                let topAttr = NSAttributedString(
                    string: loadText,
                    attributes: [.font: valueFont, .foregroundColor: self.loadColor(loadPct, isDark: dark)]
                )
                topAttr.draw(at: NSPoint(x: textX, y: 10.5))

                // Bottom row: Temp aligned directly under load
                let botAttr = NSAttributedString(
                    string: tempText,
                    attributes: [.font: valueFont, .foregroundColor: self.tempColor(tempC, isGPU: isGPU, isDark: dark)]
                )
                botAttr.draw(at: NSPoint(x: textX, y: 0.5))
            }

            drawColumn(
                x: cpuX,
                symbol: cpuSymbol,
                drawSize: cpuDrawSize,
                loadText: cpuLoadText,
                loadPct: self.cpuLoadPct,
                tempText: cpuTempText,
                tempC: cpuTemp,
                isGPU: false
            )
            drawColumn(
                x: gpuX,
                symbol: gpuSymbol,
                drawSize: gpuDrawSize,
                loadText: gpuLoadText,
                loadPct: self.gpuLoadPct,
                tempText: gpuTempText,
                tempC: gpuTemp,
                isGPU: true
            )
            return true
        }

        image.isTemplate = false
        button.image = image
        button.title = ""
        button.imagePosition = .imageOnly
    }
}
