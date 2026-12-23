import AppKit
import Carbon.HIToolbox
import CoreGraphics
import os

/// What the tap needs to decide, published from the main actor whenever settings change.
struct TapConfig: Sendable, Equatable {
    var finder = KeyRules.FinderOptions()
    var quitGuard = false
    var closeGuardApps: Set<String> = []
    var hyper = false
    var hyperEscapeOnTap = false
    var dockClick = false
    var dockMiddle = false
    var greenFill = false
    var watchClipboard = false
    var watchTyping = false

    var wantsKeyboard: Bool {
        finder != KeyRules.FinderOptions() || quitGuard || hyper || watchClipboard || watchTyping
    }
    var wantsMouse: Bool { dockClick || dockMiddle || greenFill || watchClipboard || hyper }
    var isEmpty: Bool { !wantsKeyboard && !wantsMouse }
}

/// Things the tap saw that the main actor acts on.
enum TapSignal: Sendable {
    case guardKey(HoldGuard.Key, down: Bool, pid: pid_t)
    case guardCancelled
    case hyperHeld
    case finderCut(changeCountBefore: Int)
    case finderPasteMove
    case finderPasteAsFile
    case finderReopen
    case finderNewFile
    case finderClose
    case dockLeftDown(CGPoint, frontPID: pid_t)
    case dockLeftUp(CGPoint)
    case middleDown(CGPoint)
    case middleUp(CGPoint)
    case greenButton(AXElement, fullScreen: Bool)
    case copyObserved
    case pasteObserved
    case clickObserved
    case typing
    case cleaningEscDown
    case cleaningEscUp
    case cleaningExit
    /// The Esc that ended Cleaning Mode is up again.
    case cleaningSettled
    /// macOS keeps switching the tap off, or took the permission away.
    case tapLost
}

/// One shared CGEventTap on its own thread, created only while some feature needs it and torn
/// down when none does. It never logs or stores key contents: it only matches a handful of
/// combinations and passes everything else through untouched.
///
/// An active (modifying) tap needs full Accessibility access. It stands between the user and the Mac, so
/// every way it can go wrong ends by itself:
/// - macOS switches it off (it was slow, or the user hit a system key): whatever was held is let go, then
///   it comes back on. When that keeps happening, or the permission is gone, it is taken down instead.
/// - A release is never seen (sleep, a password field, another user's session): a fresh press of a key
///   forgets the old one, and a held Hyper key is checked against the keyboard itself while it is held.
/// - The app crashes or is killed: macOS drops the tap with the process.
final class EventTap: @unchecked Sendable {
    static let shared = EventTap()
    /// Marks events Toolchest posts itself, so the tap lets them through.
    static let syntheticTag: Int64 = 0x4B4E_434B

    private struct State {
        var config = TapConfig()
        var frontBundleID: String?
        var frontPID: pid_t = 0
        var cutChangeCount: Int?
        var layout = KeyLayout()
        /// Keys whose press was rewritten: their repeats and their release get the same rewrite.
        var remapped: [Int64: (code: Int64, addFlags: UInt64)] = [:]
        /// Keys whose press was kept back: nothing more of them reaches an app until they are let go.
        var taken: Set<Int64> = []
        var guarding: Int64?
        var swallowLeftUp = false
        var hyper = HyperState()
        var cleaning: CleaningGate?
        /// Cleaning Mode is over and the Esc that ended it is still down.
        var settling = false
        var lastTypingSignal: TimeInterval = 0
        var stalls: [TimeInterval] = []
        var port: PortBox?

        /// Lets go of everything held. Returns whether the Hyper modifiers have to be released.
        mutating func letGo() -> Bool {
            remapped.removeAll()
            taken.removeAll()
            guarding = nil
            swallowLeftUp = false
            return hyper.reset()
        }
    }

    /// The tap's port, shared with the tap thread (a CFMachPort is safe to use from any thread).
    private struct PortBox: @unchecked Sendable { let port: CFMachPort }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let log = Logger(subsystem: "info.gabrimatic.toolchest", category: "tap")
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "info.gabrimatic.toolchest"

    // Owned by the main actor.
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var installedMask: CGEventMask = 0

    /// Delivered on the main thread.
    var onSignal: (@MainActor @Sendable (TapSignal) -> Void)?

    var isRunning: Bool { tap != nil }

    // MARK: Main-actor control

