import AppKit
import ApplicationServices

/// App hotkeys and the drop-down Finder and terminal.
@MainActor
final class KeyboardModule {
    var settings = KeyboardSettings()
    private let animator = WindowAnimator()
    /// Where each drop-down's window was before it dropped down.
    private var homes: [String: (window: AXElement, frame: CGRect)] = [:]

    static let warpID = "dev.warp.Warp-Stable"
    /// "Warp" when it is installed, else "Terminal": the name the UI shows for terminal actions.
    static var terminalName: String { terminalBundleID == warpID ? "Warp" : "Terminal" }
    static var terminalBundleID: String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: warpID) != nil ? warpID : "com.apple.Terminal"
    }

    // MARK: App hotkeys

    /// Opens or focuses the app; if it is already in front, hides it.
    func toggleApp(_ bundleID: String) {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           app.isActive, !app.isHidden {
            app.hide()
            return
        }
        open(bundleID, then: nil)
    }

    private func open(_ bundleID: String, then: (@MainActor (NSRunningApplication) -> Void)?) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            HUD.shared.error("That app is not installed any more", "Remove it in Toolchest’s Keyboard settings.")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // LaunchServices activation works from a background app, unlike activate(), and it
        // reopens a window when the app has none, just like a Dock click.
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            let pid = app?.processIdentifier
            let message = error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let message { HUD.shared.error("Could not open the app", message); return }
                    if let pid, let running = NSRunningApplication(processIdentifier: pid) { then?(running) }
                }
            }
        }
    }

    // MARK: Drop-down windows

    func dropdown(_ bundleID: String) {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           app.isActive, !app.isHidden {
            sendBack(bundleID, app)
            return
        }
        ToolAccess.use(.accessibility, for: bundleID == Automation.finder ? "Drop-down Finder" : "Drop-down \(Self.terminalName)") { [self] in
            let screen = screenUnderMouse
            open(bundleID) { app in
                // Wait for the app to put a window up after activation.
                self.placeDropdown(app, bundleID, screen: screen, attempt: 0)
            }
        }
    }

    /// Hides the app, and puts its window back where the drop-down found it.
    private func sendBack(_ bundleID: String, _ app: NSRunningApplication) {
        animator.stop()
        app.hide()
        guard let home = homes.removeValue(forKey: bundleID) else { return }
        // Once it is out of sight, so nobody watches it move. Stage Manager fits it to its own space on the way
        // out, so it is looked at again until it is back as it was.
        Task {
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(200))
                guard homes[bundleID] == nil, app.isHidden || !app.isActive, let frame = home.window.frame else { return }
                if !Geometry.roughlyEqual(frame, home.frame, tolerance: 1) { home.window.setFrame(home.frame) }
            }
        }
    }

    private func placeDropdown(_ app: NSRunningApplication, _ bundleID: String, screen: NSScreen?, attempt: Int) {
        let element = AXElement.application(app.processIdentifier)
        let window = element.element(kAXFocusedWindowAttribute) ?? element.element(kAXMainWindowAttribute)
        guard let window, let screen, window.subrole == "AXStandardWindow" else {
            if attempt < 15 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.placeDropdown(app, bundleID, screen: screen, attempt: attempt + 1)
                }
            }
            return
        }
        // A full-screen window has a Space of its own and stays as it is.
        guard window.bool("AXFullScreen") != true else { return }
        let visible = Geometry.axRect(fromCocoa: screen.visibleFrame, primaryHeight: Geometry.primaryHeight)
        let height = (visible.height * min(max(settings.dropdownHeight, 0.2), 1)).rounded()
        let target = CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: height)
        if let frame = window.frame, homes[bundleID]?.window != window, !Geometry.roughlyEqual(frame, target) {
            homes[bundleID] = (window, frame)
        }
        if SystemConditions.shared.calmEffects {
            window.setFrame(target)
            hold(window, at: target, for: bundleID)
            return
        }
        // Slide down from under the menu bar: grow from a sliver to full height, one step per
        // display refresh. Windows can't be placed above the menu bar, so the motion is a reveal.
        window.setFrame(CGRect(x: target.minX, y: target.minY, width: target.width, height: 60))
        animator.growHeight(of: window, from: 60, to: height, width: target.width, on: screen) { [weak self] in
            self?.hold(window, at: target, for: bundleID)
        }
    }

    /// An app that is only just coming forward, or that Stage Manager is still moving, forgets the size it was
    /// given. So it is told again until it stays, for as long as this is still the drop-down.
    private func hold(_ window: AXElement, at target: CGRect, for bundleID: String) {
        Task {
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(120))
                guard homes[bundleID]?.window == window, let frame = window.frame, !Geometry.roughlyEqual(frame, target) else { return }
                window.setFrame(target)
            }
        }
    }
}

