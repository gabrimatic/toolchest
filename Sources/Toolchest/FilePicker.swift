import AppKit
import UniformTypeIdentifiers

/// Asks for a folder or an app, in front and with the keyboard from wherever the user is.
@MainActor
enum FilePicker {
    static func folder(prompt: String, message: String, _ work: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        show(panel, work)
    }

    static func app(_ work: @escaping @MainActor (_ bundleID: String, _ name: String) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        show(panel) { url in
            guard let id = Bundle(url: url)?.bundleIdentifier else { return HUD.shared.error("That app cannot be used", "It has no name macOS knows it by.") }
            work(id, name(of: url))
        }
    }

    static func name(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// Over a window of ours it is that window's sheet. On its own it is a window like any other, which the
    /// app stays in front for.
    private static func show(_ panel: NSOpenPanel, _ work: @escaping @MainActor (URL) -> Void) {
        panel.allowsMultipleSelection = false
        panel.isReleasedWhenClosed = false
        let done: (NSApplication.ModalResponse) -> Void = { response in
            MainActor.assumeIsolated {
                let url = response == .OK ? panel.url : nil
                // It only hides itself. Closed, it lets the app go back to the menu bar.
                panel.close()
                if let url { work(url) }
            }
        }
        if let window = NSApp.keyWindow, window.isVisible, window.styleMask.contains(.titled), AppWindows.shared.anyOpen {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            panel.begin(completionHandler: done)
            AppWindows.shared.present(panel)
        }
    }
}
