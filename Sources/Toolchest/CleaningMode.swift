import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
@Observable
final class CleaningModel {
    var remaining = Int(CleaningGate.maximumDuration)
    var escProgress: Double = 0
    var visible = false
}

struct CleaningView: View {
    let model: CleaningModel

    /// The one place true black is used: the screen is blacked out so smudges show. The words and
    /// the ring are ice on it, the exit ring is the one accent element.
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 20) {
                ZStack {
                    Circle().stroke(Look.ice.opacity(0.18), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: model.escProgress)
                        .stroke(Look.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("esc").font(Look.font(20))
                }
                .frame(width: 84, height: 84)
                VStack(spacing: 6) {
                    Text("Go ahead and wipe").font(Look.font(26, .light))
                    Text("Keyboard, trackpad and mouse do nothing now.")
                        .font(Look.font(14))
                        .foregroundStyle(Look.ice.opacity(0.7))
                }
                Text("Hold esc for 2 seconds to leave. It ends by itself in \(timeText).")
                    .font(Look.font(13))
                    .monospacedDigit()
                    .foregroundStyle(Look.ice.opacity(0.7))
            }
            .foregroundStyle(Look.ice)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Cleaning Mode. Keyboard, trackpad and mouse do nothing now. Hold escape for 2 seconds to leave. It ends by itself in \(model.remaining) seconds.")
        }
        .environment(\.colorScheme, .dark)
        .opacity(model.visible ? 1 : 0)
        .animation(.easeInOut(duration: Look.reduceMotion ? 0.12 : 0.3), value: model.visible)
    }

    private var timeText: String { String(format: "%d:%02d", model.remaining / 60, model.remaining % 60) }
}

/// A black screen that swallows keyboard and pointer input so the Mac can be wiped clean.
///
/// It can never lock the user out:
/// 1. Holding Esc for 2 seconds exits (checked by the tap and by a timer).
/// 2. A 60-second deadline exits through a main-queue timer.
/// 3. The tap's gate itself passes every event after the deadline, even if the main thread stalls.
/// 4. The overlay ignores the mouse, so even a stuck overlay cannot block clicks once input passes.
/// 5. When the app crashes or is killed, macOS drops the tap and the overlay with it.
/// 6. When macOS takes the tap away, cleaning ends at once: a black screen over keys that work would type
///    into whatever is under it.
/// 7. It ends when the Mac sleeps, the screen locks or another user takes over.
/// 8. It does not start without the tap, or while a password field has the keyboard, which no tap can hold.
@MainActor
final class CleaningMode {
    private let model = CleaningModel()
    private var windows: [NSWindow] = []
    private var deadlineTimer: DispatchSourceTimer?
    private var secondTimer: Timer?
    private var escTimer: Timer?
    private var startedAt: Date?
    private var screenObserver: NSObjectProtocol?
    private(set) var isActive = false

    func start() {
        guard !isActive else { return }
        ToolAccess.use(.accessibility, for: "Cleaning Mode") { [self] in
            guard !isActive else { return }
            guard !IsSecureEventInputEnabled() else {
                return HUD.shared.error("Cleaning Mode has to wait", "A password field has the keyboard. Close it and try again.")
            }
            isActive = true
            model.remaining = Int(CleaningGate.maximumDuration)
            model.escProgress = 0
            coverScreens()
            // A display plugged in or out mid-clean gets covered too.
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isActive else { return }
                    self.coverScreens()
                }
            }
            model.visible = true
            Task { await holdInput() }
        }
    }

    /// Takes the keyboard once the hotkey that started this is let go, or the app in front would think its
    /// modifiers are still down.
    private func holdInput() async {
        for _ in 0..<40 where !CGEventSource.flagsState(.hidSystemState).isDisjoint(with: Synth.hyperFlags) {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard isActive, startedAt == nil else { return }
        // Only swallow input once the overlay is really up.
        guard windows.allSatisfy(\.isVisible), EventTap.shared.beginCleaning(duration: CleaningGate.maximumDuration) else {
            stop()
            HUD.shared.error("Cleaning Mode could not start", "macOS did not hand over the keyboard. Check Permissions in Toolchest’s settings.")
            return
        }
        NSCursor.hide()
        startedAt = Date()

        let deadline = DispatchSource.makeTimerSource(queue: .main)
        deadline.schedule(deadline: .now() + CleaningGate.maximumDuration)
        deadline.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.stop() } }
        deadline.resume()
        deadlineTimer = deadline

        let seconds = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickSecond() }
        }
        RunLoop.main.add(seconds, forMode: .common)
        secondTimer = seconds
        announce("Cleaning Mode is on. Hold escape for 2 seconds to leave.")
    }

    /// One black window per screen, rebuilt when the screen set changes.
    private func coverScreens() {
        let old = windows
        windows = NSScreen.screens.map { screen in
            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.canHide = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.contentView = NSHostingView(rootView: CleaningView(model: model))
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
        for window in old { window.orderOut(nil) }
    }

    func handle(_ signal: TapSignal) {
        guard isActive else { return }
        switch signal {
        case .cleaningEscDown:
            escTimer?.invalidate()
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tickEsc() }
            }
            RunLoop.main.add(timer, forMode: .common)
            escTimer = timer
        case .cleaningEscUp:
            escTimer?.invalidate()
            escTimer = nil
            withAnimation(.easeOut(duration: 0.2)) { model.escProgress = 0 }
        case .cleaningExit, .tapLost:
            stop()
        default:
            break
        }
    }

    private func tickEsc() {
        model.escProgress = EventTap.shared.cleaningEscProgress()
        if EventTap.shared.cleaningTick() { stop() }
    }

    private func tickSecond() {
        guard let startedAt else { return }
        model.remaining = max(0, Int((CleaningGate.maximumDuration - Date().timeIntervalSince(startedAt)).rounded(.up)))
        if EventTap.shared.cleaningTick() { stop() }
    }

    /// Gives everything back at once. Only the black screen takes a moment to fade.
    func stop() {
        guard isActive else { return }
        isActive = false
        EventTap.shared.endCleaning()
        deadlineTimer?.cancel()
        deadlineTimer = nil
        for timer in [secondTimer, escTimer] { timer?.invalidate() }
        secondTimer = nil
        escTimer = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if startedAt != nil { NSCursor.unhide() }
        startedAt = nil
        model.visible = false
        let leaving = windows
        windows = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { for window in leaving { window.orderOut(nil) } }
        Haptics.play(.commit)
        announce("Cleaning Mode is off")
    }
}
