// Toolchest's Finder Sync extension: adds the right-click extras to Finder.
//
// The extension is sandboxed, so it does as little as possible itself. Copy Path happens here
// (the pasteboard is available to the sandbox); every other action goes to the Toolchest app over
// the private channel in ToolchestIPC.swift, because the app can read and write the selected files,
// show panels and launch other apps. The app checks every request before acting on it.
import AppKit
import FinderSync

@objc(ToolchestFinderSync)
final class ToolchestFinderSync: FIFinderSync {
    private static let colors: [(name: String, label: Int, color: NSColor)] = [
        ("None", 0, .clear), ("Red", 6, .systemRed), ("Orange", 7, .systemOrange), ("Yellow", 5, .systemYellow), ("Green", 2, .systemGreen),
        ("Blue", 4, .systemBlue), ("Purple", 3, .systemPurple), ("Gray", 1, .systemGray),
    ]
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "dng", "webp"]

    override init() {
        super.init()
        // Monitoring the whole file system is what makes the menu appear in every folder.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems || menuKind == .contextualMenuForContainer else { return nil }
        let controller = FIFinderSyncController.default()
        let items = menuKind == .contextualMenuForItems ? (controller.selectedItemURLs() ?? []) : []
        let menu = NSMenu(title: "")

        menu.addItem(item(items.count > 1 ? "Copy Paths" : "Copy Path", #selector(copyPath(_:)), symbol: "doc.on.clipboard"))
        // The rest needs Toolchest. With the extras off there, items that do nothing have no place in the menu,
        // and Copy Path, which happens right here, stays.
        guard ToolchestIPC.readSecret(FinderIPC.secretURL) != nil else { return menu }
        let terminal = Self.isInstalled("dev.warp.Warp-Stable", path: "/Applications/Warp.app") ? "Warp" : "Terminal"
        menu.addItem(item("Open in \(terminal)", #selector(openTerminal(_:)), symbol: "terminal"))
        if Self.isInstalled("com.microsoft.VSCode", path: "/Applications/Visual Studio Code.app") {
            menu.addItem(item("Open in VS Code", #selector(openVSCode(_:)), symbol: "chevron.left.forwardslash.chevron.right"))
        }
        menu.addItem(item("New File from Template…", #selector(newFromTemplate(_:)), symbol: "doc.badge.plus"))

        if !items.isEmpty {
            menu.addItem(item("Move To…", #selector(moveTo(_:)), symbol: "folder"))
            menu.addItem(item("Copy To…", #selector(copyTo(_:)), symbol: "plus.square.on.square"))

            let tagItem = NSMenuItem(title: "Color Tag", action: nil, keyEquivalent: "")
            Self.decorate(tagItem, symbol: "tag")
            let tags = NSMenu(title: "Color Tag")
            for color in Self.colors {
                let entry = item(color.name, #selector(colorTag(_:)), symbol: color.label == 0 ? "circle.slash" : nil)
                if color.label != 0 { Self.show(Self.dot(color.color), on: entry) }
                entry.tag = color.label
                tags.addItem(entry)
            }
            tagItem.submenu = tags
            menu.addItem(tagItem)

            if items.contains(where: { !$0.hasDirectoryPath }) {
                menu.addItem(item("Name by Content…", #selector(nameByContent(_:)), symbol: "doc.text.magnifyingglass"))
                menu.addItem(item("Copy SHA-256", #selector(checksum(_:)), symbol: "number"))
            }
            if items.contains(where: { Self.imageExtensions.contains($0.pathExtension.lowercased()) }) {
                menu.addItem(item("Remove Photo Location", #selector(stripLocation(_:)), symbol: "location.slash"))
            }
        }
        return menu
    }

    private static func decorate(_ entry: NSMenuItem, symbol: String) { show(picture(symbol), on: entry) }

    /// macOS 27 leaves menu images out unless an item asks for them.
    private static func show(_ image: NSImage?, on entry: NSMenuItem) {
        entry.image = image
        if #available(macOS 27.0, *) { entry.preferredImageVisibility = .visible }
    }

    /// A Finder tag's colored dot.
    private static func dot(_ color: NSColor) -> NSImage? {
        draw(NSSize(width: 18, height: 16)) {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 4, y: 3, width: 10, height: 10)).fill()
        }
    }

    private static func draw(_ box: NSSize, _ work: () -> Void) -> NSImage? {
        let scale: CGFloat = 2
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width * scale), pixelsHigh: Int(box.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = box
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        work()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: box)
        image.addRepresentation(bitmap)
        return image
    }

    /// The symbol as a finished picture. Finder gets the menu from another process and no longer knows that a
    /// symbol takes the color of the text around it, so it would be black on a dark menu.
    private static func picture(_ symbol: String) -> NSImage? {
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let look = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular).applying(.init(paletteColors: [NSColor(white: dark ? 1 : 0, alpha: 0.85)]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return nil }
        let box = NSSize(width: 18, height: 16), size = image.size
        return draw(box) { image.draw(in: NSRect(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2, width: size.width, height: size.height)) }
    }

    /// The sandbox can hide Launch Services answers, so a plain look at /Applications backs them up.
    private static func isInstalled(_ bundleID: String, path: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil || FileManager.default.fileExists(atPath: path)
    }

    private func item(_ title: String, _ action: Selector, symbol: String?) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        if let symbol { Self.decorate(entry, symbol: symbol) }
        return entry
    }

    /// The selected items, or the folder the menu was opened in.
    private var targets: [URL] {
        let controller = FIFinderSyncController.default()
        if let selected = controller.selectedItemURLs(), !selected.isEmpty { return selected }
        return controller.targetedURL().map { [$0] } ?? []
    }

    private var folder: URL? { FIFinderSyncController.default().targetedURL() }

    @objc private func copyPath(_ sender: NSMenuItem) {
        let paths = targets.map(\.path)
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    @objc private func openTerminal(_ sender: NSMenuItem) { send("terminal", folderTargets) }
    @objc private func openVSCode(_ sender: NSMenuItem) { send("vscode", targets) }
    @objc private func newFromTemplate(_ sender: NSMenuItem) { send("template", folderTargets) }
    @objc private func moveTo(_ sender: NSMenuItem) { send("move", targets) }
    @objc private func copyTo(_ sender: NSMenuItem) { send("copy", targets) }
    @objc private func colorTag(_ sender: NSMenuItem) { send("tag", targets, extra: sender.tag) }
    @objc private func checksum(_ sender: NSMenuItem) { send("sha256", targets) }
    @objc private func stripLocation(_ sender: NSMenuItem) { send("strip-location", targets) }
    @objc private func nameByContent(_ sender: NSMenuItem) { send("name-content", targets) }

    /// Folders among the selection, or the folder the menu was opened in.
    private var folderTargets: [URL] {
        let selectedFolders = (FIFinderSyncController.default().selectedItemURLs() ?? []).filter(\.hasDirectoryPath)
        if !selectedFolders.isEmpty { return selectedFolders }
        return folder.map { [$0] } ?? []
    }

    private func send(_ action: String, _ urls: [URL], extra label: Int? = nil) {
        // One more than Toolchest takes, so it can say that it is too many instead of doing a part.
        let paths = urls.prefix(FinderIPC.pathLimit + 1).map(\.path)
        guard !paths.isEmpty, !Self.deliver(action, paths, label) else { return }
        // Toolchest is not running, or busy for a moment. Start it if need be, and hand the request over as
        // soon as it listens. Opening a running app would bring its Settings up.
        if NSRunningApplication.runningApplications(withBundleIdentifier: Self.toolchest).isEmpty { Self.openToolchest() }
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<40 {
                usleep(200_000)
                if Self.deliver(action, paths, label) { return }
            }
        }
    }

    /// False when nobody is listening.
    private static func deliver(_ action: String, _ paths: [String], _ label: Int?) -> Bool {
        guard let secret = ToolchestIPC.readSecret(FinderIPC.secretURL), secret != FinderIPC.asleep,
              let data = try? JSONEncoder().encode(FinderIPC.Message(secret: secret, action: action, paths: paths, label: label)) else { return false }
        return ToolchestIPC.send(data, to: FinderIPC.portName) != nil
    }

    private static let toolchest = "info.gabrimatic.toolchest"

    private static func openToolchest() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: toolchest) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
