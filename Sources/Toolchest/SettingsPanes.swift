import Carbon.HIToolbox
import SwiftUI

/// The panes of Settings: the tools at a glance, one page per module, then what is the same in every app.
@MainActor
enum Pages {
    static let tools = "tools"

    static func all(_ controller: AppController) -> [SettingsPage] {
        let first = SettingsPage(tools, "Tools", symbol: "square.grid.2x2") { ToolsPane(controller: controller) }
        let modules = Module.allCases.map { module in
            SettingsPage(module.rawValue, module.title, symbol: module.symbol, section: module == Module.allCases.first ? "Modules" : nil,
                         isOn: { controller.settings.isEnabled(module) }, needsYou: { !ToolAccess.missing(in: module, controller.settings).isEmpty }) {
                ModulePane(module: module, controller: controller)
            }
        }
        let general = SettingsPage("general", "General", symbol: "gearshape", section: "") { GeneralPane(controller: controller) }
        let permissions = SettingsPage(SettingsPage.permissionsID, "Permissions", symbol: "hand.raised", needsYou: { !controller.waitingFor.isEmpty }) {
            PermissionsPane(controller: controller)
        }
        return [first] + modules + [general, permissions, .about]
    }
}

private extension AppController {
    var s: Binding<Settings> { Bindable(prefs).settings }
}

// MARK: - Tools

/// Everything at a glance: what is on, and the way to each page.
private struct ToolsPane: View {
    let controller: AppController

    var body: some View {
        SettingsForm {
            Section {
                ToolScene()
                    .frame(height: 176)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
            }
            Section {
                ForEach(Module.allCases) { module in ModuleRow(module: module, controller: controller) }
            } footer: {
                Text("A module holds a few tools, each with a switch of its own. Nothing changes how your Mac behaves until you switch it on.").footnote()
            }
        }
    }
}

private struct ModuleRow: View {
    let module: Module
    let controller: AppController
    @State private var hovering = false

