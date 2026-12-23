import SwiftUI

/// The first run's choice of tools. A tool switched on here works at once, and the permission it needs, if
/// it needs one, shows up right below.
struct WelcomeChoices: View {
    let controller: AppController

    var body: some View {
        VStack(spacing: 10) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<Tool.first.count / 2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<2) { column in
                            let choice = Tool.first[row * 2 + column]
                            Toggle(isOn: .snapshot(controller.settings.isOn(choice.tool)) { controller.prefs.settings.set(choice.tool, $0) }) {
                                Label(choice.title, systemImage: choice.symbol)
                            }
                            .toggleStyle(ChoiceStyle())
                        }
                    }
                }
            }
            Text("\(Tool.allCases.count - Tool.first.count) more are waiting in Settings.")
                .font(Look.font(12))
                .foregroundStyle(Look.tertiary)
        }
        .onAppear { ToolAccess.welcoming = true }
        .background(KeepOnScreen())
    }
}

/// A tile that is on or off, told by a fill and a check mark.
private struct ChoiceStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration) }

    private struct Tile: View {
        let configuration: ToggleStyle.Configuration
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 0) {
                    configuration.label
                        .labelStyle(TileLabel())
                    Spacer(minLength: 4)
                    ZStack {
                        Circle().strokeBorder(Look.hairline, lineWidth: 1.5).opacity(configuration.isOn ? 0 : 1)
                        Circle().fill(Look.accent).opacity(configuration.isOn ? 1 : 0).scaleEffect(configuration.isOn || Look.reduceMotion ? 1 : 0.4)
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Look.onAccent).opacity(configuration.isOn ? 1 : 0)
                    }
                    .frame(width: 17, height: 17)
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(shape.fill(configuration.isOn ? Look.accent.opacity(0.2) : hovering ? Look.fill : Look.surface))
                .overlay(shape.strokeBorder(configuration.isOn ? Look.accent.opacity(0.55) : Look.hairline, lineWidth: 1))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(Look.settle, value: configuration.isOn)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }

    private struct TileLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 8) {
                configuration.icon.font(.system(size: 13)).foregroundStyle(Look.secondary).frame(width: 20)
                configuration.title.font(Look.font(12, .medium)).foregroundStyle(Look.text).lineLimit(1).minimumScaleFactor(0.9)
            }
        }
    }
}

/// The welcome window grows downwards as permissions join the list. It opens high enough on the screen for
/// both of them, so the tiles stay under the pointer; on a small display it moves up when it has to.
private struct KeepOnScreen: NSViewRepresentable {
    final class Watcher: NSView {
        private var token: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard let window else { return }
            // Once the window has its first place, and before it is drawn there.
            DispatchQueue.main.async { [weak window] in if let window { Self.makeRoom(for: 176, in: window) } }
            token = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    if let window { Self.makeRoom(for: 0, in: window) }
                }
            }
        }

        private static func makeRoom(for more: CGFloat, in window: NSWindow) {
            guard let area = window.screen?.visibleFrame, window.frame.minY - more < area.minY + 8 else { return }
            var origin = window.frame.origin
            origin.y = min(area.minY + 8 + more, area.maxY - window.frame.height)
            window.setFrameOrigin(origin)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {}
}
