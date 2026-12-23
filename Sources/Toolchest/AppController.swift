import AppKit
import Carbon.HIToolbox
import SwiftUI
import WidgetKit

/// Owns the modules, applies settings to them, and routes hotkeys and tap signals.
@MainActor
@Observable
final class AppController {
    let prefs: Prefs
    @ObservationIgnored let keepAwake = KeepAwake()
    @ObservationIgnored let cleaning = CleaningMode()
    @ObservationIgnored let windows = WindowsModule()
    @ObservationIgnored let keyboard = KeyboardModule()
    @ObservationIgnored let screen = ScreenModule()
    @ObservationIgnored let audio = AudioModule()
    @ObservationIgnored let finder = FinderModule()
    @ObservationIgnored let clipboard = ClipboardGuard()
    @ObservationIgnored private let keyboardWatcher = KeyboardWatcher()
    @ObservationIgnored private let hyperGuard = HyperGuard()
    @ObservationIgnored private var hyperCheck: Timer?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private let log = AppFacts.log("app")

    /// Hotkeys macOS refused because another app holds them.
    private(set) var refusedHotkeys: Set<String> = []
    /// Bumped on Keep Awake and mic changes so menus and settings refresh.
    private(set) var stateToken = 0
    /// Called after every state change, for the menu bar icon.
    @ObservationIgnored var onStateChange: (() -> Void)?

    var settings: Settings { prefs.settings }

    /// The running controller, for App Intents (they run in Toolchest's process).
    static private(set) weak var current: AppController?

    /// What the active Focus asks for (see ToolchestFocusFilter). Kept across launches.
    private(set) var focus = FocusOverrides.load()
    /// Remembered across a restart, so the end of the Focus still lets go of the microphone.
    @ObservationIgnored private var focusMutedMic: Bool {
        get { UserDefaults.standard.bool(forKey: "focus.mutedMic") }
        set { UserDefaults.standard.set(newValue, forKey: "focus.mutedMic") }
    }
    @ObservationIgnored private var focusStartedKeepAwake = false
    @ObservationIgnored let widgetIPC = IPCServer(portName: WidgetIPC.portName, secretURL: WidgetIPC.secretURL)
    @ObservationIgnored private var widgetReload: DispatchWorkItem?
    private enum Absence { case locked, otherUser }
    /// Why this user is not at the Mac. Caps Lock is an ordinary key until all of it is over.
    @ObservationIgnored private var absences: Set<Absence> = []
    /// Caps Lock may be mapped. True at first, in case an earlier run ended without giving it back.
    @ObservationIgnored private var mapped = true
    @ObservationIgnored private var applied: (audio: AudioSettings, paused: Bool)?

    init(prefs: Prefs = Prefs()) {
        self.prefs = prefs
    }