    private var detail: String {
        var names = controller.settings.toolsOn(in: module).map(\.title)
        if module == .keyboard, controller.settings.keyboard.enabled { names += controller.settings.keyboard.appHotkeys.map { "Open \($0.name)" } }
        return names.isEmpty ? module.summary : names.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { SettingsWindow.shared.navigation.page = module.rawValue } label: {
                HStack(spacing: 12) {
                    Image(systemName: module.symbol)
                        .font(.system(size: 16))
                        .foregroundStyle(controller.settings.isEnabled(module) ? Look.text : Look.secondary)
                        .frame(width: 26)
                    RowLabel(module.title, detail)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovering ? Look.secondary : Look.tertiary)
                        .offset(x: hovering && !Look.reduceMotion ? 2 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .accessibilityHint("Shows its tools")
            Toggle(module.title, isOn: .snapshot(controller.settings.isEnabled(module)) { controller.prefs.settings.setModule(module, $0) })
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

// MARK: - One module

private struct ModulePane: View {
    let module: Module
    let controller: AppController

    var body: some View {
        SettingsForm {
            Section {
                Toggle(isOn: .snapshot(controller.settings.isEnabled(module)) { controller.prefs.settings.setModule(module, $0) }) {
                    RowLabel("\(module.title) tools", module.summary)
                }
            } footer: {
                if controller.settings.general.paused {
                    Text("Toolchest is paused. Keys, clicks and hotkeys are the Mac’s own until you resume it in General.").footnote()
                }
            }
            WaitingSection(module: module, controller: controller)
            Group {
                switch module {
                case .finder: FinderTools(controller: controller)
                case .windows: WindowTools(controller: controller)
                case .keyboard: KeyboardTools(controller: controller)
                case .screen: ScreenTools(controller: controller)
                case .audio: AudioTools(controller: controller)
                case .utilities: UtilityTools(controller: controller)
                case .links: LinkTools(controller: controller)
                }
            }
        }
        .animation(Look.settle, value: controller.settings.toolsOn(in: module))
        .onChange(of: controller.settings.isEnabled(module)) { Haptics.play(.tick) }
    }
}

/// The permissions the tools on this page still wait for, each with the one button that settles it. A row
/// stays until the page is left, so it shows the check mark instead of slipping away.
private struct WaitingSection: View {
    let module: Module
    let controller: AppController
    @State private var shown: Set<String> = []

    var body: some View {
        let missing = ToolAccess.missing(in: module, controller.settings)
        let needs = controller.settings.needs(in: module)
        let items = Need.allCases.filter(needs.contains).map(ToolAccess.item).filter { item in shown.contains(item.id) || missing.contains { $0.id == item.id } }
        Group {
            if !items.isEmpty {
                Section {
                    NeededAccess(items: items, inset: 0)
                } header: {
                    Text(missing.isEmpty ? "All set" : "Some of these tools wait for your permission").groupTitle()
                }
            }
        }
        .onChange(of: missing.map(\.id), initial: true) { shown.formUnion(missing.map(\.id)) }
    }
}

// MARK: Pieces

/// One tool: its name, what it does, and its switch.
private struct ToolToggle: View {
    let tool: Tool
    let controller: AppController

    var body: some View {
        Toggle(isOn: .snapshot(controller.settings.isOn(tool)) { controller.prefs.settings.set(tool, $0) }) {
            RowLabel(tool.title, tool.detail)
        }
    }
}

private extension View {
    /// A row that belongs to the tool above it.
    func child() -> some View { padding(.leading, 18).transition(.opacity) }
}

private struct HotkeyRow: View {
    let action: HotkeyAction
    let controller: AppController
    var label = "Hotkey"

    var body: some View {
        LabeledContent {
            HotkeyRecorder(name: action.title, combo: controller.prefs.combo(action), controller: controller) { controller.prefs.setCombo($0, for: action) }
        } label: {
            Text(label).foregroundStyle(Look.secondary)
        }
        .child()
    }
}

/// A tool with its hotkeys, which show while it is on.
private struct ToolWithHotkey: View {
    let tool: Tool
    let controller: AppController
    var hotkeys: [(HotkeyAction, String)]

    init(_ tool: Tool, _ controller: AppController, _ hotkeys: [(HotkeyAction, String)]) {
        self.tool = tool
        self.controller = controller
        self.hotkeys = hotkeys
    }

    var body: some View {
        ToolToggle(tool: tool, controller: controller)
        if controller.settings.isOn(tool) {
            ForEach(hotkeys, id: \.0) { action, label in HotkeyRow(action: action, controller: controller, label: label) }
        }
    }
}

/// A slider with its value beside it.
private struct SliderRow: View {
    let title: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let step: Double
    let reading: String

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: value, in: range, step: step).labelsHidden().frame(width: 170)
                Text(reading).monospacedDigit().foregroundStyle(Look.text).frame(width: 48, alignment: .trailing)
            }
        } label: {
            Text(title).foregroundStyle(Look.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AppIcon: View {
    let bundleID: String

    var body: some View {
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(Look.tertiary)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    static func name(for bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(FilePicker.name) ?? bundleID
    }
}

/// Takes an app off a list.
private struct RemoveButton: View {
    let name: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle").font(.system(size: 14)).foregroundStyle(hovering ? Look.text : Look.tertiary).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help("Remove \(name)")
        .accessibilityLabel("Remove \(name)")
    }
}

// MARK: - Finder

private struct FinderTools: View {
    let controller: AppController
    /// Read again when the user comes back from System Settings.
    @State private var extensionOn = FinderModule.extensionEnabled

    var body: some View {
        Section {
            ToolToggle(tool: .cutPaste, controller: controller)
            ToolToggle(tool: .returnOpens, controller: controller)
            ToolToggle(tool: .reopenClosed, controller: controller)
            ToolToggle(tool: .newTextFile, controller: controller)
            ToolToggle(tool: .pasteAsFile, controller: controller)
        } header: {
            Text("Keys in Finder").groupTitle()
        }
        Section {
            ToolToggle(tool: .rightClickExtras, controller: controller)
            if controller.settings.isOn(.rightClickExtras) {
                LabeledContent {
                    PillButton(title: extensionOn ? "Manage…" : "Turn On…", prominent: !extensionOn) { FinderModule.manageExtension() }
                } label: {
                    RowLabel("Finder extension", extensionOn ? "On. The extras are in Finder’s right-click menu." : "Off, so the menu shows nothing yet. Turn on Toolchest Finder Extras in the list macOS opens.")
                }
                .child()
                LabeledContent {
                    PillButton(title: "Open Folder") {
                        _ = FinderModule.ensureTemplates()
                        NSWorkspace.shared.open(FinderModule.templatesFolder)
                    }
                } label: {
                    RowLabel("Templates", "Any file you put in this folder is offered under New File from Template.")
                }
                .child()
            }
        } header: {
            Text("Right-click menu").groupTitle()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in extensionOn = FinderModule.extensionEnabled }
    }
}

// MARK: - Windows & Dock

private struct WindowTools: View {
    let controller: AppController

    var body: some View {
        let windows = controller.settings.windows
        Section {
            ToolToggle(tool: .quitGuard, controller: controller)
            if controller.settings.isOn(.quitGuard) {
                SliderRow(title: "Hold for", value: controller.s.windows.holdDuration, range: 0.3...1.5, step: 0.1, reading: String(format: "%.1f s", windows.holdDuration)).child()
                ForEach(windows.closeGuardBundleIDs, id: \.self) { id in
                    LabeledContent {
                        RemoveButton(name: AppIcon.name(for: id)) { controller.prefs.settings.windows.closeGuardBundleIDs.removeAll { $0 == id } }
                    } label: {
                        HStack(spacing: 8) { AppIcon(bundleID: id); Text(AppIcon.name(for: id)) }
                    }
                    .child()
                }
                LabeledContent {
                    PillButton(title: "Add App…") {
                        FilePicker.app { id, _ in
                            if !controller.settings.windows.closeGuardBundleIDs.contains(id) { controller.prefs.settings.windows.closeGuardBundleIDs.append(id) }
                        }
                    }
                } label: {
                    RowLabel("Guard ⌘W too", windows.closeGuardBundleIDs.isEmpty ? "In the apps you add here, closing a window needs the hold as well." : "In the apps above.")
                }
                .child()
            }
        } header: {
            Text("Quitting").groupTitle()
        }
        Section {
            ToolWithHotkey(.isolate, controller, [(.isolate, "Hotkey")])
            ToolToggle(tool: .greenFill, controller: controller)
        } header: {
            Text("Windows").groupTitle()
        }
        Section {
            ToolToggle(tool: .dockClick, controller: controller)
            if controller.settings.isOn(.dockClick) {
                Picker(selection: controller.s.windows.dockClickAction) {
                    ForEach(DockClickAction.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("A click").foregroundStyle(Look.secondary)
                }
                .child()
            }
            ToolToggle(tool: .dockMiddleQuit, controller: controller)
        } header: {
            Text("Dock").groupTitle()
        }
    }
}

// MARK: - Keyboard

private struct KeyboardTools: View {
    let controller: AppController
    @State private var protected = IsSecureEventInputEnabled()

    var body: some View {
        let keyboard = controller.settings.keyboard
        Section {
            ToolToggle(tool: .hyper, controller: controller)
            if controller.settings.isOn(.hyper) {
                Toggle(isOn: controller.s.keyboard.hyperEscOnTap) { RowLabel("Tap it for esc", "A quick tap on its own sends esc.") }.child()
            }
        } header: {
            Text("Hyper key").groupTitle()
        } footer: {
            if protected, controller.settings.isOn(.hyper) {
                Text("A password field has the keyboard right now, and macOS keeps every other app away from it. The keys work again as soon as it is closed.").footnote()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in protected = IsSecureEventInputEnabled() }
        Section {
            if keyboard.enabled {
                ForEach(keyboard.appHotkeys) { app in
                    LabeledContent {
                        HStack(alignment: .top, spacing: 8) {
                            HotkeyRecorder(name: "Open \(app.name)", combo: app.combo, controller: controller) { controller.prefs.setAppCombo($0, for: app.bundleID) }
                            RemoveButton(name: app.name) { controller.prefs.settings.removeAppHotkey(app.bundleID) }.padding(.top, 2)
                        }
                    } label: {
                        HStack(spacing: 8) { AppIcon(bundleID: app.bundleID); Text(app.name) }
                    }
                }
            }
            LabeledContent {
                PillButton(title: "Add App…") {
                    FilePicker.app { id, name in controller.prefs.settings.addAppHotkey(id, name) }
                }
            } label: {
                RowLabel("A key for an app", "Opens the app or brings it forward. The same key again hides it.")
            }
        } header: {
            Text("App hotkeys").groupTitle()
        }
        Section {
            ToolWithHotkey(.dropdownFinder, controller, [(.dropdownFinder, "Hotkey")])
            ToolWithHotkey(.dropdownTerminal, controller, [(.dropdownTerminal, "Hotkey")])
            if controller.settings.isOn(.dropdownFinder) || controller.settings.isOn(.dropdownTerminal) {
                SliderRow(title: "Share of the screen", value: controller.s.keyboard.dropdownHeight, range: 0.25...0.9, step: 0.05, reading: "\(Int((keyboard.dropdownHeight * 100).rounded()))%")
            }
        } header: {
            Text("Drop-down windows").groupTitle()
        }
        ShortcutInspectorSection(controller: controller)
    }
}

private struct ShortcutInspectorSection: View {
    let controller: AppController
    @State private var combo: KeyCombo?
    @State private var matches: [ShortcutInspector.Match]?
    @State private var search: Task<Void, Never>?

    var body: some View {
        Section {
            LabeledContent {
                HotkeyRecorder(name: "the Shortcut Inspector", combo: combo, controller: controller) { new in
                    combo = new
                    look(for: new)
                }
            } label: {
                RowLabel("Which app uses these keys?", "Press a shortcut to look through the menus of every open app. Keys an app handles without a menu stay hidden.")
            }
            if search != nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the menus…").foregroundStyle(Look.secondary)
                }
            } else if let matches {
                if matches.isEmpty {
                    Text("No open app has it in a menu.").foregroundStyle(Look.secondary)
                } else {
                    ForEach(matches) { match in
                        LabeledContent { Text(match.path).foregroundStyle(Look.secondary) } label: { Text(match.app) }
                    }
                }
            }
        } header: {
            Text("Shortcut Inspector").groupTitle()
        }
        .onDisappear { search?.cancel() }
    }

    private func look(for combo: KeyCombo?) {
        search?.cancel()
        search = nil
        matches = nil
        guard let combo else { return }
        ToolAccess.use(.accessibility, for: "The Shortcut Inspector") {
            search = Task {
                let found = await ShortcutInspector.inspect(combo)
                guard !Task.isCancelled else { return }
                matches = found
                search = nil
            }
        }
    }
}

// MARK: - Screen

private struct ScreenTools: View {
    let controller: AppController

    private static let languages: [(String, String)] = [
        ("", "The Mac’s language"), ("ar", "Arabic"), ("zh-Hans", "Chinese (Simplified)"), ("nl", "Dutch"), ("en", "English"), ("fr", "French"),
        ("de", "German"), ("it", "Italian"), ("ja", "Japanese"), ("ko", "Korean"), ("fa", "Persian"), ("pl", "Polish"), ("pt", "Portuguese"),
        ("ru", "Russian"), ("es", "Spanish"), ("tr", "Turkish"), ("uk", "Ukrainian"),
    ]

    var body: some View {
        Section {
            ToolWithHotkey(.captureText, controller, [(.captureText, "Hotkey")])
            if controller.settings.isOn(.captureText) {
                Toggle(isOn: controller.s.screen.cleanUpText) { RowLabel("Join broken lines", "Copies whole paragraphs instead of the lines on screen, and mends split words. No word is changed.") }.child()
            }
            ToolWithHotkey(.translate, controller, [(.translate, "Hotkey")])
            if controller.settings.isOn(.translate) {
                Picker(selection: controller.s.screen.translateTarget) {
                    ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                } label: {
                    Text("Into").foregroundStyle(Look.secondary)
                }
                .child()
            }
            ToolWithHotkey(.summarize, controller, [(.summarize, "Hotkey")])
            if controller.settings.isOn(.summarize), let reason = Intelligence.unavailableReason {
                Text(reason).footnote().child()
            }
        } header: {
            Text("Text").groupTitle()
        } footer: {
            Text("Everything is read, translated and summarized on this Mac.").footnote()
        }
        Section {
            ToolWithHotkey(.scanCode, controller, [(.scanCode, "Hotkey")])
        } header: {
            Text("Codes").groupTitle()
        }
        Section {
            ToolWithHotkey(.colorPicker, controller, [(.pickColor, "Hotkey")])
            if controller.settings.isOn(.colorPicker) {
                Picker(selection: controller.s.screen.colorFormat) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("Copy it as").foregroundStyle(Look.secondary)
                }
                .pickerStyle(.segmented)
                .child()
            }
        } header: {
            Text("Color").groupTitle()
        }
    }
}

// MARK: - Audio

private struct AudioTools: View {
    let controller: AppController

    var body: some View {
        Section {
            ToolWithHotkey(.micMute, controller, [(.micMute, "Hotkey")])
            if controller.settings.isOn(.micMute) {
                Toggle(isOn: controller.s.audio.autoMuteTyping) { RowLabel("Mute while I type", "During a call, typing mutes the microphone until you stop.") }.child()
            }
        } header: {
            Text("Microphone").groupTitle()
        }
        Section {
            ToolWithHotkey(.deviceSwitch, controller, [(.cycleOutput, "Next output"), (.cycleInput, "Next microphone")])
            ToolToggle(tool: .volumeCap, controller: controller)
            if controller.settings.isOn(.volumeCap) {
                SliderRow(title: "No louder than", value: controller.s.audio.volumeCapLevel, range: 0.1...1, step: 0.05, reading: "\(Int((controller.settings.audio.volumeCapLevel * 100).rounded()))%").child()
            }
            ToolToggle(tool: .musicGuard, controller: controller)
        } header: {
            Text("Sound").groupTitle()
        }
    }
}

// MARK: - Utilities

private struct UtilityTools: View {
    let controller: AppController

    private static let ages: [(Double, String)] = [(30, "30 seconds"), (60, "1 minute"), (120, "2 minutes"), (300, "5 minutes"), (600, "10 minutes")]

    var body: some View {
        Section {
            ToolWithHotkey(.keepAwake, controller, [(.keepAwake, "Hotkey")])
            ToolWithHotkey(.cleaning, controller, [(.cleaning, "Hotkey")])
            ToolWithHotkey(.toggles, controller, [(.darkMode, "Dark Mode")])
        } header: {
            Text("The Mac").groupTitle()
        }
        Section {
            ToolToggle(tool: .clipboardClear, controller: controller)
            if controller.settings.isOn(.clipboardClear) {
                Picker(selection: controller.s.utilities.clipboardAge) {
                    ForEach(Self.ages, id: \.0) { Text($0.1).tag($0.0) }
                } label: {
                    Text("After").foregroundStyle(Look.secondary)
                }
                .child()
            }
            ToolWithHotkey(.notifications, controller, [(.clearNotifications, "Clear them all"), (.openNotification, "Open the top one")])
        } header: {
            Text("Clipboard and notifications").groupTitle()
        }
    }
}

// MARK: - Mail & Notes

private struct LinkTools: View {
    let controller: AppController

    var body: some View {
        Section {
            ToolWithHotkey(.mailLink, controller, [(.mailLink, "Hotkey")])
            ToolWithHotkey(.noteLink, controller, [(.noteLink, "Hotkey")])
        } footer: {
            Text("Paste the link into a task, a document or a calendar event to get back to where you were.").footnote()
        }
    }
}

// MARK: - General

private struct GeneralPane: View {
    let controller: AppController

    var body: some View {
        SettingsForm {
            Section {
                Toggle(isOn: controller.s.general.paused) {
                    RowLabel("Pause Toolchest", "Keys, clicks, hotkeys and everything automatic are the Mac’s own again until you turn this off. The menu still works.")
                }
            }
            Section {
                LoginItemRow()
                Toggle(isOn: controller.s.general.menuBarIcon) {
                    RowLabel("Show menu bar icon", controller.settings.general.menuBarIcon ? nil : "Open Toolchest again from Spotlight or Finder to come back here.")
                }
                Toggle(isOn: controller.s.general.haptics) {
                    RowLabel("Trackpad feedback", "A light tap under your finger when something takes hold, like the end of a ⌘Q hold.")
                }
            }
        }
    }
}

// MARK: - Permissions

private struct PermissionsPane: View {
    let controller: AppController
    private var center = AccessCenter.shared

    init(controller: AppController) { self.controller = controller }

    var body: some View {
        SettingsForm {
            Section {
                if center.items.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Look.accent).frame(width: 28).accessibilityHidden(true)
                        RowLabel("Nothing to allow", "None of the tools that are on needs a permission.")
                    }
                    .padding(.vertical, 6)
                } else {
                    AccessList(center.items, inset: 0)
                }
            } footer: {
                Text("This list holds only what the tools you switched on need. Without its permission a tool waits, and the rest keep working. Toolchest makes no network requests and records nothing.").footnote()
            }
            Section {
                LabeledContent {
                    PillButton(title: "Show Again") { WelcomeWindow.shared.show() }
                } label: {
                    RowLabel("Welcome window", "The first steps, once more.")
                }
            }
        }
    }
}
