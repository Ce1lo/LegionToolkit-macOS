// SPDX-License-Identifier: GPL-2.0-only
import AppKit

/// Builds a fresh menu from the current hardware snapshot on the main thread.
/// Integrates ReYogaSMC controls with Legion Toolkit v1 extensions (AMDZenPM, Display, ScrollFlip, Caffeinate).
final class MenuBarControls: NSObject {
    private let manager: HardwareManager
    private let openControls: () -> Void
    private let openPerformance: () -> Void

    init(manager: HardwareManager, openControls: @escaping () -> Void, openPerformance: @escaping () -> Void) {
        self.manager = manager
        self.openControls = openControls
        self.openPerformance = openPerformance
    }

    func show(for button: NSStatusBarButton) {
        let menu = NSMenu()
        let identity = NSMenuItem(title: "Legion Toolkit · \(manager.localizedModelName)", action: nil, keyEquivalent: "")
        menu.addItem(identity)

        for reading in manager.monitoringReadings {
            let item = NSMenuItem(
                title: localizedMessage(reading.name) + ": " + MetricFormat.sensor(reading),
                action: nil,
                keyEquivalent: ""
            )
            item.toolTip = localizedMessage(reading.source)
            menu.addItem(item)
        }

        let zen = AMDZenPMManager.shared
        if zen.connected {
            var parts: [String] = []
            if let w = zen.telemetry.packagePowerWatts { parts.append(String(format: "Pkg %.1fW", w)) }
            if let b = zen.telemetry.boostEnabled { parts.append(b ? "Boost ON" : "Boost OFF") }
            parts.append("EPP \(zen.telemetry.epp)")
            menu.addItem(NSMenuItem(title: "Ryzen: " + parts.joined(separator: " · "), action: nil, keyEquivalent: ""))
        }

        if manager.monitoringReadings.isEmpty {
            menu.addItem(NSMenuItem(
                title: localizedMessage("No valid sensor readings available."),
                action: nil,
                keyEquivalent: ""
            ))
        }

        menu.addItem(.separator())

        // Thermal Profiles
        if manager.hasPowerProfiles {
            var modes = [
                (PowerProfileID.quiet, "leaf.fill"),
                (PowerProfileID.balanced, "speedometer"),
                (PowerProfileID.performance, "flame.fill")
            ]
            if manager.supportsCustomThermalMode {
                modes.append((PowerProfileID.custom, "slider.horizontal.3"))
            }
            for (mode, symbol) in modes {
                let item = NSMenuItem(
                    title: localizedMessage(controlValueLabel("SmartFanMode", target: mode)),
                    action: #selector(selectProfile(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.tag = mode
                item.state = manager.powerProfilesReady && manager.selectedPowerProfile == mode ? .on : .off
                item.isEnabled = manager.powerProfilesReady && manager.isProfileAvailable(mode)
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                menu.addItem(item)
            }

            // Custom Mode (0xFF) Sub-Profiles + Boost toggle
            if manager.powerProfile == PowerProfileID.custom && zen.connected && zen.telemetry.helperAvailable {
                let subItem = NSMenuItem(title: localizedMessage("Custom Sub-Profile (AMDZenPM)"), action: nil, keyEquivalent: "")
                let subMenu = NSMenu()
                for (idx, profile) in zen.subProfiles.enumerated() {
                    let pItem = NSMenuItem(
                        title: "\(profile.name) (\(profile.boostEnabled ? "Boost" : "No Boost") · EPP \(profile.epp))",
                        action: #selector(selectSubProfile(_:)),
                        keyEquivalent: ""
                    )
                    pItem.target = self
                    pItem.tag = idx
                    pItem.state = zen.activeSubProfileID == profile.id ? .on : .off
                    subMenu.addItem(pItem)
                }
                subMenu.addItem(.separator())
                let boostItem = NSMenuItem(
                    title: zen.telemetry.boostEnabled == true ? localizedMessage("Disable Boost") : localizedMessage("Enable Boost"),
                    action: #selector(toggleZenBoost),
                    keyEquivalent: ""
                )
                boostItem.target = self
                subMenu.addItem(boostItem)
                subItem.submenu = subMenu
                subItem.isEnabled = true
                menu.addItem(subItem)
            }
            menu.addItem(.separator())
        }

        // Display Submenu (HiDPI presets, 60Hz/165Hz, Display Overdrive)
        let disp = DisplayManager.shared
        let dispRoot = NSMenuItem(title: localizedMessage("Display"), action: nil, keyEquivalent: "")
        dispRoot.image = NSImage(systemSymbolName: "display", accessibilityDescription: nil)
        let dispMenu = NSMenu()
        if let cur = disp.currentMode {
            let curItem = NSMenuItem(title: "\(cur.badge) · \(cur.refreshRate) Hz", action: nil, keyEquivalent: "")
            curItem.isEnabled = false
            dispMenu.addItem(curItem)
            dispMenu.addItem(.separator())
        }
        for (idx, preset) in disp.presets.enumerated() {
            let pItem = NSMenuItem(title: preset.label, action: #selector(selectDisplayPreset(_:)), keyEquivalent: "")
            pItem.target = self
            pItem.tag = idx
            let active = disp.currentMode?.width == preset.width &&
                disp.currentMode?.height == preset.height &&
                disp.currentMode?.isHiDPI == preset.isHiDPI
            pItem.state = active ? .on : .off
            dispMenu.addItem(pItem)
        }
        if !disp.availableRefreshRates.isEmpty {
            dispMenu.addItem(.separator())
            for hz in disp.availableRefreshRates {
                let hItem = NSMenuItem(title: "\(hz) Hz", action: #selector(selectRefreshRate(_:)), keyEquivalent: "")
                hItem.target = self
                hItem.tag = hz
                hItem.state = disp.currentMode?.refreshRate == hz ? .on : .off
                dispMenu.addItem(hItem)
            }
        }
        if manager.hasOverDrive {
            dispMenu.addItem(.separator())
            let odItem = NSMenuItem(title: loc(.deviceDisplayOverdrive), action: #selector(toggleOverDrive), keyEquivalent: "")
            odItem.target = self
            odItem.state = manager.isOverDriveOn ? .on : .off
            dispMenu.addItem(odItem)
        }
        dispRoot.submenu = dispMenu
        dispRoot.isEnabled = true
        menu.addItem(dispRoot)

        // Quick Toggles
        let togglesMenu = NSMenu()
        if manager.hasConservation {
            let item = NSMenuItem(title: loc(.deviceConservation), action: #selector(toggleConservation), keyEquivalent: "")
            item.target = self
            item.state = manager.isConservationOn ? .on : .off
            togglesMenu.addItem(item)
        }
        if manager.hasRapidCharge {
            let item = NSMenuItem(title: loc(.deviceRapidCharge), action: #selector(toggleRapidCharge), keyEquivalent: "")
            item.target = self
            item.state = manager.isRapidChargeOn ? .on : .off
            togglesMenu.addItem(item)
        }
        if manager.featureStatus["FnlockMode"]?.available == true {
            let item = NSMenuItem(title: loc(.overviewShortcutFnLock), action: #selector(toggleFnLock), keyEquivalent: "")
            item.target = self
            item.state = manager.isFnLocked ? .on : .off
            togglesMenu.addItem(item)
        }
        if manager.hasTouchpadLock {
            let item = NSMenuItem(title: loc(.deviceTouchpadLock), action: #selector(toggleTouchpadLock), keyEquivalent: "")
            item.target = self
            item.state = manager.isTouchpadLocked ? .on : .off
            togglesMenu.addItem(item)
        }
        let util = SystemUtilitiesManager.shared
        let scrollItem = NSMenuItem(title: localizedMessage("Reverse external mouse scroll"), action: #selector(toggleScrollFlip), keyEquivalent: "")
        scrollItem.target = self
        scrollItem.state = util.scrollFlipEnabled ? .on : .off
        togglesMenu.addItem(scrollItem)

        let cafItem = NSMenuItem(title: localizedMessage("Prevent Sleep (Caffeinate)"), action: #selector(toggleCaffeinate), keyEquivalent: "")
        cafItem.target = self
        cafItem.state = util.caffeinateActive ? .on : .off
        togglesMenu.addItem(cafItem)

        let togglesRoot = NSMenuItem(title: localizedMessage("Quick Toggles"), action: nil, keyEquivalent: "")
        togglesRoot.image = NSImage(systemSymbolName: "switch.2", accessibilityDescription: nil)
        togglesRoot.submenu = togglesMenu
        togglesRoot.isEnabled = true
        menu.addItem(togglesRoot)

        menu.addItem(.separator())

        let performance = NSMenuItem(title: loc(.sidebarTabPerformance), action: #selector(showPerformance), keyEquivalent: "")
        performance.target = self
        menu.addItem(performance)

        let controls = NSMenuItem(title: localizedMessage("Open Legion Toolkit"), action: #selector(showControls), keyEquivalent: "")
        controls.target = self
        menu.addItem(controls)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: loc(.sidebarQuitApp), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        menu.autoenablesItems = false
        for item in menu.items where item.action == nil && item.submenu == nil {
            item.isEnabled = false
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    @objc private func selectProfile(_ item: NSMenuItem) {
        guard manager.powerProfilesReady else { return }
        manager.setPowerProfile(item.tag)
    }

    @objc private func selectSubProfile(_ item: NSMenuItem) {
        let profiles = AMDZenPMManager.shared.subProfiles
        guard item.tag >= 0, item.tag < profiles.count else { return }
        AMDZenPMManager.shared.applySubProfile(profiles[item.tag])
    }

    @objc private func toggleZenBoost() {
        let current = AMDZenPMManager.shared.telemetry.boostEnabled ?? true
        AMDZenPMManager.shared.apply(boost: !current)
    }

    @objc private func selectDisplayPreset(_ item: NSMenuItem) {
        let disp = DisplayManager.shared
        guard item.tag >= 0, item.tag < disp.presets.count else { return }
        let preset = disp.presets[item.tag]
        let curHz = disp.currentMode?.refreshRate
        let useHz = (curHz != nil && preset.availableHz.contains(curHz!)) ? curHz : preset.availableHz.max()
        _ = disp.switchMode(width: preset.width, height: preset.height, refreshRate: useHz, hiDPI: preset.isHiDPI)
    }

    @objc private func selectRefreshRate(_ item: NSMenuItem) {
        _ = DisplayManager.shared.setRefreshRate(item.tag)
    }

    @objc private func toggleOverDrive() { manager.toggleOverDrive() }
    @objc private func toggleConservation() { manager.toggleConservation() }
    @objc private func toggleRapidCharge() { manager.toggleRapidCharge() }
    @objc private func toggleFnLock() { manager.toggleFnLock() }
    @objc private func toggleTouchpadLock() { manager.toggleTouchpad() }
    @objc private func toggleScrollFlip() { SystemUtilitiesManager.shared.toggleScrollFlip() }
    @objc private func toggleCaffeinate() { SystemUtilitiesManager.shared.toggleCaffeinate() }
    @objc private func showControls() { openControls() }
    @objc private func showPerformance() { openPerformance() }
}
