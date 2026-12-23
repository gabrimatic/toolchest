import AppKit
import SwiftUI

/// Shown when a tool is used before macOS allows it: the same row as in Settings, with the same words and
/// steps, and a button that runs the tool as soon as it can.
@MainActor
final class PermissionWindow: NSObject, NSWindowDelegate {
    static let shared = PermissionWindow()
    private var window: NSWindow?

    func show(_ item: AccessItem, for feature: String, then work: @escaping @MainActor () -> Void) {
        window?.close()
        let content = PermissionView(item: item, feature: feature) { [weak self] go in
            self?.window?.close()
            guard go else { return }
            // Once the window is gone and the app that was in front has the front again.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                work()
            }
        }
        let window = AppWindows.panel(title: "Permission for \(feature)", content: content)
        window.delegate = self
        self.window = window
        AppWindows.shared.present(window)
        AppWindows.clearInitialFocus(window)
        announce("\(feature) needs your permission.")
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window { window = nil }
        AppWindows.release(closing)
    }
}

/// The shared permission rows where allowing one is the thing to do: the first that is missing carries the
/// accent.
struct NeededAccess: View {
    let items: [AccessItem]
    var inset: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Rectangle().fill(Look.divider).frame(height: 1).padding(.leading, 40 + inset)
                }
                AccessRow(item: item, prominent: item.id == items.first { !$0.isAllowed }?.id)
                    .padding(.horizontal, inset)
            }
        }
        .onAppear { AccessCenter.shared.viewerAppeared() }
        .onDisappear { AccessCenter.shared.viewerDisappeared() }
    }
}

private struct PermissionView: View {
    let item: AccessItem
    let feature: String
    let close: @MainActor (Bool) -> Void

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(item.isAllowed ? "\(feature) is ready" : "\(feature) needs your permission")
                    .font(Look.font(22, .light))
                    .foregroundStyle(Look.text)
                Text(item.isAllowed ? "It works from now on." : "Allow this once and it works from now on.")
                    .font(Look.font(13))
                    .foregroundStyle(Look.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            NeededAccess(items: [item]).lookCard()
            PillButton(title: item.isAllowed ? "Continue" : "Not Now", prominent: item.isAllowed, height: 36, fullWidth: true) { close(item.isAllowed) }
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .padding(.top, 14)
        .frame(width: 460)
        .animation(Look.settle, value: item.state)
    }
}
