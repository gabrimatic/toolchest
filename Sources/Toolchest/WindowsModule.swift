import AppKit
import ApplicationServices

enum WindowFill {
    /// The visible frame (AX coordinates) of the screen that holds most of `window`.
    static func targetFrame(for window: CGRect, screens: [CGRect]) -> CGRect? {
        screens.max { a, b in
            let ia = a.intersection(window), ib = b.intersection(window)
            return (ia.isNull ? 0 : ia.width * ia.height) < (ib.isNull ? 0 : ib.width * ib.height)
        }
    }
}

/// Quit guard, Isolate Window, Dock clicks and the green window button.
@MainActor
final class WindowsModule {
    var settings = WindowSettings()
    private var holdGuard = HoldGuard(hold: 0.6)
    private var pendingDock: (pid: pid_t, point: CGPoint, at: TimeInterval)?
    private var middlePoint = CGPoint.zero
    /// Where the green button found each window, and the size it reached.
    private var savedFrames: [AXElement: CGRect] = [:]
    private var filled: [AXElement: CGRect] = [:]
    /// The apps Isolate Window hid, and for which app.
    private var isolated: (front: pid_t, hidden: [NSRunningApplication])?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func apply(_ settings: WindowSettings) {
        self.settings = settings
        holdGuard.hold = min(max(settings.holdDuration, 0.2), 3)
    }

    // MARK: Quit guard

    func guardKey(_ key: HoldGuard.Key, down: Bool, pid: pid_t) {
        run(down ? holdGuard.press(.key(key, pid: pid), now: now) : holdGuard.release(now: now))
    }

    /// Whatever was held is held no more, and nothing happens.
    func cancelHold() { run(holdGuard.cancel()) }

