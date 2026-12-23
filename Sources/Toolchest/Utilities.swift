import AppKit
import ApplicationServices

// MARK: System toggles

/// Dark Mode and desktop icons. Grayscale, Night Shift, True Tone and Low Power Mode are left
/// out on purpose: macOS has no public API for them (they live in private frameworks or need root).
@MainActor
enum SystemToggles {
    static var isDarkMode: Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    static func toggleDarkMode() { setDarkMode(!isDarkMode) }

    static func setDarkMode(_ dark: Bool) {
        ToolAccess.use(.systemEvents, for: "Dark Mode") {
            Task {
                // System Events is a helper without a window that macOS starts when it is needed.
                guard await Automation.startQuietly(Automation.systemEvents) else { return HUD.shared.error("System Events did not start") }
                let mode = AppleEvents.Object.property("thme", of: .property("aprp", of: .app))
                switch await AppleEvents.set(mode, to: NSAppleEventDescriptor(boolean: dark), in: Automation.systemEvents) {
                case .success: HUD.shared.show(dark ? "moon.fill" : "sun.max.fill", dark ? "Dark Mode" : "Light Mode")
                case .failure: HUD.shared.error("The appearance did not change", "Try again in a moment.")
                }
            }
        }
    }

    static var desktopIconsShown: Bool {
        let value = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString)
        return (value as? Bool) ?? ((value as? String).map { $0 != "0" && $0.lowercased() != "false" } ?? true)
    }

    private static var restartingFinder = false

    /// Flips Finder's CreateDesktop preference and restarts Finder, which is how macOS applies it. Finder
    /// always comes back: it is opened again only once it is really gone.
    static func toggleDesktopIcons() {
        guard !restartingFinder else { return }
        let show = !desktopIconsShown
        CFPreferencesSetAppValue("CreateDesktop" as CFString, show as CFBoolean, "com.apple.finder" as CFString)
        CFPreferencesAppSynchronize("com.apple.finder" as CFString)
        restartingFinder = true
        Task {
            defer { restartingFinder = false }
            if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: Automation.finder).first {
                finder.terminate()
                for _ in 0..<50 where !finder.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
                guard finder.isTerminated else { return HUD.shared.error("Finder is busy", "The desktop icons change when it starts again.") }
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Automation.finder) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            }
            HUD.shared.show(show ? "menubar.dock.rectangle" : "rectangle.dashed", show ? "Desktop icons are back" : "Desktop icons are hidden")
        }
    }
}

// MARK: Clipboard auto-clear

/// When to clear the clipboard. Toolchest only ever clears an item it saw being copied, identified by
/// the pasteboard change count; it never reads what was copied.
enum ClipboardPolicy {
    enum Decision: Equatable { case clear, wait(TimeInterval), forget }

    static func decide(seenCount: Int, seenAt: TimeInterval, currentCount: Int, now: TimeInterval,
                       age: TimeInterval, lastPasteAt: TimeInterval?, commandHeld: Bool) -> Decision {
        // Something else was copied since: that item is not ours to clear.
        guard currentCount == seenCount else { return .forget }
        let due = seenAt + age
        if now < due { return .wait(due - now) }
        // Mid-paste: Command is down or a paste happened a moment ago.
        if commandHeld { return .wait(2) }
        if let lastPasteAt, now - lastPasteAt < 1.5 { return .wait(2) }
        return .clear
    }
}

@MainActor
final class ClipboardGuard {
    var age: TimeInterval = 60
    private var seen: (count: Int, at: TimeInterval)?
    private var lastPasteAt: TimeInterval?
    private var work: DispatchWorkItem?
    private var watching = false
    private var lastKnownCount = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// A copy (⌘C, ⌘X or a click that may have been a Copy menu item) just happened.
    func noteCopyCandidate() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.watching else { return }
            let count = NSPasteboard.general.changeCount
            guard count != self.lastKnownCount else { return }
            self.lastKnownCount = count
            self.seen = (count, self.now)
            self.schedule(after: self.age)
        }
    }

    func notePaste() { lastPasteAt = now }

    /// Sleep or screen lock: clear what Toolchest saw copied, whatever its age.
    func clearSeenNow() {
        guard let seen, NSPasteboard.general.changeCount == seen.count else { return }
        NSPasteboard.general.clearContents()
        lastKnownCount = NSPasteboard.general.changeCount
        self.seen = nil
        work?.cancel()
    }

    /// What is on the clipboard when the tool comes on was not seen being copied, so it stays.
    func start() {
        guard !watching else { return }
        watching = true
        lastKnownCount = NSPasteboard.general.changeCount
    }

    func stop() {
        watching = false
        work?.cancel()
        work = nil
        seen = nil
    }

    private func schedule(after delay: TimeInterval) {
        work?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.evaluate() }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, 0.5), execute: item)
    }

    private func evaluate() {
        guard let seen else { return }
        let commandHeld = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
        switch ClipboardPolicy.decide(seenCount: seen.count, seenAt: seen.at, currentCount: NSPasteboard.general.changeCount,
                                      now: now, age: age, lastPasteAt: lastPasteAt, commandHeld: commandHeld) {
        case .clear:
            NSPasteboard.general.clearContents()
            lastKnownCount = NSPasteboard.general.changeCount
            self.seen = nil
        case .wait(let delay):
            schedule(after: delay)
        case .forget:
            self.seen = nil
        }
    }
}

