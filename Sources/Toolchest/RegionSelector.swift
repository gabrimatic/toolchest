import AppKit
import SwiftUI

@MainActor
@Observable
final class SelectorModel {
    var title = "Capture Text"
    var symbol = "text.viewfinder"
    var sizeText: String?
    /// The selection on the screen the pointer is on, in that view's top-left coordinates.
    var selection: CGRect = .zero
    var activeScreen: Int = 0
}

/// Draws the selection border over one screen's selector.
struct SelectorBorderLayer: View {
    let model: SelectorModel
    let screenIndex: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            if model.activeScreen == screenIndex && model.selection.width > 0 {
                SelectionBorder(rect: model.selection, highContrast: SystemConditions.shared.increaseContrast)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

struct SelectorHint: View {
    let model: SelectorModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: model.symbol).font(.system(size: 15))
            Text(model.title).font(Look.font(13, .medium))
            Text(model.sizeText ?? "Drag over it, or press esc to stop")
                .font(Look.font(12))
                .monospacedDigit()
                .foregroundStyle(Look.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .foregroundStyle(Look.text)
        .flatCard(in: .capsule, lift: 8)
        .padding(12)
        .accessibilityElement(children: .combine)
    }
}

/// The view that draws the dimmed screen with a clear selection and tracks the drag.
final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    var onDrag: ((CGRect) -> Void)?
    private var start: CGPoint?
    private var selection: CGRect = .zero

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Cursor areas follow the active app, which this never is, so the cursor is set by hand.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }

    override func draw(_ dirtyRect: NSRect) {
        // Darker under Increase Contrast; the border itself is drawn by SelectorBorderLayer.
        let dim = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.5 : 0.32
        Look.inkNS.withAlphaComponent(dim).setFill()
        bounds.fill()
        guard selection.width > 0, selection.height > 0 else { return }
        NSColor.clear.setFill()
        selection.fill(using: .copy)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        NSCursor.crosshair.set()
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                           width: abs(point.x - start.x), height: abs(point.y - start.y)).integral.intersection(bounds)
        onDrag?(selection)
        needsDisplay = true
    }

    /// A click that selects nothing changes nothing: only a drag, or Esc, ends it.
    override func mouseUp(with event: NSEvent) {
        start = nil
        guard selection.width >= 4, selection.height >= 4 else {
            selection = .zero
            onDrag?(.zero)
            needsDisplay = true
            return
        }
        onFinish?(selection)
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) }
    }
}

/// A panel that takes the keyboard without bringing the app forward.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Full-screen region selection across every display. Returns the region in global display
/// coordinates (top-left origin), the space ScreenCaptureKit's `captureImage(in:)` takes.
@MainActor
final class RegionSelector {
    private var panels: [NSPanel] = []
    private var continuation: CheckedContinuation<CGRect?, Never>?
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private let model = SelectorModel()

    var isSelecting: Bool { continuation != nil }

    func select(title: String, symbol: String) async -> CGRect? {
        if isSelecting { return nil }
        model.title = title
        model.symbol = symbol
        model.sizeText = nil
        model.selection = .zero
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            present()
        }
    }

    func cancel() { finish(nil) }

    private func present() {
        let primaryHeight = Geometry.primaryHeight
        for screen in NSScreen.screens {
            let panel = KeyPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.canHide = false
            panel.isReleasedWhenClosed = false
            panel.acceptsMouseMovedEvents = true
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.setAccessibilityElement(true)
            view.setAccessibilityLabel("\(model.title). Drag over a part of the screen, or press escape to stop.")
            view.setAccessibilityRole(.group)
            let screenFrame = screen.frame
            let index = panels.count
            let viewHeight = screen.frame.height
            let hint = NSHostingView(rootView: SelectorHint(model: model))
            view.onDrag = { [weak self, weak hint] rect in
                self?.model.sizeText = rect.isEmpty ? nil : "\(Int(rect.width)) × \(Int(rect.height))"
                self?.model.activeScreen = index
                self?.model.selection = CGRect(x: rect.minX, y: viewHeight - rect.maxY, width: rect.width, height: rect.height)
                // The hint gets out of the way of what is being read.
                if let hint { hint.alphaValue = rect.intersects(hint.frame) ? 0 : 1 }
            }
            view.onFinish = { [weak self] rect in
                self?.finish(rect.map {
                    Geometry.axRect(fromCocoa: $0.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY), primaryHeight: primaryHeight)
                })
            }
            panel.contentView = view
            let border = NSHostingView(rootView: SelectorBorderLayer(model: model, screenIndex: index))
            border.frame = view.bounds
            border.autoresizingMask = [.width, .height]
            view.addSubview(border)
            hint.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(hint)
            NSLayoutConstraint.activate([
                hint.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                hint.topAnchor.constraint(equalTo: view.topAnchor, constant: max(screen.safeAreaInsets.top, 24) + 12),
            ])
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        let mouse = NSEvent.mouseLocation
        let keyPanel = panels.first { $0.frame.contains(mouse) } ?? panels.first
        // Ordered front once more as the key panel: a panel that is only made key gets no keys.
        keyPanel?.makeKeyAndOrderFront(nil)
        keyPanel?.makeFirstResponder(keyPanel?.contentView)
        NSCursor.crosshair.set()

        // The dimmed panels fit the displays as they are now. When those change, or the Mac locks, it is over.
        let stop: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.cancel() } }
        for (center, name) in [(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidResignActiveNotification)] {
            tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: stop)))
        }
    }

    private func finish(_ rect: CGRect?) {
        guard let continuation else { return }
        self.continuation = nil
        for (center, token) in tokens { center.removeObserver(token) }
        tokens.removeAll()
        if rect != nil { Haptics.play(.tick) }
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        continuation.resume(returning: rect)
    }
}
