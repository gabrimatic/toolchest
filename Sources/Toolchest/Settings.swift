import Foundation

/// Every user choice, stored as one JSON document in UserDefaults.
///
/// Loading merges the stored JSON over the encoded defaults, so a setting added in a later version
/// simply takes its default instead of discarding everything else. A part that cannot be read, for
/// example a choice only a newer version knows, falls back on its own and leaves the rest alone.
struct Settings: Codable, Equatable, Sendable {
    var general = GeneralSettings()
    var finder = FinderSettings()
    var windows = WindowSettings()
    var keyboard = KeyboardSettings()
    var screen = ScreenSettings()
    var audio = AudioSettings()
    var utilities = UtilitySettings()
    var links = LinkSettings()
    var hotkeys: [String: KeyCombo] = HotkeyAction.defaultCombos

    func isEnabled(_ module: Module) -> Bool {
        switch module {
        case .finder: finder.enabled
        case .windows: windows.enabled
        case .keyboard: keyboard.enabled
        case .screen: screen.enabled
        case .audio: audio.enabled
        case .utilities: utilities.enabled
        case .links: links.enabled
        }
    }

    mutating func setEnabled(_ module: Module, _ on: Bool) {
        switch module {
        case .finder: finder.enabled = on
        case .windows: windows.enabled = on
        case .keyboard: keyboard.enabled = on
        case .screen: screen.enabled = on
        case .audio: audio.enabled = on
        case .utilities: utilities.enabled = on
        case .links: links.enabled = on
        }
    }

    // MARK: One tool at a time

    /// A tool runs only while it and its module are on.
    func isOn(_ tool: Tool) -> Bool { isEnabled(tool.module) && self[keyPath: tool.path] }

    func toolsOn(in module: Module) -> [Tool] { module.tools.filter(isOn) }

    /// Switches one tool. In a module that was off this brings that tool alone, never the others, and a
    /// module whose last tool goes off is off too.
    mutating func set(_ tool: Tool, _ on: Bool) {
        if on, !isEnabled(tool.module) { wakeEmpty(tool.module) }
        self[keyPath: tool.path] = on
        if !on, toolsOn(in: tool.module).isEmpty, !(tool.module == .keyboard && !keyboard.appHotkeys.isEmpty) { setEnabled(tool.module, false) }
    }

    /// Turns a module on with every tool in it off, for a first tool or app hotkey to be added to.
    mutating func wakeEmpty(_ module: Module) {
        for tool in module.tools { self[keyPath: tool.path] = false }
        setEnabled(module, true)
    }

    /// The module's own switch: the tools it had when it was last on, or the usual ones when it had none.
    mutating func setModule(_ module: Module, _ on: Bool) {
        setEnabled(module, on)
        guard on, module.tools.allSatisfy({ !self[keyPath: $0.path] }), !(module == .keyboard && !keyboard.appHotkeys.isEmpty) else { return }
        let usual = Settings()
        for tool in module.tools { self[keyPath: tool.path] = usual[keyPath: tool.path] }
    }

    /// The first app hotkey brings the keyboard module on, with its other tools off.
    mutating func addAppHotkey(_ bundleID: String, _ name: String) {
        if !keyboard.enabled { wakeEmpty(.keyboard) }
        if !keyboard.appHotkeys.contains(where: { $0.bundleID == bundleID }) { keyboard.appHotkeys.append(AppHotkey(bundleID: bundleID, name: name, combo: nil)) }
    }

    mutating func removeAppHotkey(_ bundleID: String) {
        keyboard.appHotkeys.removeAll { $0.bundleID == bundleID }
        if keyboard.appHotkeys.isEmpty, toolsOn(in: .keyboard).isEmpty { keyboard.enabled = false }
    }

    var hyperActive: Bool { isOn(.hyper) && !general.paused }
    var clipboardClearActive: Bool { isOn(.clipboardClear) && !general.paused }
    var autoMuteActive: Bool { isOn(.micMute) && audio.autoMuteTyping && !general.paused }

    // MARK: Persistence

    static let storageKey = "settings.v1"

    static func decode(_ data: Data?) -> Settings {
        guard let data,
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaultsData = try? JSONEncoder().encode(Settings()),
              let defaults = try? JSONSerialization.jsonObject(with: defaultsData) as? [String: Any] else { return Settings() }
        func read(_ object: [String: Any]) -> Settings? {
            (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        }
        if let settings = read(merge(defaults, over: stored)) { return settings }
        // Some part does not fit. Take in what does, part by part, and value by value inside a part.
        var good = defaults
        for (key, value) in stored {
            let whole = merge(good, over: [key: value])
            if read(whole) != nil { good = whole; continue }
            // A hotkey the user cleared must not come back with the usual ones.
            if key == "hotkeys" { good[key] = [String: Any]() }
            for (name, inner) in value as? [String: Any] ?? [:] {
                var part = good[key] as? [String: Any] ?? [:]
                guard part[name] != nil || key == "hotkeys" else { continue }
                part[name] = inner
                var attempt = good
                attempt[key] = part
                if read(attempt) != nil { good = attempt }
            }
        }
        return read(good) ?? Settings()
    }

    /// Stored values win; nested objects merge key by key; values of the wrong JSON kind are ignored.
    static func merge(_ base: [String: Any], over stored: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in stored {
            guard let baseValue = base[key] else {
                // Keys only the stored side knows (e.g. hotkey names) are kept when the base is an open map.
                result[key] = value
                continue
            }
            if let baseObject = baseValue as? [String: Any] {
                if key == "hotkeys", let storedObject = value as? [String: Any] {
                    // The hotkey map is the user's whole choice: a cleared hotkey must stay cleared.
                    result[key] = storedObject
                } else if let storedObject = value as? [String: Any] {
                    result[key] = merge(baseObject, over: storedObject)
                }
            } else if sameKind(baseValue, value) {
                result[key] = value
            }
        }
        return result
    }

    private static func sameKind(_ a: Any, _ b: Any) -> Bool {
        switch (a, b) {
        // A switch and a number are both NSNumber, and one in the place of the other cannot be read.
        case (let x as NSNumber, let y as NSNumber): (CFGetTypeID(x) == CFBooleanGetTypeID()) == (CFGetTypeID(y) == CFBooleanGetTypeID())
        case (is String, is String), (is [Any], is [Any]): true
        default: false
        }
    }

    func encoded() -> Data? { try? JSONEncoder().encode(self) }
}

enum Module: String, CaseIterable, Identifiable, Sendable {
    case finder, windows, keyboard, screen, audio, utilities, links
    var id: String { rawValue }

