import AppKit
import CoreAudio
import CoreGraphics

/// Decides whether a fresh Music.app launch was a side effect rather than the user's choice.
///
/// macOS starts Music when a play/pause media key (or a headphone play command, which reaches the
/// system without any key event) arrives and no other app holds the media session. A launch the
/// user wanted comes right after a click (Dock, Finder, Launchpad) or a key press (Spotlight, a
/// terminal). So a new Music process is ended when a media key was the last thing the user did, within
/// `mediaKeyWindow` seconds, or when there was no click and no key press within `inputWindow`.
enum MusicGuardPolicy {
    static let mediaKeyWindow: TimeInterval = 1.5
    static let inputWindow: TimeInterval = 2.0

    static func shouldTerminate(sinceMediaKey: TimeInterval, sinceKeyDown: TimeInterval, sinceClick: TimeInterval) -> Bool {
        let sinceInput = min(sinceKeyDown, sinceClick)
        // Whatever came last decides: a click or a key after the media key is the user opening it.
        if sinceMediaKey < mediaKeyWindow, sinceMediaKey + 0.15 < sinceInput { return true }
        return sinceInput > inputWindow
    }
}

@MainActor
final class AudioModule: NSObject {
    private var settings = AudioSettings()
    /// Paused: nothing happens by itself. The hotkeys are off then, and the menu still works.
    private var automatic = true
    private var observers: [NSObjectProtocol] = []
    private var inputListener: AudioListener?
    private var outputListener: AudioListener?
    private var muteListener: AudioListener?
    private var indicator: NSStatusItem?
    /// The user's own mute choice, kept across default-device changes.
    private(set) var userMuted = false
    /// The microphones Toolchest muted, so it can let every one of them go again, also after a change of device.
    private var mutedByChoice: Set<String> = []
    /// The microphone muted because the user is typing.
    private var mutedByTyping: String?
    private var autoUnmute: DispatchWorkItem?
    /// Watching for a louder output for a while after waking up.
    private var capUntil = Date.distantPast
    var onChange: (() -> Void)?