// MARK: Notifications

/// Clears or opens notifications through the Accessibility tree of macOS's Notification Center.
/// Best effort: it works on banners and alerts currently on screen (or with Notification Center
/// open), and depends on the action names macOS exposes, which can change between releases.
enum NotificationsAX {
    private static func notificationElements() -> [AXElement] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return [] }
        let root = AXElement.application(app.processIdentifier, timeout: 0.5)
        var found: [AXElement] = []
        func walk(_ element: AXElement, depth: Int) {
            guard depth < 10, found.count < 60 else { return }
            if let subrole = element.subrole, subrole.hasPrefix("AXNotificationCenter") {
                found.append(element)
                return
            }
            for child in element.children { walk(child, depth: depth + 1) }
        }
        for window in root.elements(kAXWindowsAttribute) { walk(window, depth: 0) }
        return found
    }

    @MainActor static func clearAll() {
        ToolAccess.use(.accessibility, for: "Clearing notifications") {
            Task {
                let cleared = await Task.detached(priority: .userInitiated) {
                    notificationElements().filter { element in
                        let actions = element.actionNames
                        guard let clear = actions.first(where: { $0.contains("Clear All") }) ?? actions.first(where: { $0.contains("Close") || $0.contains("Clear") }) else { return false }
                        return element.perform(clear)
                    }.count
                }.value
                HUD.shared.show(cleared == 0 ? "bell.slash" : "bell.badge.slash", cleared == 0 ? "There are no notifications on screen" : "Notifications cleared")
            }
        }
    }

    @MainActor static func openTop() {
        ToolAccess.use(.accessibility, for: "Opening a notification") {
            Task {
                let opened = await Task.detached(priority: .userInitiated) { notificationElements().first?.perform(kAXPressAction) }.value
                switch opened {
                case nil: HUD.shared.show("bell.slash", "There is no notification on screen")
                case false: HUD.shared.error("The notification did not open")
                default: break
                }
            }
        }
    }
}

// MARK: Mail and Notes links

enum MessageLink {
    /// message://%3C<id>%3E, the form Mail itself opens. The ID is percent-encoded, angle brackets
    /// stripped if the script returned them.
    static func url(forMessageID raw: String) -> String? {
        var id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.hasPrefix("<") { id.removeFirst() }
        if id.hasSuffix(">") { id.removeLast() }
        guard !id.isEmpty else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@!$&'()*+,;=")
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return "message://%3C\(encoded)%3E"
    }
}

@MainActor
enum Links {
    static func copyMailLink() {
        guard AppleEvents.isRunning(Automation.mail) else {
            HUD.shared.show("envelope", "Mail is not open", detail: "Select a message in Mail first.")
            return
        }
        ToolAccess.use(.mail, for: "Copying a message’s link") {
            Task {
                guard case .success(let selection) = await AppleEvents.get(.property("slct", of: .app), from: Automation.mail, timeout: 5) else {
                    return HUD.shared.error("Mail did not answer", "Try again in a moment.")
                }
                guard let message = selection.items.first else { return HUD.shared.show("envelope", "No message is selected") }
                guard case .success(let id) = await AppleEvents.get("meid", ofReturned: message, from: Automation.mail, timeout: 5),
                      let link = id.stringValue.flatMap(MessageLink.url(forMessageID:)) else {
                    return HUD.shared.error("This message has no link", "Drafts and unsent messages have none.")
                }
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(link, forType: .string)
                if let url = URL(string: link) { pasteboard.setString(url.absoluteString, forType: .URL) }
                HUD.shared.show("link", "Link to the message copied")
            }
        }
    }

    /// Notes has no scripting property for a note's link, so Toolchest presses Notes' own "Copy Link"
    /// menu command when Notes offers it for the selected note.
    static func copyNoteLink() {
        guard let notes = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Notes").first?.processIdentifier else {
            HUD.shared.show("note.text", "Notes is not open", detail: "Select a note in Notes first.")
            return
        }
        ToolAccess.use(.accessibility, for: "Copying a note’s link") {
            Task {
                let before = Pasteboard.changeCount
                // Reading an app's menus takes a while, so not here.
                let pressed = await Task.detached(priority: .userInitiated) { () -> Bool in
                    guard let bar = AXElement.application(notes, timeout: 0.5).element(kAXMenuBarAttribute),
                          let item = findMenuItem(in: bar, titled: "Copy Link", depth: 0), item.bool(kAXEnabledAttribute) ?? false else { return false }
                    return item.perform(kAXPressAction)
                }.value
                for _ in 0..<20 where pressed && Pasteboard.changeCount == before { try? await Task.sleep(for: .milliseconds(50)) }
                if Pasteboard.changeCount != before {
                    HUD.shared.show("link", "Link to the note copied")
                } else {
                    HUD.shared.show("note.text", "Notes has no link for this note", detail: "Select a single note and try again.")
                }
            }
        }
    }

    private nonisolated static func findMenuItem(in element: AXElement, titled title: String, depth: Int) -> AXElement? {
        guard depth < 5 else { return nil }
        for child in element.children {
            if child.role == kAXMenuItemRole, child.title == title { return child }
            if let found = findMenuItem(in: child, titled: title, depth: depth + 1) { return found }
        }
        return nil
    }
}