    func start() {
        Self.current = self
        widgetIPC.onRequest = { [weak self] data in self?.handleWidget(data) ?? IPCServer.rejection }
        widgetIPC.start()
        EventTap.shared.onSignal = { [weak self] signal in self?.handle(signal) }
        keepAwake.onChange = { [weak self] in self?.stateChanged() }
        audio.onChange = { [weak self] in self?.stateChanged() }
        keyboardWatcher.onKeyboardAdded = { [weak self] in
            guard let self, self.hyperRuns else { return }
            HyperMapping.apply()
        }
        prefs.onChange = { [weak self] _ in self?.apply() }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            EventTap.shared.setFrontmost(bundleID: app?.bundleIdentifier, pid: app?.processIdentifier ?? 0)
        }
        observe(workspace, NSWorkspace.didLaunchApplicationNotification) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == Automation.finder { self?.finder.finderRelaunched() }
        }
        observe(workspace, NSWorkspace.willSleepNotification) { [weak self] _ in self?.left() }
        observe(workspace, NSWorkspace.didWakeNotification) { [weak self] _ in
            self?.keepAwake.expireIfDue()
            EventTap.shared.freshen()
            // Keyboards come back as new HID services after sleep.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self?.hyperRuns == true { HyperMapping.apply() } }
        }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { [weak self] _ in self?.left(); self?.setAway(.otherUser, true) }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] _ in self?.setAway(.otherUser, false) }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { [weak self] _ in self?.left(); self?.setAway(.locked, true) }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { [weak self] _ in self?.setAway(.locked, false) }
        observe(distributed, Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)) { _ in EventTap.shared.setLayout(.current) }
        EventTap.shared.setLayout(.current)

        let front = NSWorkspace.shared.frontmostApplication
        EventTap.shared.setFrontmost(bundleID: front?.bundleIdentifier, pid: front?.processIdentifier ?? 0)

        // A Focus that was on when Toolchest quit still is.
        if focus == FocusOverrides() { apply() } else { applyFocus(focus) }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ block: @escaping @MainActor (Notification) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { note in
            nonisolated(unsafe) let note = note
            MainActor.assumeIsolated { block(note) }
        }
        observers.append((center, token))
    }

    /// Nobody is at the Mac any more.
    private func left() {
        if settings.clipboardClearActive { clipboard.clearSeenNow() }
        cleaning.stop()
        windows.cancelHold()
    }

    private func setAway(_ why: Absence, _ now: Bool) {
        let before = absences
        if now { absences.insert(why) } else { absences.remove(why) }
        guard before.isEmpty != absences.isEmpty else { return }
        if absences.isEmpty { EventTap.shared.freshen() }
        apply()
    }

    func shutdown() {
        cleaning.stop()
        keepAwake.stop(notify: false)
        audio.shutdown()
        EventTap.shared.update(TapConfig())
        HyperMapping.revert()
        hyperGuard.stop()
        finder.shutdown()
        widgetIPC.stop()
        HotkeyCenter.shared.unregisterAll()
        // They ask once more, find nobody, and say so instead of showing what was true a while ago.
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }

    // MARK: Applying settings

    private var hyperRuns: Bool { settings.hyperActive && absences.isEmpty && EventTap.shared.isRunning }

    /// The permissions that tools which are on still wait for.
    var waitingFor: [AccessItem] { Module.allCases.flatMap { ToolAccess.missing(in: $0, settings) }.reduce(into: []) { list, item in
        if !list.contains(where: { $0.id == item.id }) { list.append(item) }
    } }

    func apply() {
        let s = settings, running = !s.general.paused
        Haptics.enabled = s.general.haptics
        ToolAccess.want(s.needs())
        windows.apply(s.windows)
        keyboard.settings = s.keyboard
        screen.settings = s.screen
        // A slider in one page must not restart the tools of another.
        if applied?.audio != s.audio || applied?.paused != !running {
            applied = (s.audio, !running)
            audio.apply(s.audio, automatic: running)
        }
        finder.apply(s.finder, keys: running)
        clipboard.age = s.utilities.clipboardAge
        if s.clipboardClearActive { clipboard.start() } else { clipboard.stop() }
        if !s.isOn(.keepAwake), keepAwake.isActive { keepAwake.stop() }

        var config = TapConfig()
        if running {
            if s.finder.enabled {
                config.finder = .init(cutPaste: s.finder.cutPaste, returnOpens: s.finder.returnOpens, reopen: s.finder.reopenClosed,
                                      newFile: s.finder.newTextFile, pasteAsFile: s.finder.pasteAsFile)
            }
            config.quitGuard = s.isOn(.quitGuard) || focus.quitGuard
            config.closeGuardApps = s.isOn(.quitGuard) ? Set(s.windows.closeGuardBundleIDs) : []
            config.hyper = s.hyperActive
            config.hyperEscapeOnTap = s.keyboard.hyperEscOnTap
            config.dockClick = s.isOn(.dockClick)
            config.dockMiddle = s.isOn(.dockMiddleQuit)
            config.greenFill = s.isOn(.greenFill)
            config.watchClipboard = s.clipboardClearActive
            config.watchTyping = s.autoMuteActive
        }
        // Without full access the tools wait, and their pages say so.
        if !EventTap.shared.update(ToolAccess.isAllowed(.accessibility) ? config : TapConfig()) { log.error("no event tap") }
        if !config.quitGuard, !config.dockMiddle { windows.cancelHold() }

        // Caps Lock only becomes F18 while the tap is there to turn F18 into Hyper. The helper that gives
        // it back after a crash is there first.
        if hyperRuns {
            hyperGuard.start()
            HyperMapping.turnOffCapitals()
            if !HyperMapping.apply() { log.error("Hyper mapping not applied") }
            keyboardWatcher.start()
            mapped = true
        } else if mapped {
            HyperMapping.revert()
            hyperGuard.stop()
            keyboardWatcher.stop()
            mapped = false
        }
        applyHotkeys()
        stateChanged()
    }

    /// Something widgets or controls show changed: refresh menus now and widgets shortly.
    func stateChanged() {
        stateToken += 1
        onStateChange?()
        widgetReload?.cancel()
        let work = DispatchWorkItem {
            WidgetCenter.shared.reloadAllTimelines()
            ControlCenter.shared.reloadAllControls()
        }
        widgetReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    // MARK: Focus

    /// Puts what a Focus asks for in place, and takes back only what it changed when it ends.
    func applyFocus(_ overrides: FocusOverrides) {
        focus = overrides
        overrides.save()
        if overrides.muteMicrophone, !audio.currentInputMuted {
            focusMutedMic = audio.setMicMuted(true)
        } else if !overrides.muteMicrophone, focusMutedMic {
            if audio.currentInputMuted { audio.setMicMuted(false) }
            focusMutedMic = false
        }
        if overrides.keepAwake, settings.isOn(.keepAwake), !keepAwake.isActive {
            focusStartedKeepAwake = keepAwake.start(for: nil)
        } else if !overrides.keepAwake, focusStartedKeepAwake {
            keepAwake.stop()
            focusStartedKeepAwake = false
        }
        apply()
    }

    // MARK: Widgets and controls

    func widgetState(error: String? = nil) -> WidgetIPC.State {
        let s = settings
        var state = WidgetIPC.State()
        state.keepAwakeAvailable = s.isOn(.keepAwake)
        state.keepAwakeOn = keepAwake.isActive
        state.keepAwakeUntil = keepAwake.until
        state.micAvailable = s.isOn(.micMute)
        state.micMuted = audio.currentInputMuted
        let devices = CoreAudioHAL.devices()
        if let output = CoreAudioHAL.defaultDevice(input: false), let device = devices.first(where: { $0.id == output }) {
            state.outputName = device.name
            state.outputSymbol = device.symbol
        }
        if let input = CoreAudioHAL.defaultDevice(input: true) {
            state.inputName = devices.first { $0.id == input }?.name
        }
        state.cleaningAvailable = s.isOn(.cleaning)
        state.hyperAvailable = true
        state.hyperOn = s.isOn(.hyper)
        state.error = error
        return state
    }

    /// Commands from widgets and controls. The module switches still apply.
    func performWidget(_ command: WidgetIPC.Command, minutes: Int?) -> String? {
        let s = settings
        func off(_ tool: Tool) -> String { "Switch on \(tool.title) in Toolchest first." }
        switch command {
        case .state:
            return nil
        case .keepAwakeOn:
            guard s.isOn(.keepAwake) else { return off(.keepAwake) }
            return keepAwake.start(for: minutes.map { Double($0) * 60 }) ? nil : "macOS did not let Toolchest keep the Mac awake."
        case .keepAwakeOff:
            keepAwake.stop()
        case .micMute, .micUnmute:
            guard s.isOn(.micMute) else { return off(.micMute) }
            return audio.setMicMuted(command == .micMute) ? nil : "This microphone cannot be muted."
        case .nextOutput:
            guard s.isOn(.deviceSwitch) else { return off(.deviceSwitch) }
            audio.cycle(input: false)
        case .cleaning:
            guard s.isOn(.cleaning) else { return off(.cleaning) }
            // Let the control's click finish before the input gate closes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.cleaning.start() }
        case .hyperOn:
            prefs.settings.set(.hyper, true)
        case .hyperOff:
            prefs.settings.set(.hyper, false)
        }
        return nil
    }

    private func handleWidget(_ data: Data) -> Data {
        guard let request = try? JSONDecoder().decode(WidgetIPC.Request.self, from: data) else { return IPCServer.rejection }
        let error = performWidget(request.command, minutes: request.minutes)
        if request.command != .state { stateChanged() }
        return (try? JSONEncoder().encode(widgetState(error: error))) ?? IPCServer.rejection
    }

    // MARK: Hotkeys

    func applyHotkeys() {
        // A field in Settings is listening. The hotkeys come back when it is done.
        guard HotkeyListener.shared.name == nil else { return }
        HotkeyCenter.shared.apply(settings.general.paused ? [] : hotkeyBindings(settings))
        let refused = Set(HotkeyCenter.shared.failed)
        if refused != refusedHotkeys { refusedHotkeys = refused }
    }

    private func hotkeyBindings(_ s: Settings) -> [(name: String, combo: KeyCombo, action: @MainActor () -> Void)] {
        var list: [(name: String, combo: KeyCombo, action: @MainActor () -> Void)] = []
        for action in HotkeyAction.allCases where s.isOn(action.tool) {
            guard let combo = s.hotkeys[action.rawValue] else { continue }
            list.append((action.title, combo, { [weak self] in self?.run(action) }))
        }
        if s.keyboard.enabled {
            for app in s.keyboard.appHotkeys {
                guard let combo = app.combo else { continue }
                let bundleID = app.bundleID
                list.append(("Open \(app.name)", combo, { [weak self] in self?.keyboard.toggleApp(bundleID) }))
            }
        }
        return list
    }

    /// Does what a hotkey or a menu item stands for.
    func run(_ action: HotkeyAction) {
        switch action {
        case .isolate: windows.isolate()
        case .captureText: screen.captureText()
        case .translate: screen.captureAndTranslate()
        case .summarize: screen.captureAndSummarize()
        case .scanCode: screen.scanRegion()
        case .pickColor: screen.pickColor()
        case .micMute: audio.toggleMicMute()
        case .cycleOutput: audio.cycle(input: false)
        case .cycleInput: audio.cycle(input: true)
        case .keepAwake: toggleKeepAwake()
        case .cleaning: cleaning.start()
        case .darkMode: SystemToggles.toggleDarkMode()
        case .clearNotifications: NotificationsAX.clearAll()
        case .openNotification: NotificationsAX.openTop()
        case .mailLink: Links.copyMailLink()
        case .noteLink: Links.copyNoteLink()
        case .dropdownFinder: keyboard.dropdown(Automation.finder)
        case .dropdownTerminal: keyboard.dropdown(KeyboardModule.terminalBundleID)
        }
    }

    /// Every hotkey Toolchest has assigned, for conflict checks in the recorder.
    func assignedHotkeys(excluding name: String) -> [(KeyCombo, String)] {
        var list: [(KeyCombo, String)] = []
        for action in HotkeyAction.allCases where action.title != name && settings.isOn(action.tool) {
            if let combo = settings.hotkeys[action.rawValue] { list.append((combo, action.title)) }
        }
        for app in settings.keyboard.appHotkeys where "Open \(app.name)" != name {
            if let combo = app.combo { list.append((combo, "Open \(app.name)")) }
        }
        return list
    }

    func toggleKeepAwake() {
        if keepAwake.isActive {
            keepAwake.stop()
            HUD.shared.show("cup.and.saucer", "Keep Awake is off", detail: "The Mac sleeps as usual.")
        } else {
            startKeepAwake(for: nil)
        }
    }

    func startKeepAwake(for seconds: TimeInterval?) {
        guard keepAwake.start(for: seconds) else { return HUD.shared.error("The Mac could not be kept awake", "macOS did not allow it.") }
        HUD.shared.show("cup.and.heat.waves.fill", "Keep Awake is on", detail: keepAwake.until.map { "Until \($0.formatted(date: .omitted, time: .shortened))." } ?? "Until you turn it off.")
    }

    // MARK: Signals from the event tap

    func handle(_ signal: TapSignal) {
        switch signal {
        case .guardKey(let key, let down, let pid): windows.guardKey(key, down: down, pid: pid)
        case .guardCancelled: windows.cancelHold()
        case .hyperHeld: watchHyper()
        case .finderCut(let before): finder.cut(changeCountBefore: before)
        case .finderPasteMove: finder.pasteMoved()
        case .finderPasteAsFile: finder.pasteAsFile()
        case .finderReopen: finder.reopen()
        case .finderNewFile: finder.newTextFile()
        case .finderClose: finder.close()
        case .dockLeftDown(let point, let pid): windows.dockLeftDown(point, frontPID: pid)
        case .dockLeftUp(let point): windows.dockLeftUp(point)
        case .middleDown(let point): windows.middleDown(point)
        case .middleUp(let point): windows.middleUp(point)
        case .greenButton(let window, let fullScreen): windows.greenButton(window, fullScreen: fullScreen)
        case .copyObserved, .clickObserved: clipboard.noteCopyCandidate()
        case .pasteObserved: clipboard.notePaste()
        case .typing: audio.noteTyping()
        case .cleaningEscDown, .cleaningEscUp, .cleaningExit: cleaning.handle(signal)
        case .cleaningSettled: EventTap.shared.settle()
        case .tapLost: tapLost()
        }
    }

    /// While the Hyper key is down, looks twice a second whether it still is. Its release never arrives
    /// when a password field takes the keyboard in between.
    private func watchHyper() {
        hyperCheck?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if !EventTap.shared.hyperStillHeld() { self?.hyperCheck?.invalidate() } }
        }
        RunLoop.main.add(timer, forMode: .common)
        hyperCheck = timer
    }

    /// macOS took the tap away. Everything it did goes back to normal now, and it gets one more chance once
    /// whatever slowed it down has passed.
    private func tapLost() {
        cleaning.handle(.tapLost)
        windows.cancelHold()
        EventTap.shared.update(TapConfig())
        HyperMapping.revert()
        hyperCheck?.invalidate()
        AccessCenter.shared.refresh()
        log.notice("event tap taken down, trying again in 20 s")
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.apply() }
    }
}

/// What a Focus filter asks Toolchest to do while that Focus is on.
struct FocusOverrides: Codable, Equatable, Sendable {
    var muteMicrophone = false
    var quitGuard = false
    var keepAwake = false

    static let storageKey = "focus.v1"

    static func load(_ defaults: UserDefaults = .standard) -> FocusOverrides {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(FocusOverrides.self, from: $0) } ?? FocusOverrides()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}