    private func run(_ actions: [HoldGuard.Action]) {
        for action in actions {
            switch action {
            case .showRing:
                HoldRing.shared.show(duration: holdGuard.hold, symbol: "power")
            case .hideRing(let completed):
                HoldRing.shared.hide(completed: completed)
            case .scheduleCheck(let delay):
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.01) { [weak self] in
                    guard let self else { return }
                    // A release that was never seen must not close anything.
                    if let held = self.holdGuard.held, !self.isReallyHeld(held) { return self.cancelHold() }
                    self.run(self.holdGuard.check(now: self.now))
                }
            case .hint(let target, let delay):
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.02) { [weak self] in
                    // A second press in the meantime was the answer already.
                    if self?.holdGuard.isArmed == true { self?.hint(target) }
                }
            case .fire(let target):
                fire(target)
            }
        }
    }

    private func isReallyHeld(_ target: HoldGuard.Target) -> Bool {
        switch target {
        case .key: CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
        case .dockQuit: CGEventSource.buttonState(.hidSystemState, button: .center)
        }
    }

    private func hint(_ target: HoldGuard.Target) {
        switch target {
        case .key(.quit, _): HUD.shared.show("command", "Hold ⌘Q to quit", detail: "Or press it twice.")
        case .key(.close, _): HUD.shared.show("command", "Hold ⌘W to close", detail: "Or press it twice.")
        case .dockQuit: HUD.shared.show("computermouse", "Hold the middle button to quit", detail: "Or click twice.")
        }
    }

    private func fire(_ target: HoldGuard.Target) {
        Haptics.play(.commit)
        switch target {
        case .key(.quit, let pid), .dockQuit(let pid):
            guard pid != ownPID, let app = NSRunningApplication(processIdentifier: pid) else { return }
            app.terminate()
        case .key(.close, let pid):
            Synth.postKey(KeyLayout.current.key(13), flags: .maskCommand, toPID: pid) // ⌘W, tagged so the tap lets it through
        }
    }

    // MARK: Isolate

    /// Hides every other app, and brings back the ones it hid when pressed again in the same app.
    func isolate() {
        let front = NSWorkspace.shared.frontmostApplication
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0 != front && $0.processIdentifier != ownPID && !$0.isHidden
        }
        if let isolated, isolated.front == front?.processIdentifier, others.isEmpty {
            self.isolated = nil
            let back = isolated.hidden.filter { !$0.isTerminated && $0.isHidden }
            back.forEach { $0.unhide() }
            if !back.isEmpty {
                HUD.shared.show("macwindow.on.rectangle", back.count == 1 ? "\(back[0].localizedName ?? "The other app") is back" : "\(back.count) apps are back")
                return
            }
        }
        let hidden = others.filter { $0.hide() }
        guard !hidden.isEmpty else { return HUD.shared.show("macwindow", "Nothing else to hide") }
        isolated = front.map { ($0.processIdentifier, hidden) }
        HUD.shared.show("macwindow", "Only \(front?.localizedName ?? "this window")", detail: "The same again brings the rest back.")
    }

    // MARK: Dock

    /// The running app whose Dock icon is at `point` (global top-left coordinates).
    private func dockApp(at point: CGPoint) -> NSRunningApplication? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let item = AXElement.application(dock.processIdentifier, timeout: 0.15).hitTest(point),
              item.subrole == "AXApplicationDockItem" else { return nil }
        let urlValue = item.value(kAXURLAttribute)
        let url = (urlValue as? URL) ?? (urlValue as? NSURL).map { $0 as URL }
        guard let bundleURL = url?.standardizedFileURL else { return nil }
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL == bundleURL }
    }

    /// The windows of an app that are open and not minimized.
    private func openWindows(of pid: pid_t) -> [AXElement] {
        AXElement.application(pid).elements(kAXWindowsAttribute).filter { $0.subrole == "AXStandardWindow" && $0.bool(kAXMinimizedAttribute) != true }
    }

    func dockLeftDown(_ point: CGPoint, frontPID: pid_t) {
        pendingDock = nil
        // With no window open, the click is the Dock's: it opens one or brings a minimized one back.
        guard let app = dockApp(at: point), app.processIdentifier == frontPID, app.processIdentifier != ownPID, !app.isHidden,
              !openWindows(of: app.processIdentifier).isEmpty else { return }
        pendingDock = (app.processIdentifier, point, now)
    }

    func dockLeftUp(_ point: CGPoint) {
        guard let pending = pendingDock else { return }
        pendingDock = nil
        // A drag (rearranging the Dock) or a long press (the Dock menu) is not a click.
        guard hypot(point.x - pending.point.x, point.y - pending.point.y) < 6, now - pending.at < 0.6,
              let app = NSRunningApplication(processIdentifier: pending.pid) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.dockAction(on: app)
        }
    }

    private func dockAction(on app: NSRunningApplication) {
        let windows = openWindows(of: app.processIdentifier)
        switch settings.dockClickAction {
        case .hide:
            app.hide()
        case .minimize:
            windows.forEach { $0.set(kAXMinimizedAttribute, kCFBooleanTrue) }
        case .cycle:
            if windows.count > 1, let back = windows.last {
                back.perform(kAXRaiseAction)
                back.set(kAXMainAttribute, kCFBooleanTrue)
            }
        }
    }

    func middleDown(_ point: CGPoint) {
        guard let app = dockApp(at: point), app.bundleIdentifier != "com.apple.finder", app.processIdentifier != ownPID else { return }
        middlePoint = point
        run(holdGuard.press(.dockQuit(pid: app.processIdentifier), now: now))
    }

    func middleUp(_ point: CGPoint) {
        guard case .dockQuit = holdGuard.held else { return run(holdGuard.release(now: now)) }
        // Moving off the icon calls it off.
        if hypot(point.x - middlePoint.x, point.y - middlePoint.y) > 30 { cancelHold() } else { run(holdGuard.release(now: now)) }
    }

    // MARK: Green button

    func greenButton(_ window: AXElement, fullScreen: Bool) {
        // In full screen the button is the way out, as ever.
        if window.bool("AXFullScreen") == true {
            window.set("AXFullScreen", kCFBooleanFalse)
            return
        }
        if fullScreen {
            window.set("AXFullScreen", kCFBooleanTrue)
            return
        }
        guard let frame = window.frame else { return }
        let primaryHeight = Geometry.primaryHeight
        let screens = NSScreen.screens.map { Geometry.axRect(fromCocoa: $0.visibleFrame, primaryHeight: primaryHeight) }
        guard let target = WindowFill.targetFrame(for: frame, screens: screens) else { return }
        if let saved = savedFrames[window], Geometry.roughlyEqual(frame, target) || Geometry.roughlyEqual(frame, filled[window] ?? target) {
            savedFrames[window] = nil
            filled[window] = nil
            window.setFrame(saved)
        } else if !Geometry.roughlyEqual(frame, target) {
            if savedFrames.count > 64 { savedFrames.removeAll(); filled.removeAll() }
            savedFrames[window] = frame
            window.setFrame(target)
            // Some apps stop short of the size they were given. That is their full size, so the next
            // click still goes back.
            filled[window] = window.frame
        } else {
            // It was opened this large, so there is no size to go back to. A comfortable one in the middle.
            window.setFrame(target.insetBy(dx: (target.width * 0.12).rounded(), dy: (target.height * 0.1).rounded()))
        }
    }
}