    /// Applies a new config, creating, re-creating or removing the tap as needed.
    /// Returns false when a needed tap could not be created (no Accessibility permission).
    @MainActor @discardableResult
    func update(_ config: TapConfig) -> Bool {
        // While the Esc that ended Cleaning Mode is still down the tap stays as it is.
        let cleaning = state.withLock { s -> Bool in
            s.config = config
            return s.cleaning != nil || s.settling
        }
        let mask = Self.mask(for: config, cleaning: cleaning)
        if mask == 0 { stop(); return true }
        if tap != nil && mask == installedMask { return true }
        stop()
        return start(mask: mask)
    }

    @MainActor
    func setFrontmost(bundleID: String?, pid: pid_t) {
        state.withLock {
            $0.frontBundleID = bundleID
            $0.frontPID = pid
        }
    }

    @MainActor
    func setLayout(_ layout: KeyLayout) { state.withLock { $0.layout = layout } }

    @MainActor
    func setCutChangeCount(_ count: Int?) { state.withLock { $0.cutChangeCount = count } }

    /// Starts swallowing all input. The caller has already put the overlay on screen.
    @MainActor
    func beginCleaning(duration: TimeInterval) -> Bool {
        let gate = CleaningGate(start: ProcessInfo.processInfo.systemUptime, duration: duration)
        state.withLock { $0.cleaning = gate }
        let config = state.withLock { $0.config }
        stop()
        if start(mask: Self.mask(for: config, cleaning: true)) { return true }
        state.withLock { $0.cleaning = nil }
        _ = update(config)
        return false
    }