    var title: String {
        switch self {
        case .finder: "Finder"
        case .windows: "Windows & Dock"
        case .keyboard: "Keyboard"
        case .screen: "Screen"
        case .audio: "Audio"
        case .utilities: "Utilities"
        case .links: "Mail & Notes"
        }
    }

    var symbol: String {
        switch self {
        case .finder: "folder"
        case .windows: "macwindow.on.rectangle"
        case .keyboard: "keyboard"
        case .screen: "text.viewfinder"
        case .audio: "speaker.wave.2"
        case .utilities: "wrench.and.screwdriver"
        case .links: "link"
        }
    }

    var summary: String {
        switch self {
        case .finder: "Cut and paste files, open with Return, reopen closed windows and more on the right-click menu."
        case .windows: "A guard on ⌘Q, one window on its own, Dock clicks and a green button that fills the screen."
        case .keyboard: "Caps Lock as a Hyper key, a key for each app and windows that drop down from the top."
        case .screen: "Copy text from anything you see, translate it, scan codes and pick colors."
        case .audio: "Mute the mic from anywhere, switch devices, calm the volume and keep Music shut."
        case .utilities: "Keep the Mac awake, clean the keyboard, and tidy the clipboard and notifications."
        case .links: "Copy a link to the message or note you have selected."
        }
    }

    var tools: [Tool] { Tool.allCases.filter { $0.module == self } }
}

struct FinderSettings: Codable, Equatable, Sendable {
    var enabled = false
    var cutPaste = true
    var returnOpens = true
    var reopenClosed = true
    var newTextFile = true
    var pasteAsFile = true
    var rightClickExtras = true
}

enum DockClickAction: String, Codable, CaseIterable, Sendable {
    case hide, minimize, cycle
    var title: String {
        switch self {
        case .hide: "Hide the app"
        case .minimize: "Minimize its windows"
        case .cycle: "Cycle its windows"
        }
    }
}

struct WindowSettings: Codable, Equatable, Sendable {
    var enabled = false
    var quitGuard = true
    var holdDuration = 0.6
    /// Apps where ⌘W also needs the hold or a double press.
    var closeGuardBundleIDs: [String] = []
    var isolate = true
    var dockClick = true
    var dockClickAction = DockClickAction.hide
    var dockMiddleQuit = true
    var greenFill = true
}

struct AppHotkey: Codable, Equatable, Hashable, Identifiable, Sendable {
    var bundleID: String
    var name: String
    var combo: KeyCombo?
    var id: String { bundleID }
}

struct KeyboardSettings: Codable, Equatable, Sendable {
    var enabled = false
    var hyper = true
    var hyperEscOnTap = true
    var appHotkeys: [AppHotkey] = []
    var dropdownFinder = true
    var dropdownTerminal = true
    /// Share of the screen height a drop-down window takes.
    var dropdownHeight = 0.45
}

enum ColorFormat: String, Codable, CaseIterable, Sendable {
    case hex, rgb, oklch
    var title: String {
        switch self {
        case .hex: "Hex"
        case .rgb: "RGB"
        case .oklch: "OKLCH"
        }
    }
}

struct ScreenSettings: Codable, Equatable, Sendable {
    var enabled = true
    var captureText = false
    var translate = false
    /// BCP 47 code of the target language; empty means the system language.
    var translateTarget = ""
    var scanCode = false
    var colorPicker = true
    var colorFormat = ColorFormat.hex
    /// Joins the lines of a paragraph and mends line-end hyphens before copying.
    var cleanUpText = false
    /// Capture and Summarize, with Apple Intelligence on this Mac.
    var summarize = false
}

struct GeneralSettings: Codable, Equatable, Sendable {
    /// Light Force Touch taps when a guarded key commits, a shortcut is recorded and similar moments.
    var haptics = true
    /// Keys, clicks and hotkeys are the Mac's own again until this goes off.
    var paused = false
    var menuBarIcon = true
}

struct AudioSettings: Codable, Equatable, Sendable {
    var enabled = false
    var musicGuard = true
    var micMute = true
    var autoMuteTyping = false
    var deviceSwitch = true
    var volumeCap = true
    var volumeCapLevel = 0.5
}

struct UtilitySettings: Codable, Equatable, Sendable {
    var enabled = true
    var keepAwake = true
    var cleaning = false
    var toggles = false
    var clipboardClear = false
    var clipboardAge = 60.0
    var notifications = false
}

struct LinkSettings: Codable, Equatable, Sendable {
    var enabled = false
    var mailLink = true
    var noteLink = true
}
