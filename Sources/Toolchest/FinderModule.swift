import AppKit
import ApplicationServices
import FinderSync

/// Finder keyboard features (cut and paste, new file, paste as file, reopen closed windows) and
/// the actions behind the right-click extras.
@MainActor
final class FinderModule {
    var settings = FinderSettings()
    private var active = false
    private var history = ClosedFolderHistory()
    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var windowPaths: [AXElement: String] = [:]
    private var refresh: Task<Void, Never>?
    private var cutWatch: Task<Void, Never>?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var finder: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Automation.finder).first
    }

    let ipc = IPCServer(portName: FinderIPC.portName, secretURL: FinderIPC.secretURL)

    /// `keys` is false while Toolchest is paused: the right-click menu still works, the keys do not.
    func apply(_ settings: FinderSettings, keys: Bool) {
        self.settings = settings
        ipc.onRequest = { [weak self] data in
            guard let self, let message = try? JSONDecoder().decode(FinderIPC.Message.self, from: data),
                  self.handle(message) else { return IPCServer.rejection }
            return Data([FinderIPC.Reply.accepted.rawValue])
        }
        if settings.enabled && settings.rightClickExtras {
            // The extension's own switch can flip at any time, so handle(_:) checks it per request.
            ipc.start()
        } else {
            ipc.stop()
        }
        active = keys && settings.enabled && settings.reopenClosed && ToolAccess.isAllowed(.accessibility)
        if active { observeFinder() } else { stopObserving() }
    }

    /// Toolchest is quitting. The Finder menu stays while the tool is on, and its next use starts Toolchest again.
    func shutdown() {
        stopObserving()
        ipc.stop(leaving: settings.enabled && settings.rightClickExtras ? FinderIPC.asleep : nil)
    }

    // MARK: Asking Finder

    private enum Place { case folder(URL), nowhere, notAllowed }

    /// The folder new things go into: the front window's, or the Desktop when no window is open or the
    /// Desktop itself has the focus. Recents, AirDrop and searches show files from everywhere, so they are
    /// no place.
    private func currentFolder() async -> Place {
        let desktop = AppleEvents.Object.property("pURL", of: .property("desk", of: .app))
        var object = AppleEvents.Object.property("pURL", of: .property("fvtg", of: .element("brow", 1, of: .app)))
        if let pid = finder?.processIdentifier, AXElement.application(pid, timeout: 0.15).element(kAXFocusedWindowAttribute)?.subrole == "AXDesktop" { object = desktop }
        switch await AppleEvents.get(object, from: Automation.finder) {
        case .success(let answer): return answer.file.map(Place.folder) ?? .nowhere
        case .failure(.notPermitted): return .notAllowed
        case .failure: break
        }
        // No folder there. With no window at all, that means the Desktop.
        if case .success = await AppleEvents.get(.property("ID  ", of: .element("brow", 1, of: .app)), from: Automation.finder) { return .nowhere }
        if case .success(let answer) = await AppleEvents.get(desktop, from: Automation.finder), let url = answer.file { return .folder(url) }
        return .nowhere
    }

    /// Runs `work` with the current folder, or says why there is none.
    private func inCurrentFolder(for feature: String, _ work: @escaping @MainActor (URL) -> Void) {
        ToolAccess.use(.finder, for: feature) {
            Task {
                switch await self.currentFolder() {
                case .folder(let folder): work(folder)
                case .nowhere: HUD.shared.error("There is no folder here", "Open a folder window first.")
                case .notAllowed: HUD.shared.error("Finder did not answer", "Toolchest’s settings, under Permissions, have the switch for it.")
                }
            }
        }
    }

    private func select(_ url: URL, rename: Bool) {
        Task {
            _ = await AppleEvents.send("misc", "slct", ["----": NSAppleEventDescriptor(fileURL: url)], to: Automation.finder, timeout: 2)
            guard rename, let pid = finder?.processIdentifier else { return }
            try? await Task.sleep(for: .milliseconds(200))
            Synth.postKey(36, flags: [], toPID: pid) // Return: Finder's rename
        }
    }

    // MARK: Keyboard features

    /// The copy that stands in for the cut takes Finder a moment, longer for many files.
    func cut(changeCountBefore: Int) {
        cutWatch?.cancel()
        cutWatch = Task {
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                let count = Pasteboard.changeCount
                guard count != changeCountBefore else { continue }
                guard Pasteboard.kind() == .files else { return }
                EventTap.shared.setCutChangeCount(count)
                let files = Pasteboard.fileCount
                HUD.shared.show("scissors", files > 1 ? "\(files) items cut" : "Cut", detail: "Press ⌘V in a folder to move \(files > 1 ? "them" : "it") there.")
                return
            }
        }
    }

    func pasteMoved() {
        EventTap.shared.setCutChangeCount(nil)
    }

    func newTextFile() {
        inCurrentFolder(for: Tool.newTextFile.title) { folder in
            guard let url = FileNaming.createNew("untitled.txt", in: folder, data: Data()) else {
                return HUD.shared.error("Could not make the file", "You may not be allowed to write in \(folder.lastPathComponent).")
            }
            self.select(url, rename: true)
        }
    }

    func pasteAsFile() {
        // Read before anything else can change the clipboard.
        let pasteboard = NSPasteboard.general
        let image = pasteboard.data(forType: .png).map { ($0, false) } ?? pasteboard.data(forType: .tiff).map { ($0, true) }
        let text = image == nil ? pasteboard.string(forType: .string) : nil
        guard image != nil || text != nil else {
            if pasteboard.accessBehavior == .alwaysDeny {
                return HUD.shared.error("macOS keeps the clipboard from Toolchest", "Allow it in System Settings > Privacy & Security > Paste from Other Apps.")
            }
            return HUD.shared.error("Nothing to save", "The clipboard holds no picture or text.")
        }
        inCurrentFolder(for: Tool.pasteAsFile.title) { folder in
            Task {
                let stamp = FileNaming.timestamp()
                // Turning a large picture into a PNG takes a while, so not here.
                let written = await Task.detached(priority: .userInitiated) { () -> URL? in
                    if let (data, convert) = image {
                        guard let png = convert ? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) : data else { return nil }
                        return FileNaming.createNew("Pasted Image \(stamp).png", in: folder, data: png)
                    }
                    return text.flatMap { FileNaming.createNew("Pasted Text \(stamp).txt", in: folder, data: Data($0.utf8)) }
                }.value
                guard let written else {
                    return HUD.shared.error("Could not save the file", "You may not be allowed to write in \(folder.lastPathComponent).")
                }
                self.select(written, rename: false)
                HUD.shared.show("doc.badge.plus", "Saved as a file", detail: written.lastPathComponent)
            }
        }
    }

    /// ⌘W in Finder: remember the folder, then let Finder close the window or tab. The tap held the key
    /// back, so it is always handed on. The folder is known already from watching the window; only when it
    /// is not does Finder have to say.
    func close() {
        guard let pid = finder?.processIdentifier else { return }
        let window = AXElement.application(pid, timeout: 0.15).element(kAXFocusedWindowAttribute)
        let closeKey = KeyLayout.current.key(13)
        func passOn() { Synth.postKey(closeKey, flags: .maskCommand, toPID: pid) }
        // An info or settings window is no folder.
        guard let window, window.subrole == "AXStandardWindow" else { return passOn() }
        if let path = windowPaths[window] {
            history.push(path, now: now)
            return passOn()
        }
        Task {
            if let path = await frontWindowFolder(timeout: 0.6)?.path { history.push(path, now: now) }
            passOn()
        }
    }

    func reopen() {
        guard let path = history.pop(exists: { FileManager.default.fileExists(atPath: $0) }) else {
            HUD.shared.show("arrow.uturn.backward", "No closed window to bring back")
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
    }

    // MARK: Watching windows, so a closed one can come back

    func finderRelaunched() {
        guard active else { return }
        stopObserving()
        observeFinder()
    }

    private func observeFinder(attempt: Int = 0) {
        guard let finder, observer == nil || observedPID != finder.processIdentifier else { return }
        stopObserving()
        let pid = finder.processIdentifier
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            let module = Unmanaged<FinderModule>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            let wrapped = AXElement(element)
            MainActor.assumeIsolated { module.axNotification(name, element: wrapped) }
        }
        let app = AXElement.application(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard AXObserverCreate(pid, callback, &created) == .success, let created,
              AXObserverAddNotification(created, app.ref, kAXFocusedWindowChangedNotification as CFString, refcon) == .success else {
            // Finder has only just started and does not answer yet.
            guard attempt < 5 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                if self?.active == true, self?.observer == nil { self?.observeFinder(attempt: attempt + 1) }
            }
            return
        }
        AXObserverAddNotification(created, app.ref, kAXTitleChangedNotification as CFString, refcon)
        observer = created
        observedPID = pid
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        scheduleRefresh()
    }

    private func stopObserving() {
        refresh?.cancel()
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        observedPID = 0
        windowPaths.removeAll()
    }

    private func axNotification(_ name: String, element: AXElement) {
        if name == kAXUIElementDestroyedNotification as String {
            if let path = windowPaths.removeValue(forKey: element) { history.push(path, now: now) }
        } else {
            scheduleRefresh()
        }
    }

    /// Remembers which folder the focused Finder window shows, once a burst of notifications is over.
    private func scheduleRefresh() {
        refresh?.cancel()
        // Asked for on the spot only when a tool needs an answer: a prompt out of nowhere explains nothing.
        guard ToolAccess.isAllowed(.finder) else { return }
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let observer, observedPID > 0 else { return }
            guard let window = AXElement.application(observedPID).element(kAXFocusedWindowAttribute), window.subrole == "AXStandardWindow",
                  let path = await frontWindowFolder(timeout: 2)?.path, !Task.isCancelled else { return }
            if windowPaths[window] == nil {
                AXObserverAddNotification(observer, window.ref, kAXUIElementDestroyedNotification as CFString, Unmanaged.passUnretained(self).toOpaque())
            }
            windowPaths[window] = path
        }
    }

    private func frontWindowFolder(timeout: TimeInterval) async -> URL? {
        let target = AppleEvents.Object.property("pURL", of: .property("fvtg", of: .element("brow", 1, of: .app)))
        return try? await AppleEvents.get(target, from: Automation.finder, timeout: timeout).get().file
    }

    // MARK: Right-click extras

    static var extensionEnabled: Bool { FIFinderSyncController.isExtensionEnabled }

    static func manageExtension() { FIFinderSyncController.showExtensionManagementInterface() }

    /// Whether the extension's requests may be served at all: module on, right-click extras on,
    /// and the extension switched on in System Settings. Fails closed.
    var acceptsExtensionRequests: Bool {
        settings.enabled && settings.rightClickExtras && Self.extensionEnabled
    }

    /// Handles a request from the Finder extension that already carried the right secret.
    ///
    /// On top of the secret, requests are checked again here: the module, its right-click extras and
    /// the extension must all be on, Finder must be the frontmost app, the paths must exist, and
    /// every path must be in Finder's current selection or the folder it shows. Terminal and
    /// templates also require real folders (symlinks resolved). Every action is read-only,
    /// clipboard-only, sets a color tag, writes a new file without overwriting, or goes through a
    /// folder picker or a review the user confirms.
    /// Returns false when the request is refused.
    func handle(_ message: FinderIPC.Message) -> Bool {
        guard acceptsExtensionRequests,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return false }
        guard message.paths.count <= FinderIPC.pathLimit else {
            HUD.shared.error("Too many items at once", "Up to \(FinderIPC.pathLimit.formatted()) work together. Nothing was changed.")
            return true
        }
        guard let request = FinderRequest(message) else { return false }
        // Finder still waits for the extension's menu, so its selection is asked for after this reply.
        ToolAccess.use(.finder, for: Tool.rightClickExtras.title) {
            Task {
                guard let allowed = await self.selectionAndFolders(), FinderRequest.allPathsAllowed(request.urls.map(\.path), allowed: allowed) else {
                    return HUD.shared.error("Nothing was done", "Those items are no longer selected in Finder.")
                }
                self.perform(request)
            }
        }
        return true
    }

    private func perform(_ request: FinderRequest) {
        switch request.action {
        case .terminal: openIn(KeyboardModule.terminalBundleID, request.urls)
        case .vscode: openIn("com.microsoft.VSCode", request.urls)
        case .template: chooseTemplate(for: request.urls.first)
        case .move: transfer(request.urls, move: true)
        case .copy: transfer(request.urls, move: false)
        case .tag: tag(request.urls, label: request.label ?? 0)
        case .sha256: checksum(request.urls)
        case .stripLocation: stripLocation(request.urls)
        case .nameContent: NamingPanel.shared.start(request.urls)
        }
    }

    /// Paths of Finder's selection, the folder a new item would go into and the front window's folder.
    /// nil when Finder cannot be asked: the request is then refused.
    private func selectionAndFolders() async -> Set<String>? {
        guard case .success(let selection) = await AppleEvents.get(.property("sele", of: .app), from: Automation.finder, as: "alst", timeout: 5) else { return nil }
        var paths = Set(selection.items.compactMap(\.file?.path))
        if case .success(let place) = await AppleEvents.get(.property("pins", of: .app), from: Automation.finder),
           case .success(let url) = await AppleEvents.get("pURL", ofReturned: place, from: Automation.finder), let path = url.file?.path { paths.insert(path) }
        if let path = await frontWindowFolder(timeout: 2)?.path { paths.insert(path) }
        return Set(paths.map(FinderRequest.normalize))
    }

    private func openIn(_ bundleID: String, _ urls: [URL]) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            HUD.shared.error("That app is not installed any more")
            return
        }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static var templatesFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolchest/Templates", isDirectory: true)
    }

    static let starterTemplates: [(String, String)] = [
        ("Text File.txt", ""),
        ("Markdown.md", "# Title\n\n"),
        ("Shell Script.sh", "#!/bin/zsh\nset -euo pipefail\n\n"),
        ("Python Script.py", "#!/usr/bin/env python3\n\n\ndef main() -> None:\n    pass\n\n\nif __name__ == \"__main__\":\n    main()\n"),
        ("Web Page.html", "<!doctype html>\n<html lang=\"en\">\n<head>\n  <meta charset=\"utf-8\">\n  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n  <title>Untitled</title>\n</head>\n<body>\n</body>\n</html>\n"),
        ("Data.json", "{}\n"),
    ]

    /// Creates the templates folder with a few starters the first time it's needed.
    static func ensureTemplates() -> [URL] {
        let folder = templatesFolder
        let manager = FileManager.default
        if !manager.fileExists(atPath: folder.path) {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, body) in starterTemplates {
                manager.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data(body.utf8))
            }
        }
        let items = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private var templateTarget: URL?

    private func chooseTemplate(for folder: URL?) {
        guard let folder else { return }
        templateTarget = folder
        let menu = NSMenu(title: "New File from Template")
        for template in Self.ensureTemplates() {
            let item = NSMenuItem(title: template.lastPathComponent, action: #selector(TemplateTarget.pick(_:)), keyEquivalent: "")
            item.representedObject = template
            item.target = TemplateTarget.shared
            item.image = NSWorkspace.shared.icon(forFile: template.path)
            item.image?.size = CGSize(width: 16, height: 16)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let open = NSMenuItem(title: "Open Templates Folder", action: #selector(TemplateTarget.openFolder(_:)), keyEquivalent: "")
        open.target = TemplateTarget.shared
        menu.addItem(open)
        TemplateTarget.shared.onPick = { [weak self] template in self?.create(from: template) }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func create(from template: URL) {
        guard let folder = templateTarget else { return }
        let destination = FileNaming.unique(template.lastPathComponent, in: folder)
        do {
            try FileManager.default.copyItem(at: template, to: destination)
            select(destination, rename: true)
        } catch {
            HUD.shared.error("Could not make the file", error.localizedDescription)
        }
    }

    private func transfer(_ urls: [URL], move: Bool) {
        let what = Self.describe(urls)
        FilePicker.folder(prompt: move ? "Move Here" : "Copy Here", message: move ? "Move \(what) to:" : "Copy \(what) to:") { destination in
            // Already there: moving would only give it a second name.
            let items = move ? urls.filter { $0.deletingLastPathComponent().standardizedFileURL != destination.standardizedFileURL } : urls
            guard !items.isEmpty else { return HUD.shared.show("folder", "Already in \(destination.lastPathComponent)") }
            HUD.shared.busy(move ? "folder" : "plus.square.on.square", "\(move ? "Moving" : "Copying") \(what)…")
            Task {
                // Another disk or a large folder takes its time, so the work has a thread of its own.
                let failures = await Task.detached(priority: .userInitiated) { () -> [String] in
                    items.filter { item in
                        let target = FileNaming.unique(item.lastPathComponent, in: destination)
                        do {
                            if move { try FileManager.default.moveItem(at: item, to: target) } else { try FileManager.default.copyItem(at: item, to: target) }
                            return false
                        } catch { return true }
                    }.map(\.lastPathComponent)
                }.value
                if failures.isEmpty {
                    HUD.shared.show(move ? "folder.fill" : "plus.square.fill.on.square.fill", "\(move ? "Moved" : "Copied") \(what)", detail: "To \(destination.lastPathComponent)")
                } else {
                    HUD.shared.error("\(items.count - failures.count) of \(items.count) done", "Could not \(move ? "move" : "copy") \(failures.prefix(3).joined(separator: ", ")).")
                }
            }
        }
    }

    static func describe(_ urls: [URL]) -> String {
        urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) items"
    }

    private func tag(_ urls: [URL], label: Int) {
        guard (0...7).contains(label) else { return }
        var failed = 0
        for var url in urls {
            var values = URLResourceValues()
            values.labelNumber = label
            do { try url.setResourceValues(values) } catch { failed += 1 }
        }
        if failed > 0 { HUD.shared.error("Could not tag \(failed == 1 ? "1 item" : "\(failed) items")") }
    }

    private func checksum(_ urls: [URL]) {
        let files = urls.filter { !$0.hasDirectoryPath }
        guard !files.isEmpty else { return }
        HUD.shared.busy("number", "Working out the SHA-256…")
        Task.detached(priority: .userInitiated) {
            var lines: [String] = []
            var failure: String?
            for file in files {
                do {
                    let hash = try FileNaming.sha256(of: file)
                    lines.append(files.count == 1 ? hash : "\(hash)  \(file.lastPathComponent)")
                } catch {
                    failure = error.localizedDescription
                }
            }
            let text = lines.joined(separator: "\n")
            await MainActor.run {
                if let failure, lines.isEmpty {
                    HUD.shared.error("Could not read the file", failure)
                    return
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                HUD.shared.show("number", "SHA-256 copied", detail: files.count == 1 ? String(text.prefix(16)) + "…" : "\(lines.count) files")
            }
        }
    }

    private func stripLocation(_ urls: [URL]) {
        Task.detached(priority: .userInitiated) {
            var written: [URL] = []
            var none = 0
            var problems: [String] = []
            for url in urls {
                switch FileNaming.stripLocation(url) {
                case .written(let output): written.append(output)
                case .noLocation: none += 1
                case .unsupported: problems.append("\(url.lastPathComponent) is not a picture Toolchest can read.")
                case .failed(let message): problems.append(message)
                }
            }
            let summary = (written, none, problems)
            await MainActor.run {
                let (written, none, problems) = summary
                if let problem = problems.first {
                    HUD.shared.error("Location not removed", problem)
                } else if written.isEmpty {
                    HUD.shared.show("location.slash", none == 1 ? "This photo has no location" : "None of them has a location")
                } else {
                    HUD.shared.show("location.slash.fill", written.count == 1 ? "Saved a copy without location" : "Saved \(written.count) copies without location",
                                    detail: written.count == 1 ? written[0].lastPathComponent : "The originals are unchanged.")
                    self.select(written[0], rename: false)
                }
            }
        }
    }
}

/// A parsed, validated request from the Finder extension.
struct FinderRequest: Equatable {
    enum Action: String { case terminal, vscode, template, move, copy, tag, sha256, stripLocation = "strip-location", nameContent = "name-content" }

    let action: Action
    let urls: [URL]
    let label: Int?

    /// Validates paths: absolute, no "..", existing (a dangling symlink counts as existing but is
    /// refused where a folder is needed). Folder-only actions resolve symlinks first and require a
    /// real directory.
    init?(_ message: FinderIPC.Message) {
        guard let action = Action(rawValue: message.action), !message.paths.isEmpty, message.paths.count <= FinderIPC.pathLimit else { return nil }
        var urls: [URL] = []
        for path in message.paths {
            guard path.hasPrefix("/"), !path.split(separator: "/").contains(".."), FileNaming.lexists(path) else { return nil }
            let needsFolder = action == .terminal || action == .template
            if needsFolder {
                let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
                guard FileNaming.isRealDirectory(resolved.path) else { return nil }
                urls.append(URL(fileURLWithPath: resolved.path, isDirectory: true))
            } else {
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                urls.append(URL(fileURLWithPath: path, isDirectory: isDirectory.boolValue))
            }
        }
        if action == .tag, !(0...7).contains(message.label ?? -1) { return nil }
        self.action = action
        self.urls = urls
        self.label = message.label
    }

    /// One comparable form for a path: symlinks resolved, no trailing slash.
    static func normalize(_ path: String) -> String {
        var resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        while resolved.count > 1 && resolved.hasSuffix("/") { resolved.removeLast() }
        return resolved
    }

    /// Every path must be one Finder reports as selected or shown.
    static func allPathsAllowed(_ paths: [String], allowed: Set<String>) -> Bool {
        !paths.isEmpty && paths.allSatisfy { allowed.contains(normalize($0)) }
    }
}

@MainActor
final class TemplateTarget: NSObject {
    static let shared = TemplateTarget()
    var onPick: ((URL) -> Void)?

    @objc func pick(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { onPick?(url) }
    }

    @objc func openFolder(_ sender: NSMenuItem) {
        _ = FinderModule.ensureTemplates()
        NSWorkspace.shared.open(FinderModule.templatesFolder)
    }
}
