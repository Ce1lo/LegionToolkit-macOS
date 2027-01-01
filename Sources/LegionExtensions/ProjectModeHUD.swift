// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import Carbon
import CoreGraphics
import Foundation
import IOKit
import IOKit.graphics
import SwiftUI

enum ProjectDisplayMode: Int, CaseIterable, Identifiable {
    case pcOnly = 0
    case duplicate = 1
    case extend = 2
    case secondOnly = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .pcOnly: return "Chỉ màn laptop"
        case .duplicate: return "Nhân đôi"
        case .extend: return "Mở rộng"
        case .secondOnly: return "Chỉ màn rời"
        }
    }

    var subtitle: String {
        switch self {
        case .pcOnly: return "Tắt màn rời, chỉ dùng màn trong"
        case .duplicate: return "Hiển thị giống nhau cả hai màn"
        case .extend: return "Dùng song song hai màn hình"
        case .secondOnly: return "Ngắt hẳn màn lap (0 nits, tiết kiệm GPU)"
        }
    }

    var symbol: String {
        switch self {
        case .pcOnly: return "laptopcomputer"
        case .duplicate: return "rectangle.on.rectangle"
        case .extend: return "rectangle.split.2x1"
        case .secondOnly: return "display"
        }
    }
}

final class ProjectModeManager: ObservableObject {
    static let shared = ProjectModeManager()

    private typealias CGSConfigureDisplayEnabledFn = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError
    private var fnConfigureEnabled: CGSConfigureDisplayEnabledFn?
    private var hotKeyRef: EventHotKeyRef?
    private var hudNavHotKeys: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var hudPanel: NSPanel?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?
    private var clickMonitor: Any?
    private var dismissTimer: Timer?
    private var started = false
    private var reconfigRegistered = false

    @Published private(set) var currentMode: ProjectDisplayMode = .extend
    @Published private(set) var selectedIndex: Int = ProjectDisplayMode.extend.rawValue
    @Published private(set) var hasExternalDisplay: Bool = false
    @Published private(set) var lastStatus: String = ""

    private init() {
        if let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
           let ptr = dlsym(cg, "CGSConfigureDisplayEnabled") {
            fnConfigureEnabled = unsafeBitCast(ptr, to: CGSConfigureDisplayEnabledFn.self)
        }
        refreshState()
    }

    private static let savedLayoutKey = "legion.toolkit.projectMode.extendLayout"

    private func displayHardwareKey(_ id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }

    private func saveExtendLayoutIfActive() {
        let (builtinOpt, externals) = allOnlineDisplays()
        guard let builtin = builtinOpt, !externals.isEmpty else { return }
        guard CGDisplayIsActive(builtin) != 0,
              externals.contains(where: { CGDisplayIsActive($0) != 0 }) else { return }
        let mirrored = externals.contains { CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay } ||
            CGDisplayMirrorsDisplay(builtin) != kCGNullDirectDisplay
        guard !mirrored else { return }

        var dict: [String: [Int]] = [:]
        var all: [CGDirectDisplayID] = [builtin] + externals
        for id in all where CGDisplayIsActive(id) != 0 {
            let origin = CGDisplayBounds(id).origin
            let isMain = (id == CGMainDisplayID()) ? 1 : 0
            dict[displayHardwareKey(id)] = [Int(origin.x.rounded()), Int(origin.y.rounded()), isMain]
        }
        if dict.count >= 2 {
            UserDefaults.standard.set(dict, forKey: Self.savedLayoutKey)
        }
    }

    private func restoreExtendLayout(in config: CGDisplayConfigRef, displays: [CGDirectDisplayID]) {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.savedLayoutKey) as? [String: [Int]],
              !saved.isEmpty else { return }
        // Apply main display at (0, 0) first so macOS preserves the primary screen & menu bar.
        let ordered = displays.sorted { a, b in
            let ma = saved[displayHardwareKey(a)]?.dropFirst(2).first ?? 0
            let mb = saved[displayHardwareKey(b)]?.dropFirst(2).first ?? 0
            return ma > mb
        }
        for id in ordered {
            if let entry = saved[displayHardwareKey(id)], entry.count >= 2 {
                let x = Int32(entry[0])
                let y = Int32(entry[1])
                _ = CGConfigureDisplayOrigin(config, id, x, y)
            }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        registerHotKey()
        registerReconfigCallback()
        refreshState()
        saveExtendLayoutIfActive()
    }

