import AppKit
import ApplicationServices

/// The permissions behind the tools. The welcome window and Settings list only those that a tool which
/// is on needs, so nobody is asked for something nothing uses. All of them are optional: a tool without
/// its permission waits, and everything else works.
@MainActor
enum ToolAccess {
    private static let accessibility = AccessItem.accessibility("To notice the keys and clicks your tools answer to, and to move windows for you.", optional: true)
    private static let screen = AccessItem.screenRecording("To read the part of the screen you drag over. Nothing is recorded.", optional: true)
    private static let finder = automation("Finder", Automation.finder, symbol: "folder", "To know which folder you are in and what you have selected.")
    private static let systemEvents = automation("System Events", Automation.systemEvents, symbol: "circle.lefthalf.filled", "To switch between Light and Dark Mode.")
    private static let mail = automation("Mail", Automation.mail, symbol: "envelope", "To copy the link of the message you selected. Mail opens in the background while macOS asks.")

    static func item(_ need: Need) -> AccessItem {
        switch need {
        case .accessibility: accessibility
        case .screenRecording: screen
        case .finder: finder
        case .systemEvents: systemEvents
        case .mail: mail
        }
    }

    /// macOS asks about these on the spot, with Allow and Don’t Allow, so they carry no steps.
    private static func automation(_ app: String, _ bundleID: String, symbol: String, _ reason: String) -> AccessItem {
        AccessItem(id: "automation.\(bundleID)", title: "Automation: \(app)", reason: reason, symbol: symbol, optional: true, pane: "Privacy_Automation",
                   answer: { Automation.answer(bundleID) }, prompt: { Task { await Automation.ask(bundleID) } })
    }

    // MARK: What is listed

    /// What the tools that are on need.
    private static var wanted: Set<Need> = []
    /// What else was asked for in this run, for example by the Shortcut Inspector.
    private static var asked: Set<Need> = []
    /// While the welcome window is up only the two that System Settings holds are listed. macOS asks for
    /// the others by itself, the first time a tool uses them.
    static var welcoming = false { didSet { if welcoming != oldValue { list() } } }

    /// The list to start with, before anything is on screen.
    static func initial(_ needs: Set<Need>, welcoming first: Bool) -> [AccessItem] {
        wanted = needs
        welcoming = first
        return items
    }

    private static var items: [AccessItem] {
        Need.allCases.filter { wanted.union(asked).contains($0) && (!welcoming || $0 == .accessibility || $0 == .screenRecording) }.map(item)
    }

    static func want(_ needs: Set<Need>) {
        guard needs != wanted else { return }
        wanted = needs
        list()
    }

    private static func list() {
        let now = items, center = AccessCenter.shared
        if now.map(\.id) != center.items.map(\.id) { center.start(now) }
        center.refresh()
    }

    /// Lists one more, for something other than a tool with a switch.
    static func bringUp(_ need: Need) {
        asked.insert(need)
        list()
    }

    /// What the tools of one module that are on still wait for.
    static func missing(in module: Module, _ settings: Settings) -> [AccessItem] {
        let needs = settings.needs(in: module)
        return Need.allCases.filter(needs.contains).map(item).filter { !$0.isAllowed }
    }

    // MARK: Using one

    /// What macOS is asking about right now.
    private static var asking: Set<Need> = []

    /// Asked fresh each time, because the user can change it at any moment.
    static func isAllowed(_ need: Need) -> Bool {
        switch need {
        case .accessibility: AccessibilityTrust.answer == .allowed
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .finder: Automation.answer(Automation.finder) == .allowed
        case .systemEvents: Automation.answer(Automation.systemEvents) == .allowed
        case .mail: Automation.answer(Automation.mail) == .allowed
        }
    }

    /// Runs `work` when the permission is there. When it is not, asks for it the way macOS offers, and
    /// says plainly what is missing. Never fails without a word.
    static func use(_ need: Need, for feature: String, _ work: @escaping @MainActor () -> Void) {
        if isAllowed(need) { return work() }
        bringUp(need)
        let app: String
        switch need {
        case .accessibility, .screenRecording: return PermissionWindow.shared.show(item(need), for: feature, then: work)
        case .finder: app = Automation.finder
        case .systemEvents: app = Automation.systemEvents
        case .mail: app = Automation.mail
        }
        // macOS remembers a refusal and never asks twice, so the switch in System Settings is the way back.
        if Automation.answer(app) == .refused { return PermissionWindow.shared.show(item(need), for: feature, then: work) }
        // The question is on screen already.
        guard asking.insert(need).inserted else { return }
        Task {
            defer { asking.remove(need) }
            if await Automation.ask(app) {
                work()
            } else {
                HUD.shared.show("hand.raised", "\(feature) needs your permission", detail: "The switch is in Toolchest’s settings, under Permissions.", duration: 3.5)
            }
            AccessCenter.shared.refresh()
        }
    }
}

/// Whether Toolchest may send another app Apple events. macOS can only say while that app runs, so the
/// last answer is remembered for when it does not.
enum Automation {
    static let finder = "com.apple.finder", systemEvents = "com.apple.systemevents", mail = "com.apple.mail"
    private static let key = "automation.answers"

    static func answer(_ bundleID: String) -> AccessAnswer {
        if let now = determine(bundleID, ask: false) {
            remember(now, for: bundleID)
            return now
        }
        switch (UserDefaults.standard.dictionary(forKey: key) as? [String: Int])?[bundleID] {
        case 1: return .allowed
        case 0: return .refused
        default: return .notAsked
        }
    }

    /// Shows macOS’s own prompt when it has not been answered yet. True when the answer is yes.
    @discardableResult
    static func ask(_ bundleID: String) async -> Bool {
        guard await startQuietly(bundleID) else { return false }
        // The call waits for the user, so it has a thread to itself.
        let now = await Task.detached(priority: .userInitiated) { determine(bundleID, ask: true) }.value
        if let now { remember(now, for: bundleID) }
        return now == .allowed
    }

    /// An app has to run before macOS can ask about it. It opens in the background, with no window in front.
    static func startQuietly(_ bundleID: String) async -> Bool {
        if AppleEvents.isRunning(bundleID) { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        guard (try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)) != nil else { return false }
        for _ in 0..<20 where !AppleEvents.isRunning(bundleID) { try? await Task.sleep(for: .milliseconds(100)) }
        return AppleEvents.isRunning(bundleID)
    }

    private static func remember(_ answer: AccessAnswer, for bundleID: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        let value = answer == .allowed ? 1 : answer == .refused ? 0 : nil
        guard all[bundleID] != value else { return }
        all[bundleID] = value
        UserDefaults.standard.set(all, forKey: key)
    }

    private static func determine(_ bundleID: String, ask: Bool) -> AccessAnswer? {
        guard AppleEvents.isRunning(bundleID), let target = NSAppleEventDescriptor(bundleIdentifier: bundleID).aeDesc else { return nil }
        switch AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .refused
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return nil
        }
    }
}