// MARK: Shortcut Inspector

/// Finds which running apps have a menu item bound to a key combination, by reading each app's
/// menu bar through Accessibility.
///
/// Limits: it sees only menu items. Shortcuts handled in code (games, editors' own keymaps, web
/// apps), items an app adds only while a menu is open, and global hotkeys registered by other
/// apps are invisible to it. Apps that don't answer within the timeout are skipped.
enum ShortcutInspector {
    struct Match: Identifiable, Sendable, Equatable {
        let id = UUID()
        let app: String
        let path: String
    }

    /// AX menu modifier mask: Command is implied unless bit 3 is set; 1 = Shift, 2 = Option, 4 = Control.
    static func axModifiers(for combo: KeyCombo) -> Int? {
        let flags = combo.flags
        var mask = 0
        if flags.contains(.shift) { mask |= 1 }
        if flags.contains(.option) { mask |= 2 }
        if flags.contains(.control) { mask |= 4 }
        if !flags.contains(.command) { mask |= 8 }
        return mask
    }

    static func matches(char: String?, virtualKey: Int?, modifiers: Int?, combo: KeyCombo, comboChar: String) -> Bool {
        guard let expected = axModifiers(for: combo), (modifiers ?? 0) == expected else { return false }
        if let char, !char.isEmpty {
            return char.uppercased() == comboChar.uppercased()
        }
        if let virtualKey { return virtualKey == Int(combo.keyCode) }
        return false
    }

    static func inspect(_ combo: KeyCombo) async -> [Match] {
        let comboChar = KeyCombo.keyName(combo.keyCode)
        let apps = NSWorkspace.shared.runningApplications
            // Toolchest is a regular app while Settings is open, and may not be asked from here.
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .map { ($0.processIdentifier, $0.localizedName ?? $0.bundleIdentifier ?? "App") }
        return await Task.detached(priority: .userInitiated) {
            var results: [Match] = []
            for (pid, name) in apps {
                let app = AXElement.application(pid, timeout: 0.3)
                guard let bar = app.element(kAXMenuBarAttribute) else { continue }
                for top in bar.children {
                    let topTitle = top.title ?? ""
                    if topTitle == "Apple" || topTitle.isEmpty { continue }
                    walk(top, path: [topTitle], depth: 0, app: name, combo: combo, comboChar: comboChar, into: &results)
                }
            }
            return results
        }.value
    }

    private static func walk(_ element: AXElement, path: [String], depth: Int, app: String, combo: KeyCombo,
                             comboChar: String, into results: inout [Match]) {
        guard depth < 4 else { return }
        for child in element.children {
            if child.role == kAXMenuRole {
                walk(child, path: path, depth: depth + 1, app: app, combo: combo, comboChar: comboChar, into: &results)
                continue
            }
            guard child.role == kAXMenuItemRole else { continue }
            let title = child.title ?? ""
            if matches(char: child.string(kAXMenuItemCmdCharAttribute), virtualKey: child.int(kAXMenuItemCmdVirtualKeyAttribute),
                       modifiers: child.int(kAXMenuItemCmdModifiersAttribute), combo: combo, comboChar: comboChar),
               !title.isEmpty {
                results.append(Match(app: app, path: (path + [title]).joined(separator: " › ")))
            }
            if !child.children.isEmpty {
                walk(child, path: path + [title], depth: depth + 1, app: app, combo: combo, comboChar: comboChar, into: &results)
            }
        }
    }
}