    // MARK: - Display Enumeration & Hardware Power

    private func allOnlineDisplays() -> (builtin: CGDirectDisplayID?, externals: [CGDirectDisplayID]) {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return (nil, []) }
        var builtin: CGDirectDisplayID?
        var externals: [CGDirectDisplayID] = []
        for i in 0..<Int(count) {
            let id = ids[i]
            if CGDisplayIsBuiltin(id) != 0 {
                builtin = id
            } else {
                externals.append(id)
            }
        }
        return (builtin, externals)
    }

    private func setBuiltinPanelPower(on: Bool) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleBacklightDisplay"), &iter) == KERN_SUCCESS else {
            return
        }
        defer { IOObjectRelease(iter) }
        let svc = IOIteratorNext(iter)
        guard svc != 0 else { return }
        defer { IOObjectRelease(svc) }
        let val: Int32 = on ? 2 : 0 // kIODisplayPowerStateOn=2, kIODisplayPowerStateOff=0
        let dict: CFDictionary = ["dsyp" as CFString: val as CFNumber] as CFDictionary
        _ = IORegistryEntrySetCFProperties(svc, dict)
    }

    func refreshState() {
        let (builtin, externals) = allOnlineDisplays()
        let hasExt = !externals.isEmpty
        let builtinActive = builtin.map { CGDisplayIsActive($0) != 0 } ?? false
        let anyExtActive = externals.contains { CGDisplayIsActive($0) != 0 }
        let anyMirror = externals.contains { CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay } ||
            (builtin.map { CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay } ?? false)

        let mode: ProjectDisplayMode
        if !hasExt || (builtinActive && !anyExtActive) {
            mode = .pcOnly
        } else if !builtinActive && anyExtActive {
            mode = .secondOnly
        } else if anyMirror {
            mode = .duplicate
        } else {
            mode = .extend
        }

        DispatchQueue.main.async {
            self.hasExternalDisplay = hasExt
            self.currentMode = mode
            if self.hudPanel?.isVisible != true {
                self.selectedIndex = mode.rawValue
            }
        }
    }

    func isModeAvailable(_ mode: ProjectDisplayMode) -> Bool {
        mode == .pcOnly || hasExternalDisplay
    }

    @discardableResult
    func applyMode(_ mode: ProjectDisplayMode) -> (Bool, String) {
        let (builtinOpt, externals) = allOnlineDisplays()
        guard let fnEnabled = fnConfigureEnabled else {
            let msg = "Không tìm thấy CGSConfigureDisplayEnabled."
            DispatchQueue.main.async { self.lastStatus = msg }
            return (false, msg)
        }
        if mode != .pcOnly && externals.isEmpty {
            let msg = "Chưa cắm màn hình rời."
            DispatchQueue.main.async { self.lastStatus = msg }
            return (false, msg)
        }

        if currentMode == .extend && mode != .extend {
            saveExtendLayoutIfActive()
        }

        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let config = cfg else {
            let msg = "CGBeginDisplayConfiguration thất bại."
            DispatchQueue.main.async { self.lastStatus = msg }
            return (false, msg)
        }

        switch mode {
        case .pcOnly:
            guard let builtin = builtinOpt else {
                CGCompleteDisplayConfiguration(config, .forSession)
                let msg = "Không phát hiện màn laptop đang kết nối — giữ nguyên màn rời để tránh tắt đen."
                DispatchQueue.main.async { self.lastStatus = msg }
                return (false, msg)
            }
            _ = fnEnabled(config, builtin, true)
            _ = CGConfigureDisplayMirrorOfDisplay(config, builtin, kCGNullDirectDisplay)
            for ext in externals {
                _ = CGConfigureDisplayMirrorOfDisplay(config, ext, kCGNullDirectDisplay)
                _ = fnEnabled(config, ext, false)
            }
        case .duplicate:
            if let builtin = builtinOpt {
                _ = fnEnabled(config, builtin, true)
                _ = CGConfigureDisplayMirrorOfDisplay(config, builtin, kCGNullDirectDisplay)
                for ext in externals {
                    _ = fnEnabled(config, ext, true)
                    _ = CGConfigureDisplayMirrorOfDisplay(config, ext, builtin)
                }
            }
        case .extend:
            var allIds: [CGDirectDisplayID] = []
            if let builtin = builtinOpt {
                _ = fnEnabled(config, builtin, true)
                _ = CGConfigureDisplayMirrorOfDisplay(config, builtin, kCGNullDirectDisplay)
                allIds.append(builtin)
            }
            for ext in externals {
                _ = fnEnabled(config, ext, true)
                _ = CGConfigureDisplayMirrorOfDisplay(config, ext, kCGNullDirectDisplay)
                allIds.append(ext)
            }
            restoreExtendLayout(in: config, displays: allIds)
        case .secondOnly:
            for ext in externals {
                _ = fnEnabled(config, ext, true)
                _ = CGConfigureDisplayMirrorOfDisplay(config, ext, kCGNullDirectDisplay)
            }
            if let builtin = builtinOpt {
                setBuiltinPanelPower(on: false)
                _ = fnEnabled(config, builtin, false)
            }
        }

        let err = CGCompleteDisplayConfiguration(config, .forSession)
        if err != .success {
            let msg = "Chuyển chế độ màn hình thất bại (mã \(err.rawValue))."
            if mode == .secondOnly { setBuiltinPanelPower(on: true) }
            DispatchQueue.main.async { self.lastStatus = msg }
            return (false, msg)
        }

        if mode != .secondOnly {
            setBuiltinPanelPower(on: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.refreshState()
            DisplayManager.shared.refresh()
        }
        let msg = "Đã chuyển: \(mode.title)"
        DispatchQueue.main.async {
            self.currentMode = mode
            self.selectedIndex = mode.rawValue
            self.lastStatus = msg
        }
        return (true, msg)
    }

    // MARK: - Safety Reconfiguration Watch (never strand user on dark laptop)

    private func registerReconfigCallback() {
        guard !reconfigRegistered else { return }
        reconfigRegistered = true
        let cb: CGDisplayReconfigurationCallBack = { _, flags, _ in
            if flags.contains(.removeFlag) || flags.contains(.addFlag) ||
                flags.contains(.enabledFlag) || flags.contains(.disabledFlag) ||
                flags.contains(.movedFlag) || flags.contains(.setMainFlag) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    let mgr = ProjectModeManager.shared
                    let (builtin, externals) = mgr.allOnlineDisplays()
                    if externals.isEmpty, let b = builtin, CGDisplayIsActive(b) == 0 {
                        _ = mgr.applyMode(.pcOnly)
                    } else {
                        mgr.refreshState()
                        if flags.contains(.movedFlag) || flags.contains(.setMainFlag) {
                            mgr.saveExtendLayoutIfActive()
                        }
                    }
                }
            }
        }
        CGDisplayRegisterReconfigurationCallback(cb, nil)
    }

    // MARK: - Global Hotkey (Control + Option + P)

    private func registerHotKey() {
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, event, _ in
            var hkID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            if hkID.signature == OSType(0x4C504D50) { // 'LPMP'
                DispatchQueue.main.async {
                    let mgr = ProjectModeManager.shared
                    switch hkID.id {
                    case 1: mgr.toggleOrCycleHUD()
                    case 2: mgr.cycleSelection(delta: -1); mgr.resetDismissTimer()
                    case 3: mgr.cycleSelection(delta: 1); mgr.resetDismissTimer()
                    case 4: mgr.commitSelection()
                    case 5: mgr.hideHUD()
                    default: break
                    }
                }
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventSpec, nil, &eventHandlerRef)
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C504D50), id: 1)
        let modifiers = UInt32(controlKey | optionKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_P), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: - Win+P Floating Glass HUD

    func showHUD() {
        refreshState()
        if hudPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 332),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.contentView = NSHostingView(rootView: ProjectModeHUDView(manager: self))
            hudPanel = panel
        }
        guard let panel = hudPanel else { return }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let x = vf.maxX - panel.frame.width - 18
            let y = vf.midY - panel.frame.height / 2
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        selectedIndex = currentMode.rawValue
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }
        installHUDMonitors()
        resetDismissTimer()
    }

    func toggleOrCycleHUD() {
        if hudPanel?.isVisible == true {
            cycleSelection(delta: 1)
            resetDismissTimer()
        } else {
            showHUD()
        }
    }

    func cycleSelection(delta: Int) {
        let count = ProjectDisplayMode.allCases.count
        for step in 1...count {
            let idx = (selectedIndex + delta * step + count * 2) % count
            let mode = ProjectDisplayMode(rawValue: idx)!
            if isModeAvailable(mode) {
                selectedIndex = idx
                return
            }
        }
    }

    func commitSelection() {
        guard let mode = ProjectDisplayMode(rawValue: selectedIndex), isModeAvailable(mode) else {
            hideHUD()
            return
        }
        hideHUD()
        _ = applyMode(mode)
    }

    private func registerHUDNavHotKeys() {
        unregisterHUDNavHotKeys()
        let bindings: [(UInt32, UInt32, UInt32)] = [
            (UInt32(kVK_UpArrow), 0, 2),
            (UInt32(kVK_DownArrow), 0, 3),
            (UInt32(kVK_Tab), 0, 3),
            (UInt32(kVK_Return), 0, 4),
            (UInt32(kVK_ANSI_KeypadEnter), 0, 4),
            (UInt32(kVK_Space), 0, 4),
            (UInt32(kVK_Escape), 0, 5),
        ]
        for (keyCode, mods, id) in bindings {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: OSType(0x4C504D50), id: id)
            let status = RegisterEventHotKey(keyCode, mods, hkID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                hudNavHotKeys.append(ref)
            }
        }
    }

    private func unregisterHUDNavHotKeys() {
        for ref in hudNavHotKeys {
            UnregisterEventHotKey(ref)
        }
        hudNavHotKeys.removeAll()
    }

    func hideHUD() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        unregisterHUDNavHotKeys()
        if let km = keyMonitor { NSEvent.removeMonitor(km); keyMonitor = nil }
        if let lkm = localKeyMonitor { NSEvent.removeMonitor(lkm); localKeyMonitor = nil }
        if let cm = clickMonitor { NSEvent.removeMonitor(cm); clickMonitor = nil }
        guard let panel = hudPanel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    private func resetDismissTimer() {
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: false) { [weak self] _ in
            self?.hideHUD()
        }
    }

    private func handleNavKey(_ keyCode: Int) -> Bool {
        switch keyCode {
        case kVK_DownArrow, kVK_Tab:
            cycleSelection(delta: 1)
            resetDismissTimer()
            return true
        case kVK_UpArrow:
            cycleSelection(delta: -1)
            resetDismissTimer()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            commitSelection()
            return true
        case kVK_Escape:
            hideHUD()
            return true
        default:
            return false
        }
    }

    private func installHUDMonitors() {
        registerHUDNavHotKeys()
        if let km = keyMonitor { NSEvent.removeMonitor(km); keyMonitor = nil }
        if let lkm = localKeyMonitor { NSEvent.removeMonitor(lkm); localKeyMonitor = nil }
        if let cm = clickMonitor { NSEvent.removeMonitor(cm); clickMonitor = nil }
        if hudNavHotKeys.isEmpty {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.hudPanel?.isVisible == true else { return event }
                return self.handleNavKey(Int(event.keyCode)) ? nil : event
            }
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.hudPanel?.isVisible == true else { return }
                DispatchQueue.main.async { _ = self.handleNavKey(Int(event.keyCode)) }
            }
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.hudPanel, panel.isVisible else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) {
                DispatchQueue.main.async { self.hideHUD() }
            }
        }
    }
}

