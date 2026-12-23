import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let controller = AppController()
    private let log = AppFacts.log("app")
    private var statusItem: NSStatusItem?
    private var started = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Relocate.offerIfNeeded() { return }
        started = true
        Shell.start(self, access: ToolAccess.initial(controller.settings.needs(), welcoming: !onboardingDone))
        AccessCenter.shared.onChange = { [controller] in controller.apply() }
        controller.onStateChange = { [weak self] in self?.applyStatusItem() }
        controller.start()
        Shell.showAtLaunch()
        log.info("launched, \(Tool.allCases.filter(self.controller.settings.isOn).count) tools on")
    }

    func applicationWillTerminate(_ notification: Notification) {
        if started { controller.shutdown() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Shell.reopen()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Menu bar icon

    private var stateLine: String? {
        if controller.settings.general.paused { return "Paused" }
        if controller.keepAwake.isActive { return controller.keepAwake.until == nil ? "Keeping the Mac awake" : "Awake, \(controller.keepAwake.statusText)" }
        return controller.waitingFor.isEmpty ? nil : "Some tools need your permission"
    }

    /// The icon, unless the user switched it off. Everything it offers is also in Settings.
    private func applyStatusItem() {
        guard controller.settings.general.menuBarIcon else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        let item = statusItem ?? {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            // A stable name keeps macOS from forgetting where the user dragged the icon.
            item.autosaveName = "info.gabrimatic.toolchest.status"
            item.button?.setAccessibilityIdentifier("toolchest.statusItem")
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            return item
        }()
        let awake = controller.keepAwake.isActive
        item.button?.image = BrandMark.menuBarImage(description: awake ? "Toolchest, keeping the Mac awake" : "Toolchest", active: awake)
        item.button?.appearsDisabled = controller.settings.general.paused
        item.button?.toolTip = stateLine.map { "Toolchest: \($0)" } ?? "Toolchest"
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        AccessCenter.shared.refresh()
        menu.removeAllItems()
        let s = controller.settings
        menu.addItem(.header(state: stateLine))
        if !s.general.paused, !controller.waitingFor.isEmpty {
            menu.addItem(ActionItem("Finish Setup…", symbol: "exclamationmark.triangle") { SettingsWindow.shared.show(page: SettingsPage.permissionsID) })
        }

        var groups: [[NSMenuItem]] = [[], [], []]
        if s.isOn(.keepAwake) {
            let awake = NSMenuItem(title: "Keep Awake", action: nil, keyEquivalent: "")
            awake.show(symbol: controller.keepAwake.isActive ? "cup.and.heat.waves.fill" : "cup.and.saucer")
            awake.submenu = keepAwakeMenu()
            groups[0].append(awake)
        }
        if s.isOn(.captureText) { groups[1].append(item("Capture Text", "text.viewfinder", .captureText)) }
        if s.isOn(.translate) { groups[1].append(item("Capture and Translate", "translate", .translate)) }
        if s.isOn(.summarize) { groups[1].append(item("Capture and Summarize", "text.append", .summarize)) }
        if s.isOn(.scanCode) {
            groups[1].append(item("Scan a Code on Screen", "qrcode.viewfinder", .scanCode))
            groups[1].append(ActionItem("Scan a Copied Picture", symbol: "photo.on.rectangle") { [controller] in controller.screen.scanClipboard() })
        }
        if s.isOn(.colorPicker) { groups[1].append(item("Color Picker", "eyedropper", .pickColor)) }
        if s.isOn(.micMute) {
            let muted = controller.audio.currentInputMuted
            groups[2].append(item(muted ? "Unmute Microphone" : "Mute Microphone", muted ? "mic.fill" : "mic.slash", .micMute))
        }
        if s.isOn(.deviceSwitch) {
            groups[2].append(item("Next Sound Output", "hifispeaker", .cycleOutput))
            groups[2].append(item("Next Microphone", "mic.badge.plus", .cycleInput))
        }
        if s.isOn(.isolate) { groups[2].append(item("Isolate Window", "macwindow", .isolate)) }
        if s.isOn(.cleaning) { groups[2].append(item("Cleaning Mode", "bubbles.and.sparkles", .cleaning)) }
        if s.isOn(.toggles) {
            let dark = SystemToggles.isDarkMode, icons = SystemToggles.desktopIconsShown
            groups[2].append(item(dark ? "Switch to Light Mode" : "Switch to Dark Mode", dark ? "sun.max" : "moon", .darkMode))
            groups[2].append(ActionItem(icons ? "Hide Desktop Icons" : "Show Desktop Icons", symbol: "menubar.dock.rectangle") { SystemToggles.toggleDesktopIcons() })
        }
        if s.isOn(.notifications) { groups[2].append(item("Clear Notifications", "bell.slash", .clearNotifications)) }
        if s.isOn(.mailLink) { groups[2].append(item("Copy Message Link", "envelope", .mailLink)) }
        if s.isOn(.noteLink) { groups[2].append(item("Copy Note Link", "note.text", .noteLink)) }
        for group in groups where !group.isEmpty {
            menu.addItem(.separator())
            group.forEach(menu.addItem)
        }

        menu.addItem(.separator())
        if groups.allSatisfy(\.isEmpty) {
            menu.addItem(ActionItem("Choose Your Tools…", symbol: "wrench.and.screwdriver") { SettingsWindow.shared.show(page: Pages.tools) })
        }
        let modules = NSMenuItem(title: "Modules", action: nil, keyEquivalent: "")
        modules.show(symbol: "square.grid.2x2")
        modules.submenu = NSMenu()
        for module in Module.allCases {
            modules.submenu?.addItem(ActionItem(module.title, symbol: module.symbol, on: s.isEnabled(module)) { [controller] in
                controller.prefs.settings.setModule(module, !controller.settings.isEnabled(module))
            })
        }
        menu.addItem(modules)
        menu.addItem(ActionItem("Pause Toolchest", symbol: "pause.circle", on: s.general.paused) { [controller] in controller.prefs.settings.general.paused.toggle() })
        NSMenuItem.standardEnd().forEach(menu.addItem)
    }

    /// A tool in the menu, with its hotkey beside it. The keys are the system's to catch, not the menu's.
    private func item(_ title: String, _ symbol: String, _ action: HotkeyAction) -> NSMenuItem {
        let combo = controller.settings.general.paused ? nil : controller.settings.hotkeys[action.rawValue]
        return ActionItem(title, symbol: symbol, key: combo?.menuKey ?? "", modifiers: combo?.flags ?? []) { [controller] in controller.run(action) }
    }

    /// Off and the durations, with a checkmark on the current choice. The time left sits under the
    /// checked duration.
    private func keepAwakeMenu() -> NSMenu {
        let keepAwake = controller.keepAwake
        let menu = NSMenu()
        menu.addItem(ActionItem("Off", on: !keepAwake.isActive) { keepAwake.stop() })
        menu.addItem(.separator())
        for (index, duration) in KeepAwake.durations.enumerated() {
            let entry = ActionItem(duration.title, on: keepAwake.isActive && keepAwake.chosenDurationIndex == index) { [controller] in
                controller.startKeepAwake(for: duration.seconds)
            }
            if entry.state == .on, keepAwake.until != nil { entry.subtitle = keepAwake.statusText }
            menu.addItem(entry)
        }
        if keepAwake.isActive, keepAwake.chosenDurationIndex == nil {
            // Started by a Shortcut with a length the menu doesn't list.
            menu.addItem(.separator())
            let status = NSMenuItem(title: keepAwake.statusText, action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)
        }
        return menu
    }

    /// The Dock icon shows while a window is open, and offers the same switch.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(ActionItem("Pause Toolchest", on: controller.settings.general.paused) { [controller] in controller.prefs.settings.general.paused.toggle() })
        return menu
    }
}