    func apply(_ settings: AudioSettings, automatic: Bool) {
        let first = !self.settings.enabled || !self.settings.micMute
        self.settings = settings
        self.automatic = automatic
        removeObservers()
        guard settings.enabled else {
            restoreAfterTyping()
            removeIndicator()
            return
        }
        let center = NSWorkspace.shared.notificationCenter
        if settings.musicGuard, automatic {
            observers.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                let bundleID = app?.bundleIdentifier
                MainActor.assumeIsolated { self?.musicLaunched(bundleID: bundleID, pid: pid) }
            })
        }
        if settings.volumeCap, automatic {
            observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.capAfterWake() }
            })
        }
        if settings.micMute {
            if first { userMuted = currentInputMuted }
            inputListener = CoreAudioHAL.listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice) { [weak self] in
                MainActor.assumeIsolated { self?.defaultInputChanged() }
            }
            watchMute()
            showIndicator()
        } else {
            restoreAfterTyping()
            removeIndicator()
        }
    }

    /// Lets go of a microphone that is muted only because someone was typing. A mute the user chose stays.
    func shutdown() {
        restoreAfterTyping()
        removeObservers()
    }

    private func removeObservers() {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        for listener in [inputListener, outputListener, muteListener] { listener?.remove() }
        inputListener = nil
        outputListener = nil
        muteListener = nil
        capUntil = .distantPast
    }

    // MARK: Music stays shut

    private func musicLaunched(bundleID: String?, pid: pid_t?) {
        guard bundleID == "com.apple.Music", let pid else { return }
        let mediaKeyType = CGEventType(rawValue: 14) ?? .null // NX_SYSDEFINED: media keys
        let sinceMediaKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: mediaKeyType)
        let sinceKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        let sinceClick = [CGEventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        guard MusicGuardPolicy.shouldTerminate(sinceMediaKey: sinceMediaKey, sinceKeyDown: sinceKey, sinceClick: sinceClick),
              let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.terminate()
        // A Music that was only just launched holds no user work; make sure this instance goes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if let again = NSRunningApplication(processIdentifier: pid), !again.isTerminated,
               again.bundleIdentifier == "com.apple.Music" {
                again.forceTerminate()
            }
        }
        HUD.shared.show("music.note", "Music stays shut", detail: "A media key or your headphones opened it.")
    }

    // MARK: Mic mute

    private var currentInput: AudioDevice? {
        guard let id = CoreAudioHAL.defaultDevice(input: true) else { return nil }
        return CoreAudioHAL.devices().first { $0.id == id }
    }

    var currentInputMuted: Bool {
        guard let device = CoreAudioHAL.defaultDevice(input: true) else { return false }
        return CoreAudioHAL.isMuted(device, input: true) ?? false
    }

    func toggleMicMute() { setMicMuted(!currentInputMuted) }

    /// Mutes or unmutes on the user's word. Returns false when this microphone cannot be muted.
    @discardableResult
    func setMicMuted(_ muted: Bool) -> Bool {
        guard let device = currentInput else {
            HUD.shared.error("There is no microphone")
            return false
        }
        guard CoreAudioHAL.setMuted(device.id, input: true, muted) else {
            HUD.shared.error("\(device.name) cannot be muted", "It has no mute that macOS can set.")
            return false
        }
        userMuted = muted
        mutedByTyping = nil
        autoUnmute?.cancel()
        if muted { mutedByChoice.insert(device.uid) } else { letGo(except: device.uid) }
        HUD.shared.show(muted ? "mic.slash.fill" : "mic.fill", muted ? "Microphone muted" : "Microphone on", detail: device.name)
        updateIndicator()
        onChange?()
        return true
    }

    /// Unmutes the microphones that were muted along the way, when the default one changed while muted.
    private func letGo(except uid: String) {
        for other in mutedByChoice where other != uid {
            if let id = CoreAudioHAL.device(uid: other) { CoreAudioHAL.setMuted(id, input: true, false) }
        }
        mutedByChoice.removeAll()
    }

    private func defaultInputChanged() {
        restoreAfterTyping()
        // Carry the user's mute choice to the new device.
        if userMuted, let device = currentInput, CoreAudioHAL.isMuted(device.id, input: true) == false {
            if CoreAudioHAL.setMuted(device.id, input: true, true) {
                mutedByChoice.insert(device.uid)
            } else {
                HUD.shared.error("\(device.name) is live", "It has no mute that macOS can set.")
            }
        }
        watchMute()
        updateIndicator()
        onChange?()
    }

    private func watchMute() {
        muteListener?.remove()
        muteListener = nil
        guard let device = CoreAudioHAL.defaultDevice(input: true) else { return }
        muteListener = CoreAudioHAL.listen(device, kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeInput) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Someone else changed it, for example in System Settings. That is the user's choice too.
                if self.mutedByTyping == nil { self.userMuted = self.currentInputMuted }
                self.updateIndicator()
                self.onChange?()
            }
        }
    }

    /// Typing during a call: mute until typing stops, unless the user muted on purpose.
    func noteTyping() {
        guard settings.enabled, settings.micMute, settings.autoMuteTyping, !userMuted, let id = CoreAudioHAL.defaultDevice(input: true) else { return }
        if mutedByTyping == nil {
            guard CoreAudioHAL.isRunningSomewhere(id), let uid = CoreAudioHAL.string(id, kAudioDevicePropertyDeviceUID) else { return }
            mutedByTyping = uid
            guard CoreAudioHAL.setMuted(id, input: true, true) else { mutedByTyping = nil; return }
            updateIndicator()
        }
        autoUnmute?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restoreAfterTyping() }
        autoUnmute = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func restoreAfterTyping() {
        autoUnmute?.cancel()
        guard let uid = mutedByTyping else { return }
        if !userMuted, let id = CoreAudioHAL.device(uid: uid) { CoreAudioHAL.setMuted(id, input: true, false) }
        mutedByTyping = nil
        updateIndicator()
    }

    private func showIndicator() {
        if indicator == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.autosaveName = "info.gabrimatic.toolchest.microphone"
            item.button?.target = self
            item.button?.action = #selector(indicatorClicked)
            indicator = item
        }
        updateIndicator()
    }

    private func removeIndicator() {
        if let indicator { NSStatusBar.system.removeStatusItem(indicator) }
        indicator = nil
    }

    private func updateIndicator() {
        guard let button = indicator?.button else { return }
        let muted = currentInputMuted
        let image = NSImage(systemSymbolName: muted ? "mic.slash.fill" : "mic.fill", accessibilityDescription: muted ? "Microphone muted" : "Microphone on")
        image?.isTemplate = true
        button.image = image
        button.toolTip = muted ? "The microphone is muted. Click to turn it on." : "The microphone is on. Click to mute it."
        button.setAccessibilityLabel(muted ? "Microphone muted" : "Microphone on")
    }

    @objc private func indicatorClicked() { toggleMicMute() }

    // MARK: Device switching

    func cycle(input: Bool) {
        let devices = CoreAudioHAL.devices().filter { input ? $0.hasInput : $0.hasOutput }
        guard devices.count > 1 else {
            HUD.shared.show(input ? "mic" : "speaker.wave.2", devices.first?.name ?? (input ? "There is no microphone" : "There is no speaker"),
                            detail: devices.count == 1 ? "The only \(input ? "microphone" : "output") there is." : nil)
            return
        }
        guard let next = CoreAudioHAL.next(after: CoreAudioHAL.defaultDevice(input: input), in: devices) else { return }
        guard CoreAudioHAL.setDefaultDevice(next.id, input: input) else { return HUD.shared.error("\(next.name) could not be chosen") }
        HUD.shared.show(input && !next.hasOutput ? "mic" : next.symbol, next.name, detail: input ? "Microphone" : "Sound output")
        // The widgets and controls that name the device follow.
        onChange?()
    }

    // MARK: Volume cap

    /// Speakers and headphones come back a moment after the Mac does, some of them much later. Each one
    /// that turns up in the first seconds is looked at.
    private func capAfterWake() {
        capUntil = Date(timeIntervalSinceNow: 12)
        outputListener?.remove()
        outputListener = CoreAudioHAL.listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { self?.capVolume() } }
        }
        capVolume()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in MainActor.assumeIsolated { self?.capVolume() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.capUntil <= .now else { return }
                self.outputListener?.remove()
                self.outputListener = nil
            }
        }
    }

    private func capVolume() {
        guard settings.enabled, settings.volumeCap, Date.now < capUntil, let device = CoreAudioHAL.defaultDevice(input: false),
              let volume = CoreAudioHAL.volume(device, input: false) else { return }
        let cap = Float(min(max(settings.volumeCapLevel, 0.05), 1))
        guard volume > cap + 0.005, CoreAudioHAL.setVolume(device, input: false, cap) else { return }
        HUD.shared.show("speaker.wave.1.fill", "Volume turned down to \(Int((cap * 100).rounded()))%", detail: "It was at \(Int((volume * 100).rounded()))% when the Mac woke.")
    }
}
