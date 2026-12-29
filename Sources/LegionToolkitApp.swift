import AppKit
import SwiftUI

@MainActor
final class AppCoordinator: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let viewModel = LegionViewModel()
    private var dashboardWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard so LaunchAgent + Login Items never spawn duplicate menu bar icons.
        if let bundleID = Bundle.main.bundleIdentifier {
            let myPID = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != myPID }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        // Support optional "--open-dashboard" launch flag for testing / direct launch
        if CommandLine.arguments.contains("--open-dashboard") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.openDashboard()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func openDashboard() {
        if let win = dashboardWindow {
            NSApp.setActivationPolicy(.regular)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = DashboardWindowView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: contentView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Legion Toolkit"
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        window.contentViewController = hosting
        window.minSize = NSSize(width: 820, height: 540)
        window.setContentSize(NSSize(width: 880, height: 600))
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self

        dashboardWindow = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === dashboardWindow {
            // Return cleanly to Menu Bar accessory mode when dashboard closes
            DispatchQueue.main.async {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
struct LegionToolkitApp: App {
    @NSApplicationDelegateAdaptor(AppCoordinator.self) private var coordinator

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(
                viewModel: coordinator.viewModel,
                openDashboard: {
                    coordinator.openDashboard()
                },
                quitApp: {
                    coordinator.quitApp()
                }
            )
        } label: {
            MenuBarStatusLabel(viewModel: coordinator.viewModel)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarStatusLabel: View {
    @ObservedObject var viewModel: LegionViewModel
    @Environment(\.colorScheme) private var colorScheme

    private static let thermalWarm = NSColor(srgbRed: 0.96, green: 0.62, blue: 0.18, alpha: 1.0)
    private static let thermalHot = NSColor(srgbRed: 0.95, green: 0.30, blue: 0.25, alpha: 1.0)

    private static func thermalColor(for celsius: Int, defaultColor: NSColor) -> NSColor {
        if celsius >= 85 { return thermalHot }
        if celsius >= 70 { return thermalWarm }
        return defaultColor
    }

    private func buildCompositeImage() -> NSImage? {
        let canvasHeight: CGFloat = 18.0
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

        let modeConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [viewModel.menuBarNSColor]))
        let modeSymbol = NSImage(systemSymbolName: viewModel.menuBarSymbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(modeConfig)

        let chipConfig = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .semibold)
        let cpuRawSymbol = NSImage(systemSymbolName: "cpu", accessibilityDescription: "CPU")?
            .withSymbolConfiguration(chipConfig)
        let gpuRawSymbol = NSImage(systemSymbolName: "display", accessibilityDescription: "GPU")?
            .withSymbolConfiguration(chipConfig)

        let modeWidth: CGFloat = modeSymbol?.size.width ?? 14.0
        let cpuWidth: CGFloat = cpuRawSymbol?.size.width ?? 13.0
        let gpuWidth: CGFloat = gpuRawSymbol?.size.width ?? 13.0

        let cpuTemp: Int? = viewModel.showMenuBarReadout ? viewModel.snapshot.ideaVPC.cpuTempC.flatMap { $0 > 0 ? $0 : nil } : nil
        let gpuTemp: Int? = viewModel.showMenuBarReadout ? viewModel.snapshot.ideaVPC.gpuTempC.flatMap { $0 > 0 ? $0 : nil } : nil

        let groupGap: CGFloat = 6.5
        let iconTextGap: CGFloat = 3.0
        let dummyAttrs: [NSAttributedString.Key: Any] = [.font: font]

        let cpuText = cpuTemp.map { "\($0)°" }
        let gpuText = gpuTemp.map { "\($0)°" }
        let cpuSize = cpuText.map { ($0 as NSString).size(withAttributes: dummyAttrs) } ?? .zero
        let gpuSize = gpuText.map { ($0 as NSString).size(withAttributes: dummyAttrs) } ?? .zero

        var totalWidth: CGFloat = modeWidth
        if cpuText != nil {
            totalWidth += groupGap + cpuWidth + iconTextGap + ceil(cpuSize.width)
        }
        if gpuText != nil {
            totalWidth += groupGap + gpuWidth + iconTextGap + ceil(gpuSize.width)
        }
        totalWidth = max(14.0, ceil(totalWidth + 1.0))

        let schemeHintDark = (colorScheme == .dark)
        let image = NSImage(size: NSSize(width: totalWidth, height: canvasHeight), flipped: false) { _ in
            let best = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua])
            let isDark = (best != nil) ? (best == .darkAqua) : schemeHintDark
            let fg = isDark ? NSColor(white: 1.0, alpha: 0.92) : NSColor(white: 0.0, alpha: 0.85)

            func drawTintedSymbol(_ base: NSImage?, in rect: NSRect, color: NSColor) {
                guard let base else { return }
                let tinted = NSImage(size: rect.size, flipped: false) { localRect in
                    base.draw(in: localRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                    color.setFill()
                    localRect.fill(using: .sourceIn)
                    return true
                }
                tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            func drawChipGroup(
                x: inout CGFloat,
                symbol: NSImage?,
                width: CGFloat,
                temp: Int,
                text: String,
                size: NSSize
            ) {
                let tint = Self.thermalColor(for: temp, defaultColor: fg)
                x += groupGap
                let sh = symbol?.size.height ?? 12.0
                let iconY = (canvasHeight - sh) / 2.0
                let iconRect = NSRect(x: x, y: iconY, width: width, height: sh)
                drawTintedSymbol(symbol, in: iconRect, color: tint)

                x += width + iconTextGap
                let textY = (canvasHeight - size.height) / 2.0 + 0.2
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: tint]
                (text as NSString).draw(at: NSPoint(x: x, y: textY), withAttributes: attrs)
                x += ceil(size.width)
            }

            var x: CGFloat = 0.0
            if let modeSymbol {
                let s = modeSymbol.size
                let rect = NSRect(x: x, y: (canvasHeight - s.height) / 2.0, width: s.width, height: s.height)
                modeSymbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
                x += s.width
            } else {
                x += modeWidth
            }

            if let cpuTemp, let cpuText {
                drawChipGroup(x: &x, symbol: cpuRawSymbol, width: cpuWidth, temp: cpuTemp, text: cpuText, size: cpuSize)
            }
            if let gpuTemp, let gpuText {
                drawChipGroup(x: &x, symbol: gpuRawSymbol, width: gpuWidth, temp: gpuTemp, text: gpuText, size: gpuSize)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    var body: some View {
        if let img = buildCompositeImage() {
            Image(nsImage: img)
        } else {
            Image(systemName: viewModel.menuBarSymbol)
        }
    }
}
