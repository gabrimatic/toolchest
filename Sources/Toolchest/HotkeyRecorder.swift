import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The one hotkey field that is listening. Toolchest's own hotkeys rest meanwhile, so pressing one records
/// it instead of running it, and they come back however the recording ends.
@MainActor @Observable
final class HotkeyListener {
    static let shared = HotkeyListener()

    private(set) var name: String?
    /// The modifiers held so far.
    private(set) var held: NSEvent.ModifierFlags = []
    private(set) var problem: String?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var ended: (() -> Void)?

    func start(_ name: String, ended: @escaping () -> Void, record: @escaping @MainActor (KeyCombo?) -> Void) {
        stop()
        self.name = name
        self.ended = ended
        held = []
        problem = nil
        HotkeyCenter.shared.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown]) { event in
            MainActor.assumeIsolated { HotkeyListener.shared.take(event, record) } ? nil : event
        }
        // A field that listens while the user is somewhere else would leave every hotkey dead.
        let stop: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { HotkeyListener.shared.stop() } }
        tokens = [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main, using: stop)
        }
    }

    /// True when the event was for the field.
    private func take(_ event: NSEvent, _ record: @MainActor (KeyCombo?) -> Void) -> Bool {
        if event.type == .leftMouseDown {
            // A click anywhere ends it. On the field itself the button would start it again at once.
            DispatchQueue.main.async { HotkeyListener.shared.stop() }
            return true
        }
        let flags = event.modifierFlags.intersection(KeyCombo.relevantModifiers)
        guard event.type == .keyDown else { held = flags; return true }
        if flags.isEmpty, event.keyCode == UInt16(kVK_Escape) { stop(); return true }
        if flags.isEmpty, event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
            record(nil)
            stop()
            return true
        }
        let combo = KeyCombo(keyCode: event.keyCode, modifiers: flags)
        guard combo.isValidHotkey else {
            problem = "Add ⌘, ⌥ or ⌃, so typing still works."
            return true
        }
        record(combo)
        Haptics.play(.recorded)
        stop()
        return true
    }

    func stop() {
        guard name != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
        name = nil
        held = []
        problem = nil
        ended?()
        ended = nil
    }
}

/// A hotkey, and the way to change it: click, then press the keys. Esc keeps the old one, Delete clears
/// it. What already uses the same keys is said under the field.
struct HotkeyRecorder: View {
    let name: String
    let combo: KeyCombo?
    let controller: AppController
    let record: @MainActor (KeyCombo?) -> Void
    private var listener = HotkeyListener.shared
    @State private var hovering = false

    init(name: String, combo: KeyCombo?, controller: AppController, record: @escaping @MainActor (KeyCombo?) -> Void) {
        self.name = name
        self.combo = combo
        self.controller = controller
        self.record = record
    }

    private var recording: Bool { listener.name == name }

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Button(action: toggle) {
                Text(label)
                    .font(combo == nil || recording ? Look.font(12) : .system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(recording || combo != nil ? Look.text : Look.secondary)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 96, minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering && !recording ? Look.hairline : Look.fill))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(recording ? Look.accent : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .accessibilityLabel(recording ? "Listening for the hotkey for \(name). Press the keys, or escape to stop." : "Hotkey for \(name): \(combo?.spoken ?? "none")")
            .accessibilityHint("Press to record a new one")
            ForEach(notes, id: \.self) { note in
                Text(note)
                    .font(Look.font(11))
                    .foregroundStyle(Look.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(Look.settle, value: recording)
        .onDisappear { if recording { listener.stop() } }
    }

    private var label: String {
        guard recording else { return combo?.display ?? "Record…" }
        let modifiers = KeyCombo(keyCode: 0, modifiers: listener.held).display.dropLast()
        return modifiers.isEmpty ? "Press the keys" : "\(modifiers)…"
    }

    private var notes: [String] {
        if recording { return [listener.problem ?? "Esc keeps it, Delete clears it."] }
        guard let combo else { return [] }
        if controller.refusedHotkeys.contains(name) { return ["Another app has these keys."] }
        return ShortcutConflicts.conflicts(for: combo, system: ShortcutConflicts.currentSystemShortcuts(), toolchest: controller.assignedHotkeys(excluding: name))
    }

    private func toggle() {
        if recording { return listener.stop() }
        listener.start(name, ended: { controller.applyHotkeys() }, record: record)
    }
}
