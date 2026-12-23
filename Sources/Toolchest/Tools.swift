import Foundation

/// Every tool that has a switch of its own. The welcome window, Settings, the menu and the permission
/// rows all read this one list, so a tool has the same name and needs everywhere.
enum Tool: String, CaseIterable, Identifiable, Sendable {
    case cutPaste, returnOpens, reopenClosed, newTextFile, pasteAsFile, rightClickExtras
    case quitGuard, isolate, greenFill, dockClick, dockMiddleQuit
    case hyper, dropdownFinder, dropdownTerminal
    case captureText, translate, summarize, scanCode, colorPicker
    case micMute, deviceSwitch, volumeCap, musicGuard
    case keepAwake, cleaning, toggles, clipboardClear, notifications
    case mailLink, noteLink

    var id: String { rawValue }

    var module: Module {
        switch self {
        case .cutPaste, .returnOpens, .reopenClosed, .newTextFile, .pasteAsFile, .rightClickExtras: .finder
        case .quitGuard, .isolate, .greenFill, .dockClick, .dockMiddleQuit: .windows
        case .hyper, .dropdownFinder, .dropdownTerminal: .keyboard
        case .captureText, .translate, .summarize, .scanCode, .colorPicker: .screen
        case .micMute, .deviceSwitch, .volumeCap, .musicGuard: .audio
        case .keepAwake, .cleaning, .toggles, .clipboardClear, .notifications: .utilities
        case .mailLink, .noteLink: .links
        }
    }

    var path: WritableKeyPath<Settings, Bool> {
        switch self {
        case .cutPaste: \.finder.cutPaste
        case .returnOpens: \.finder.returnOpens
        case .reopenClosed: \.finder.reopenClosed
        case .newTextFile: \.finder.newTextFile
        case .pasteAsFile: \.finder.pasteAsFile
        case .rightClickExtras: \.finder.rightClickExtras
        case .quitGuard: \.windows.quitGuard
        case .isolate: \.windows.isolate
        case .greenFill: \.windows.greenFill
        case .dockClick: \.windows.dockClick
        case .dockMiddleQuit: \.windows.dockMiddleQuit
        case .hyper: \.keyboard.hyper
        case .dropdownFinder: \.keyboard.dropdownFinder
        case .dropdownTerminal: \.keyboard.dropdownTerminal
        case .captureText: \.screen.captureText
        case .translate: \.screen.translate
        case .summarize: \.screen.summarize
        case .scanCode: \.screen.scanCode
        case .colorPicker: \.screen.colorPicker
        case .micMute: \.audio.micMute
        case .deviceSwitch: \.audio.deviceSwitch
        case .volumeCap: \.audio.volumeCap
        case .musicGuard: \.audio.musicGuard
        case .keepAwake: \.utilities.keepAwake
        case .cleaning: \.utilities.cleaning
        case .toggles: \.utilities.toggles
        case .clipboardClear: \.utilities.clipboardClear
        case .notifications: \.utilities.notifications
        case .mailLink: \.links.mailLink
        case .noteLink: \.links.noteLink
        }
    }

    var title: String {
        switch self {
        case .cutPaste: "Cut and paste files"
        case .returnOpens: "Return opens, F2 renames"
        case .reopenClosed: "Reopen a closed window"
        case .newTextFile: "New text file"
        case .pasteAsFile: "Paste a picture or text as a file"
        case .rightClickExtras: "Right-click extras"
        case .quitGuard: "Hold ⌘Q to quit"
        case .isolate: "Isolate Window"
        case .greenFill: "Green button fills the screen"
        case .dockClick: "Click the active app’s Dock icon"
        case .dockMiddleQuit: "Middle-click a Dock icon to quit"
        case .hyper: "Caps Lock is a Hyper key"
        case .dropdownFinder: "Drop-down Finder"
        case .dropdownTerminal: "Drop-down terminal"
        case .captureText: "Capture Text"
        case .translate: "Capture and Translate"
        case .summarize: "Capture and Summarize"
        case .scanCode: "Scan QR codes and barcodes"
        case .colorPicker: "Color Picker"
        case .micMute: "Mute the microphone"
        case .deviceSwitch: "Switch devices with a hotkey"
        case .volumeCap: "Cap the volume after sleep"
        case .musicGuard: "Music stays shut"
        case .keepAwake: "Keep Awake"
        case .cleaning: "Cleaning Mode"
        case .toggles: "Dark Mode and desktop icons"
        case .clipboardClear: "Clear the clipboard"
        case .notifications: "Clear and open notifications"
        case .mailLink: "Copy a message’s link"
        case .noteLink: "Copy a note’s link"
        }
    }

