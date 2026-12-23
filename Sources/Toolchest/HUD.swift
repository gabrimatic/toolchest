import AppKit
import SwiftUI

/// A borderless, non-activating, click-through panel that floats above everything on every Space.
@MainActor
func makeOverlayPanel(size: CGSize, level: NSWindow.Level = .statusBar, clickThrough: Bool = true) -> NSPanel {
    let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = level
    panel.ignoresMouseEvents = clickThrough
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    // Hide Others, or a hidden launch, must not take this off the screen.
    panel.canHide = false
    panel.animationBehavior = .none
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    return panel
}

/// The screen under the pointer, else the main screen.
@MainActor
var screenUnderMouse: NSScreen? {
    let mouse = NSEvent.mouseLocation
    return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
}

@MainActor
func announce(_ text: String) {
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                         userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}

// MARK: HUD

struct HUDContent: Equatable {
    var symbol: String
    var title: String
    var detail: String?
    var failed = false
    /// Work is under way, so the card stays until the next one takes its place.
    var busy = false
    /// The color the Color Picker found.
    var swatch: Color?
}

@MainActor
@Observable
final class HUDModel {
    var content = HUDContent(symbol: "checkmark", title: "")
    var visible = false
}

/// Fits its content and wraps it only past `maxWidth`. `.frame(maxWidth:)` is not that: it always
/// grows to the maximum when there is room, which left short messages in the middle of a wide bar.
private struct HuggingWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let width = min(proposal.width ?? maxWidth, maxWidth)
        return content.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    func hugging(maxWidth: CGFloat) -> some View {
        HuggingWidth(maxWidth: maxWidth) { self }
    }
}

/// A flat card for the app's own floating surfaces (the HUD, the hold ring, the hint pill, the result
/// panels): the palette's ground, a hairline, and a soft shadow so it separates from any desktop.
/// Glass is for what you click; these are quiet.
struct FlatCard: ViewModifier {
    let shape: AnyShape
    var lift: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .background(Look.ground, in: shape)
            .overlay(shape.stroke(SystemConditions.shared.increaseContrast ? Look.secondary : Look.hairline, lineWidth: SystemConditions.shared.increaseContrast ? 1.5 : 1))
            .shadow(color: .black.opacity(0.22), radius: lift, y: lift / 3)
    }
}

extension View {
    func flatCard<S: Shape>(in shape: S, lift: CGFloat = 14) -> some View {
        modifier(FlatCard(shape: AnyShape(shape), lift: lift))
    }
}

struct HUDView: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 12) {
            mark.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.content.title)
                    .font(Look.font(14, .medium))
                    .lineLimit(2)
                if let detail = model.content.detail {
                    Text(detail)
                        .font(Look.font(12))
                        .foregroundStyle(Look.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Look.text)
        .padding(.leading, 18)
        .padding(.trailing, 22)
        .padding(.vertical, 13)
        .hugging(maxWidth: 420)
        .flatCard(in: .rect(cornerRadius: 26, style: .continuous))
        .scaleEffect(model.visible || Look.reduceMotion ? 1 : 0.94)
        .offset(y: model.visible || Look.reduceMotion ? 0 : 10)
        .opacity(model.visible ? 1 : 0)
        .animation(Look.settle, value: model.visible)
        .animation(model.visible ? Look.settle : nil, value: model.content)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mark: some View {
        if let swatch = model.content.swatch {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(swatch)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Look.hairline, lineWidth: 1))
        } else if model.content.busy {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: model.content.symbol)
                .font(.system(size: 19))
                .foregroundStyle(model.content.failed ? Look.text : Look.accent)
                .contentTransition(.symbolEffect(.replace))
        }
    }
}

/// A short message in a flat card at the bottom of the screen under the pointer.
@MainActor
final class HUD {
    static let shared = HUD()