private struct ProjectModeHUDView: View {
    @ObservedObject var manager: ProjectModeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "display.2")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppTheme.accent)
                Text("Chiếu màn hình")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Text("⌃⌥P")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08))
                    .cornerRadius(5)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)

            ForEach(ProjectDisplayMode.allCases) { mode in
                let selected = manager.selectedIndex == mode.rawValue
                let active = manager.currentMode == mode
                let enabled = manager.isModeAvailable(mode)
                Button {
                    guard enabled else { return }
                    manager.hideHUD()
                    _ = manager.applyMode(mode)
                } label: {
                    HStack(spacing: 11) {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 28)
                            .foregroundColor(selected ? .white : (active ? AppTheme.accent : .primary))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(mode.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(selected ? .white : .primary)
                                if active {
                                    Text("Đang dùng")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(selected ? .white.opacity(0.9) : AppTheme.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background((selected ? Color.white : AppTheme.accent).opacity(selected ? 0.22 : 0.14))
                                        .cornerRadius(4)
                                }
                            }
                            Text(mode.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundColor(selected ? .white.opacity(0.85) : .secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(selected ? AppTheme.accent : Color.primary.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.4)
            }

            HStack {
                Text("↑↓ / ⌃⌥P chọn · Enter áp dụng · Esc đóng")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 320)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
    }
}