extension AppDelegate: ShellHost {
    var tagline: String { "Power tools for your Mac, in the menu bar." }
    var welcomeLine: String { "Everything starts off. Switch on what you want, now or later." }
    var welcomeScene: AnyView { AnyView(ToolScene()) }
    var welcomeChoices: AnyView? { AnyView(WelcomeChoices(controller: controller)) }

    /// The key and the word that 1.0 wrote, so nobody is welcomed twice.
    var onboardingDone: Bool {
        get { UserDefaults.standard.string(forKey: "onboarding.state") == "done" }
        set { UserDefaults.standard.set(newValue ? "done" : nil, forKey: "onboarding.state") }
    }

    func welcomeFinished() { ToolAccess.welcoming = false }

    var pause: PauseSwitch? {
        PauseSwitch(isOn: { [controller] in controller.settings.general.paused }, toggle: { [controller] in controller.prefs.settings.general.paused.toggle() })
    }

    var tips: [Tip] {
        [Tip(what: "Use a tool", how: "From the menu bar icon, or with its hotkey"),
         Tip(what: "Switch a tool on or off", how: "On its module’s page, here in Settings"),
         Tip(what: "Change a hotkey", how: "Click it in Settings and press the new keys"),
         Tip(what: "Give the keys back for a while", how: "Pause Toolchest, in the menu"),
         Tip(what: "Leave Cleaning Mode", how: "Hold esc for 2 seconds"),
         Tip(what: "Settings without the menu bar icon", how: "Open Toolchest from Spotlight or Finder")]
    }

    var pages: [SettingsPage] { Pages.all(controller) }
}