    private let model = HUDModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ symbol: String, _ title: String, detail: String? = nil, duration: TimeInterval = 2) {
        show(HUDContent(symbol: symbol, title: title, detail: detail), for: duration)
    }

    func error(_ title: String, _ detail: String? = nil) {
        show(HUDContent(symbol: "exclamationmark.triangle", title: title, detail: detail, failed: true), for: 3.5)
    }

    /// Stays until the next message, which says how it went.
    func busy(_ symbol: String, _ title: String) {
        show(HUDContent(symbol: symbol, title: title, busy: true), for: nil)
    }

    func color(_ color: NSColor, _ title: String, detail: String) {
        show(HUDContent(symbol: "eyedropper.full", title: title, detail: detail, swatch: Color(nsColor: color)), for: 2)
    }

    private func show(_ content: HUDContent, for duration: TimeInterval?) {
        let size = CGSize(width: 480, height: 150)
        let panel = self.panel ?? {
            let panel = makeOverlayPanel(size: size)
            panel.contentView = NSHostingView(rootView: HUDView(model: model))
            self.panel = panel
            return panel
        }()
        // A card that is up already keeps its place, so one message turns into the next.
        if !model.visible, let screen = screenUnderMouse {
            panel.setFrame(CGRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 56, width: size.width, height: size.height), display: false)
        }
        // One card turns into the next. A card that appears has its picture from the start.
        var change = Transaction()
        change.disablesAnimations = !model.visible
        withTransaction(change) { model.content = content }
        panel.orderFrontRegardless()
        model.visible = true
        announce(content.detail.map { "\(content.title). \($0)" } ?? content.title)
        hideWork?.cancel()
        guard let duration else { return }
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func hide() {
        model.visible = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.model.visible else { return }
            self.panel?.orderOut(nil)
        }
    }
}

// MARK: Hold ring

@MainActor
@Observable
final class RingModel {
    var progress: Double = 0
    var visible = false
    var completed = false
    var symbol = "power"
}

struct RingView: View {
    let model: RingModel

    var body: some View {
        ZStack {
            Circle()
                .stroke(Look.text.opacity(SystemConditions.shared.increaseContrast ? 0.4 : 0.15), lineWidth: 3)
            Circle()
                .trim(from: 0, to: model.progress)
                .stroke(Look.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: model.completed ? "checkmark" : model.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Look.text)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 26, height: 26)
        .padding(9)
        .flatCard(in: .circle, lift: 6)
        .scaleEffect(model.visible || Look.reduceMotion ? 1 : 0.7)
        .opacity(model.visible ? 1 : 0)
        .animation(Look.settle, value: model.visible)
        .padding(10)
        .accessibilityLabel("Hold to confirm")
        .accessibilityValue("\(Int(model.progress * 100)) percent")
    }
}

/// A small progress ring next to the pointer that fills while a guarded key is held.
@MainActor
final class HoldRing {
    static let shared = HoldRing()

    private let model = RingModel()
    private var panel: NSPanel?
    /// Counts showings, so the end of one never takes the next one down.
    private var showing = 0
    private static let size = CGSize(width: 64, height: 64)

    /// Below and right of the pointer; near the right or bottom edge it flips to the other side,
    /// and it never leaves the visible area of the screen.
    static func origin(pointer: CGPoint, size: CGSize, in area: CGRect?, gap: CGFloat = 8) -> CGPoint {
        var origin = CGPoint(x: pointer.x + gap, y: pointer.y - size.height - gap)
        guard let area else { return origin }
        if origin.x + size.width > area.maxX { origin.x = pointer.x - size.width - gap }
        if origin.y < area.minY { origin.y = pointer.y + gap }
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        return origin
    }

    func show(duration: TimeInterval, symbol: String) {
        let panel = self.panel ?? {
            let panel = makeOverlayPanel(size: Self.size, level: .popUpMenu)
            panel.contentView = NSHostingView(rootView: RingView(model: model))
            self.panel = panel
            return panel
        }()
        let mouse = NSEvent.mouseLocation
        let area = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame
        panel.setFrameOrigin(Self.origin(pointer: mouse, size: Self.size, in: area))
        showing += 1
        model.symbol = symbol
        model.completed = false
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { model.progress = 0 }
        panel.orderFrontRegardless()
        model.visible = true
        Haptics.play(.tick)
        withAnimation(.linear(duration: duration)) { model.progress = 1 }
    }

    func hide(completed: Bool) {
        if completed {
            model.completed = true
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { model.progress = 1 }
        }
        let ending = showing
        Task {
            if completed { try? await Task.sleep(for: .milliseconds(250)) }
            guard showing == ending else { return }
            model.visible = false
            try? await Task.sleep(for: .milliseconds(350))
            if showing == ending { panel?.orderOut(nil) }
        }
    }
}