    @MainActor var detail: String {
        switch self {
        case .cutPaste: "⌘X, then ⌘V in another folder moves the files there. Text fields keep their own ⌘X."
        case .returnOpens: "Return opens what is selected, as ⌘↓ does. To rename, press F2 (fn-F2 on a Mac keyboard)."
        case .reopenClosed: "⇧⌘T brings back the last Finder window or tab you closed, in place of Show Tab Bar."
        case .newTextFile: "⌥N makes “untitled.txt” in the folder you are in, ready to be named."
        case .pasteAsFile: "⌘V saves a copied picture or text as a file. Copied files still paste as files."
        case .rightClickExtras: "Copy Path, Open in \(KeyboardModule.terminalName), templates, Move To, tags, Name by Content, SHA-256 and more, on Finder’s right-click menu."
        case .quitGuard: "A ring fills beside the pointer while you hold. Pressing twice works too. Finder is left alone."
        case .isolate: "Hides every other app. Once more brings them back."
        case .greenFill: "Click to fill the screen, click again to go back. ⌥-click still goes full screen."
        case .dockClick: "When the app is in front already, a click on its icon hides it, or does what you choose here."
        case .dockMiddleQuit: "Hold the middle button on an icon, or click it twice. Moving away calls it off."
        case .hyper: "Holding it is ⌃⌥⇧⌘ all at once, for hotkeys no app uses. It no longer types capitals."
        case .dropdownFinder: "A Finder window drops down from the top of the screen. The same key sends it back where it was."
        case .dropdownTerminal: "The same, for \(KeyboardModule.terminalName)."
        case .captureText: "Drag over anything on screen, a picture or a video too, and its text is copied."
        case .translate: "Drag over text to read it in your language, translated on this Mac."
        case .summarize: "Shows a short Apple Intelligence summary beside the exact text. It can be wrong, so it is never copied for you."
        case .scanCode: "From the screen or a copied picture. You see a link before anything opens."
        case .colorPicker: "Click any pixel on screen to copy its color."
        case .micMute: "A hotkey and a second menu bar icon that always shows whether you can be heard."
        case .deviceSwitch: "Step through your speakers, headphones and microphones."
        case .volumeCap: "When the Mac wakes louder than this, it is turned down before anything plays."
        case .musicGuard: "Closes Music when a media key or your headphones open it. Opening it yourself still works."
        case .keepAwake: "Keeps the Mac and its screen on, for a while or until you stop it, from the menu."
        case .cleaning: "Black screens, and keys and trackpad that do nothing, so you can wipe them. Hold esc for 2 seconds to leave. It always ends after a minute."
        case .toggles: "Switch either one from the menu. Desktop icons restart Finder."
        case .clipboardClear: "Forgets what you copied after a while, and when the Mac sleeps or locks. Never while you paste."
        case .notifications: "Hotkeys for the notifications on screen."
        case .mailLink: "A link that opens the selected Mail message again, from anywhere."
        case .noteLink: "The selected note’s own link, when Notes offers one."
        }
    }

    /// The first tools the welcome window offers, by what they do for you.
    static let first: [(tool: Tool, title: String, symbol: String)] = [
        (.cutPaste, "Cut and paste files", "scissors"),
        (.captureText, "Copy text off the screen", "text.viewfinder"),
        (.quitGuard, "Hold ⌘Q to quit", "power"),
        (.micMute, "Mute the microphone", "mic.slash"),
        (.hyper, "Caps Lock as Hyper key", "capslock"),
        (.cleaning, "Wipe the keyboard safely", "bubbles.and.sparkles"),
        (.keepAwake, "Keep the Mac awake", "cup.and.heat.waves"),
        (.colorPicker, "Pick any color", "eyedropper"),
    ]

    /// What macOS has to allow before the tool works.
    var needs: Set<Need> {
        switch self {
        case .cutPaste, .returnOpens: [.accessibility]
        case .newTextFile, .pasteAsFile, .reopenClosed: [.accessibility, .finder]
        case .rightClickExtras: [.finder]
        case .quitGuard, .greenFill, .dockClick, .dockMiddleQuit: [.accessibility]
        case .hyper, .dropdownFinder, .dropdownTerminal: [.accessibility]
        case .captureText, .translate, .summarize, .scanCode: [.screenRecording]
        case .cleaning, .clipboardClear, .notifications: [.accessibility]
        case .toggles: [.systemEvents]
        case .mailLink: [.mail]
        case .noteLink: [.accessibility]
        case .isolate, .colorPicker, .micMute, .deviceSwitch, .volumeCap, .musicGuard, .keepAwake: []
        }
    }
}

/// A permission some tools need.
enum Need: String, CaseIterable, Sendable {
    case accessibility, screenRecording, finder, systemEvents, mail
}

extension Settings {
    /// What the tools that are on need, in one module or in all of them.
    func needs(in module: Module? = nil) -> Set<Need> {
        var all = Set<Need>()
        for tool in Tool.allCases where (module == nil || tool.module == module) && isOn(tool) { all.formUnion(tool.needs) }
        if module == nil || module == .audio, isOn(.micMute), audio.autoMuteTyping { all.insert(.accessibility) }
        return all
    }
}