    /// Stops swallowing. Safe to call more than once. The Esc that was held to leave is still down at that
    /// moment, and an app would take it for its own, so it is kept back until it is up again.
    @MainActor
    func endCleaning() {
        let settling = state.withLock { s -> Bool? in
            guard let gate = s.cleaning else { return nil }
            s.cleaning = nil
            guard gate.escDownAt != nil else { return false }
            s.taken.insert(Int64(kVK_Escape))
            s.settling = true
            return true
        }
        guard let settling else { return }
        guard settling else { return restart() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self.settle() } }
    }

    @MainActor
    func settle() {
        guard state.withLock({ s in defer { s.settling = false }; return s.settling }) else { return }
        restart()
    }

    /// Takes the tap down and puts back what the settings ask for.
    @MainActor
    private func restart() {
        let config = state.withLock { $0.config }
        stop()
        if !config.isEmpty { _ = start(mask: Self.mask(for: config, cleaning: false)) }
    }

    /// After sleep, or another user's turn at the Mac: nothing is held any more, and macOS may have
    /// switched the tap off without a word.
    @MainActor
    func freshen() {
        guard let port = tap else { return }
        releaseHeld()
        state.withLock { $0.stalls.removeAll() }
        if !CGEvent.tapIsEnabled(tap: port) { CGEvent.tapEnable(tap: port, enable: true) }
    }

    /// For timers: whether the cleaning gate wants to exit now (Esc held or time up).
    @MainActor
    func cleaningTick() -> Bool {
        state.withLock { s in
            guard var gate = s.cleaning else { return true }
            let done = gate.tick(now: ProcessInfo.processInfo.systemUptime)
            s.cleaning = gate
            return done
        }
    }

    @MainActor
    func cleaningEscProgress() -> Double {
        state.withLock { $0.cleaning?.escProgress(now: ProcessInfo.processInfo.systemUptime) ?? 0 }
    }

    static func mask(for config: TapConfig, cleaning: Bool) -> CGEventMask {
        if cleaning {
            // Everything: keys, clicks, movement, scrolling, gestures and media keys.
            return CGEventMask.max
        }
        var mask: CGEventMask = 0
        func add(_ type: CGEventType) { mask |= CGEventMask(1) << CGEventMask(type.rawValue) }
        if config.wantsKeyboard {
            add(.keyDown); add(.keyUp); add(.flagsChanged)
        }
        if config.wantsMouse {
            add(.leftMouseDown); add(.leftMouseUp)
            if config.dockMiddle { add(.otherMouseDown); add(.otherMouseUp) }
        }
        return mask
    }

    @MainActor
    private func start(mask: CGEventMask) -> Bool {
        guard tap == nil else { return true }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("event tap refused (Accessibility not granted?)")
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        tap = port
        let box = PortBox(port: port)
        state.withLock { $0.port = box }
        installedMask = mask
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let unsafeSource = source
        nonisolated(unsafe) let unsafePort = port
        let thread = Thread { [weak self] in
            let loop = CFRunLoopGetCurrent()
            self?.runLoop = loop
            CFRunLoopAddSource(loop, unsafeSource, .commonModes)
            CGEvent.tapEnable(tap: unsafePort, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Toolchest event tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return true
    }

    @MainActor
    private func stop() {
        guard let port = tap else { return }
        releaseHeld()
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        if let runLoop { CFRunLoopStop(runLoop) }
        tap = nil
        runLoop = nil
        installedMask = 0
        state.withLock {
            $0.port = nil
            $0.settling = false
        }
    }

    // MARK: Tap thread

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            recover()
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticTag { return pass }

        let now = ProcessInfo.processInfo.systemUptime
        if let verdict = cleaningVerdict(type, event, now: now) {
            return verdict ? pass : nil
        }

        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            return handleKey(type, event, now: now)
        case .leftMouseDown, .leftMouseUp, .otherMouseDown, .otherMouseUp:
            return handleMouse(type, event)
        default:
            return pass
        }
    }

    /// macOS switched the tap off. Keys let go in the meantime were never seen, so nothing counts as held.
    /// The tap goes back on, unless this keeps happening or the permission is gone: a tap that fights
    /// macOS makes every key late.
    private func recover() {
        let now = ProcessInfo.processInfo.systemUptime
        let (hyperHeld, guarding, stalls, box) = state.withLock { s -> (Bool, Bool, Int, PortBox?) in
            let guarding = s.guarding != nil
            let held = s.letGo()
            s.stalls = s.stalls.filter { now - $0 < 20 } + [now]
            return (held, guarding, s.stalls.count, s.port)
        }
        if hyperHeld { Synth.postHyperModifiers(down: false) }
        if guarding { send(.guardCancelled) }
        guard stalls <= 5, AXIsProcessTrusted(), let box else {
            log.error("event tap given up after \(stalls) stops")
            send(.tapLost)
            return
        }
        CGEvent.tapEnable(tap: box.port, enable: true)
    }

    /// nil when cleaning mode is off; true to pass the event, false to swallow it.
    private func cleaningVerdict(_ type: CGEventType, _ event: CGEvent, now: TimeInterval) -> Bool? {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let input: CleaningGate.Input
        if type == .keyDown && keyCode == Int64(kVK_Escape) {
            input = .escDown
        } else if type == .keyUp && keyCode == Int64(kVK_Escape) {
            input = .escUp
        } else {
            input = .other
        }
        let result = state.withLock { s -> (CleaningGate.Verdict, Bool)? in
            guard var gate = s.cleaning else { return nil }
            let firstEscDown = input == .escDown && gate.escDownAt == nil
            let verdict = gate.process(input, now: now)
            s.cleaning = gate
            return (verdict, firstEscDown)
        }
        guard let (verdict, firstEscDown) = result else { return nil }
        switch verdict {
        case .swallow:
            if firstEscDown { send(.cleaningEscDown) }
            if input == .escUp { send(.cleaningEscUp) }
            return false
        case .exit:
            send(.cleaningExit)
            return input == .other
        case .pass:
            return true
        }
    }

    private func handleKey(_ type: CGEventType, _ event: CGEvent, now: TimeInterval) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let mods = KeyRules.Mods(event.flags)
        let (config, frontBundleID, frontPID, layout) = state.withLock { ($0.config, $0.frontBundleID, $0.frontPID, $0.layout) }
        /// The letter it types, by its US key code.
        let letter = Int(layout.usCode(keyCode))

        if type == .flagsChanged {
            // Command released while a guarded ⌘Q/⌘W is held counts as letting go. The key itself stays
            // kept back until it is up, or its repeats would type into the app.
            let released = !event.flags.contains(.maskCommand) && state.withLock { s in defer { s.guarding = nil }; return s.guarding != nil }
            if released { send(.guardKey(.quit, down: false, pid: frontPID)) }
            return pass
        }

        let isDown = type == .keyDown
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        // A fresh press: whatever this key did before is over, even if its release was never seen.
        if isDown, !isRepeat { state.withLock { $0.remapped[keyCode] = nil; $0.taken.remove(keyCode) } }

        // Hyper key first: it changes what every other key means.
        if config.hyper, let verdict = hyperVerdict(event, keyCode: Int(keyCode), isDown: isDown, now: now, escapeOnTap: config.hyperEscapeOnTap) {
            return verdict ? pass : nil
        }

        // The guard's own key, held or let go.
        if !isDown || isRepeat {
            let (taken, guarded, settled) = state.withLock { s -> (Bool, Bool, Bool) in
                let taken = s.taken.contains(keyCode)
                guard !isDown else { return (taken, false, false) }
                let guarded = s.guarding == keyCode
                if guarded { s.guarding = nil }
                s.taken.remove(keyCode)
                return (taken, guarded, taken && s.settling)
            }
            if guarded { send(.guardKey(.quit, down: false, pid: frontPID)) }
            if settled { send(.cleaningSettled) }
            if taken { return nil }
        }

        // A key rewritten on the way down gets the same rewrite while it repeats and when it is let go.
        if let rule = state.withLock({ s -> (code: Int64, addFlags: UInt64)? in
            defer { if !isDown { s.remapped[keyCode] = nil } }
            return s.remapped[keyCode]
        }) {
            event.setIntegerValueField(.keyboardEventKeycode, value: rule.code)
            event.flags = CGEventFlags(rawValue: event.flags.rawValue | rule.addFlags)
            return pass
        }

        guard isDown, !isRepeat else { return pass }

        // The quit guard.
        if config.quitGuard {
            let key = KeyRules.quitKey(keyCode: letter, mods: mods, frontBundleID: frontBundleID,
                                       ownBundleID: ownBundleID, closeGuardApps: config.closeGuardApps)
            if key != .none {
                state.withLock { $0.guarding = keyCode; $0.taken.insert(keyCode) }
                send(.guardKey(key == .quit ? .quit : .close, down: true, pid: frontPID))
                return nil
            }
        }

        if config.watchClipboard && mods == .command {
            if letter == kVK_ANSI_C || letter == kVK_ANSI_X { send(.copyObserved) }
            if letter == kVK_ANSI_V { send(.pasteObserved) }
        }
        if config.watchTyping && mods.isDisjoint(with: [.command, .control]) {
            let due = state.withLock { s -> Bool in
                guard now - s.lastTypingSignal > 0.25 else { return false }
                s.lastTypingSignal = now
                return true
            }
            if due { send(.typing) }
        }

        // Finder remaps.
        guard frontBundleID == "com.apple.finder", config.finder != KeyRules.FinderOptions() else { return pass }
        let rule = KeyRules.finderRule(
            keyCode: letter, mods: mods, options: config.finder,
            cutArmed: { self.state.withLock { $0.cutChangeCount } == Pasteboard.changeCount },
            focusInFileList: { Self.finderFocusInFileList(pid: frontPID) },
            pasteboard: { Pasteboard.kind() })
        /// Keeps the key back, repeats and all, and lets the main thread do the work.
        func take(_ signal: TapSignal) -> Unmanaged<CGEvent>? {
            state.withLock { _ = $0.taken.insert(keyCode) }
            send(signal)
            return nil
        }
        switch rule {
        case .none:
            return pass
        case .cutAsCopy:
            let before = Pasteboard.changeCount
            remap(event, from: keyCode, to: layout.key(kVK_ANSI_C), addFlags: 0)
            send(.finderCut(changeCountBefore: before))
            return pass
        case .pasteMove:
            remap(event, from: keyCode, to: keyCode, addFlags: CGEventFlags.maskAlternate.rawValue)
            state.withLock { $0.cutChangeCount = nil }
            send(.finderPasteMove)
            return pass
        case .pasteAsFile: return take(.finderPasteAsFile)
        case .returnOpens:
            remap(event, from: keyCode, to: Int64(kVK_DownArrow), addFlags: CGEventFlags.maskCommand.rawValue)
            return pass
        case .f2Renames:
            remap(event, from: keyCode, to: Int64(kVK_Return), addFlags: 0)
            return pass
        case .reopenClosed: return take(.finderReopen)
        case .newTextFile: return take(.finderNewFile)
        // Held back until Toolchest has the window's folder; Toolchest posts ⌘W itself right after.
        case .noteClose: return take(.finderClose)
        }
    }

    private static var hyperKeyIsDown: Bool { CGEventSource.keyState(.hidSystemState, key: CGKeyCode(HyperState.f18KeyCode)) }

    /// The release of the Hyper key is lost when a password field takes the keyboard while it is held, and
    /// then ⌃⌥⇧⌘ would stay down for everything typed after it. The keyboard itself knows better, as long as
    /// it saw the press too; without that, ten seconds with no other key count as let go. Returns whether
    /// the modifiers were released.
    @discardableResult
    private func releaseHyperIfLost(now: TimeInterval) -> Bool {
        let (held, confirmed) = state.withLock { ($0.hyper.heldFor(now: now), $0.hyper.confirmed) }
        // A quick chord is let go before its last key gets here, so the first second is never in doubt.
        guard let held, confirmed ? held > 1 && !Self.hyperKeyIsDown : held > 10 else { return false }
        guard state.withLock({ $0.hyper.reset() }) else { return false }
        Synth.postHyperModifiers(down: false)
        return true
    }

    /// For the check that runs only while the Hyper key is held. Returns whether it still is.
    @MainActor
    func hyperStillHeld() -> Bool {
        releaseHyperIfLost(now: ProcessInfo.processInfo.systemUptime)
        return state.withLock { $0.hyper.isDown }
    }

    /// What the Hyper key makes of a key: true to pass the event on, false to keep it back, nil when it
    /// has nothing to do with it.
    private func hyperVerdict(_ event: CGEvent, keyCode: Int, isDown: Bool, now: TimeInterval, escapeOnTap: Bool) -> Bool? {
        if keyCode != HyperState.f18KeyCode, releaseHyperIfLost(now: now) {
            event.flags.subtract(Synth.hyperFlags)
            return nil
        }
        let output = state.withLock { s in
            isDown ? s.hyper.keyDown(keyCode: keyCode, now: now) : s.hyper.keyUp(keyCode: keyCode, now: now, escapeOnTap: escapeOnTap)
        }
        switch output {
        case .pressModifiers:
            Synth.postHyperModifiers(down: true)
            if Self.hyperKeyIsDown { state.withLock { $0.hyper.confirm() } }
            send(.hyperHeld)
            return false
        case .swallow:
            return false
        case .releaseModifiers(let sendEscape):
            Synth.postHyperModifiers(down: false)
            if sendEscape { Synth.postKey(Int64(kVK_Escape), flags: []) }
            return false
        case .addModifiers:
            event.flags.formUnion(Synth.hyperFlags)
            return true
        case .pass:
            return nil
        }
    }

    /// Whether `point` is by a top corner of the window under it, where the window buttons are. Asks only
    /// the window server, so an ordinary click never waits for the app it lands in.
    private static func isByWindowButtons(_ point: CGPoint) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        for window in windows {
            guard let raw = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: raw), frame.contains(point) else { continue }
            // Toolchest's own windows, its floating cards too, may only be asked on the main thread.
            if window[kCGWindowOwnerPID as String] as? pid_t == getpid() { return false }
            guard window[kCGWindowLayer as String] as? Int == 0 else { continue }
            return point.y - frame.minY < 64 && (point.x - frame.minX < 140 || frame.maxX - point.x < 140)
        }
        return false
    }

    /// The green button under `point`, if any. A hit test from the tap thread often answers with the
    /// window itself rather than the button, so the window's own button is checked by frame too.
    private static func greenButton(at point: CGPoint) -> AXElement? {
        guard isByWindowButtons(point), let hit = AXElement.systemWide().hitTest(point) else { return nil }
        if hit.subrole == "AXFullScreenButton" { return hit }
        guard let window = hit.window, let button = window.element("AXFullScreenButton"),
              let frame = button.frame, frame.insetBy(dx: -2, dy: -2).contains(point) else { return nil }
        return button
    }

    private func remap(_ event: CGEvent, from original: Int64, to code: Int64, addFlags: UInt64) {
        state.withLock { $0.remapped[original] = (code, addFlags) }
        event.setIntegerValueField(.keyboardEventKeycode, value: code)
        event.flags = CGEventFlags(rawValue: event.flags.rawValue | addFlags)
    }

    private func handleMouse(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let (config, frontPID) = state.withLock { ($0.config, $0.frontPID) }
        let location = event.location
        if config.hyper { state.withLock { $0.hyper.noteOtherInput() } }

        switch type {
        case .leftMouseDown:
            if config.greenFill, let button = Self.greenButton(at: location), let window = button.window {
                state.withLock { $0.swallowLeftUp = true }
                send(.greenButton(window, fullScreen: event.flags.contains(.maskAlternate)))
                return nil
            }
            // ⌘, ⌥ and ⌃ give a Dock click other meanings.
            if config.dockClick, KeyRules.Mods(event.flags).isEmpty { send(.dockLeftDown(location, frontPID: frontPID)) }
            return pass
        case .leftMouseUp:
            let swallow = state.withLock { s -> Bool in
                defer { s.swallowLeftUp = false }
                return s.swallowLeftUp
            }
            if swallow { return nil }
            if config.dockClick { send(.dockLeftUp(location)) }
            if config.watchClipboard { send(.clickObserved) }
            return pass
        case .otherMouseDown:
            if config.dockMiddle && event.getIntegerValueField(.mouseEventButtonNumber) == 2 {
                send(.middleDown(location))
            }
            return pass
        case .otherMouseUp:
            if config.dockMiddle && event.getIntegerValueField(.mouseEventButtonNumber) == 2 { send(.middleUp(location)) }
            return pass
        default:
            return pass
        }
    }

    private func send(_ signal: TapSignal) {
        guard let onSignal else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { onSignal(signal) } }
    }

    @MainActor
    private func releaseHeld() {
        if state.withLock({ $0.letGo() }) { Synth.postHyperModifiers(down: false) }
    }

    /// Whether Finder's keyboard focus is in its file list rather than a text field, button or sheet.
    /// Fails closed: no answer means "leave the key alone".
    static func finderFocusInFileList(pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        let app = AXElement.application(pid, timeout: 0.08)
        guard let focused = app.element(kAXFocusedUIElementAttribute), let role = focused.role else { return false }
        if focused.subrole == "AXSearchField" { return false }
        return KeyRules.fileListRoles.contains(role)
    }
}

/// The C callback for the tap. It lives at file scope on purpose: a closure written inside a
/// main-actor method is main-actor isolated in Swift 6, and the runtime isolation check then traps
/// on the tap's own thread.
let eventTapCallback: CGEventTapCallBack = { _, type, event, info in
    guard let info else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventTap>.fromOpaque(info).takeUnretainedValue().receive(type, event)
}

extension EventTap {
    /// Entry point for the tap thread.
    nonisolated func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        handle(type, event)
    }
}

/// Posting Toolchest's own key events, tagged so the tap ignores them.
enum Synth {
    static let hyperFlags: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]

    private static func source() -> CGEventSource? {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.userData = EventTap.syntheticTag
        return source
    }

    static func postKey(_ code: Int64, flags: CGEventFlags, toPID pid: pid_t? = nil) {
        let source = source()
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: EventTap.syntheticTag)
            if let pid { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
        }
    }

    /// Presses or releases Command, Shift, Option and Control as one Hyper chord.
    static func postHyperModifiers(down: Bool) {
        let source = source()
        let keys: [(CGKeyCode, CGEventFlags)] = [
            (CGKeyCode(kVK_Command), .maskCommand), (CGKeyCode(kVK_Shift), .maskShift),
            (CGKeyCode(kVK_Option), .maskAlternate), (CGKeyCode(kVK_Control), .maskControl),
        ]
        var flags: CGEventFlags = down ? [] : hyperFlags
        for (code, flag) in (down ? keys : keys.reversed()) {
            if down { flags.insert(flag) } else { flags.remove(flag) }
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            event.type = .flagsChanged
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: EventTap.syntheticTag)
            event.post(tap: .cghidEventTap)
        }
    }
}

/// Read-only pasteboard probes. Toolchest looks at the change count and the kinds of data present,
/// never at the contents.
enum Pasteboard {
    static var changeCount: Int { NSPasteboard.general.changeCount }
    /// How many files are on it, going by their kinds alone.
    static var fileCount: Int { NSPasteboard.general.pasteboardItems?.filter { $0.types.contains(.fileURL) }.count ?? 0 }

    static func kind() -> KeyRules.PasteboardKind {
        let types = NSPasteboard.general.types ?? []
        if types.contains(.fileURL) { return .files }
        if types.contains(.png) || types.contains(.tiff) || types.contains(.string) { return .imageOrText }
        return .other
    }
}
