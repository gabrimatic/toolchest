import AppKit
import SwiftUI
import Translation

struct ScannedCode: Identifiable, Equatable, Sendable {
    let id = UUID()
    let payload: String
    let symbology: String

    /// Only web links get an Open button; anything else can be copied but not opened.
    var openableURL: URL? {
        guard let url = URL(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else { return nil }
        return url
    }
}

@MainActor
@Observable
final class ResultModel {
    enum Kind { case translation, codes, summary }
    enum Phase: Equatable { case working, done, failed(String) }

    var kind = Kind.translation
    var phase = Phase.working
    var original = ""
    var translated = ""
    var sourceName = ""
    var targetName = ""
    var codes: [ScannedCode] = []
    var configuration: TranslationSession.Configuration?
    var onClose: () -> Void = {}

    /// Nothing of the last result shows up in the next one.
    func reset(_ kind: Kind) {
        self.kind = kind
        phase = .working
        original = ""
        translated = ""
        sourceName = ""
        targetName = ""
        codes = []
        configuration = nil
    }

    /// "German → English", or plain "Translation" when there is no pair to show.
    var translationTitle: String {
        sourceName.isEmpty || sourceName == targetName ? "Translation" : "\(sourceName) → \(targetName)"
    }
}

/// A round close button for the app's floating panels.
struct CloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(hovering ? Look.text : Look.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(hovering ? Look.hairline : Look.fill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Close")
    }
}

/// A Copy button that says it did.
struct CopyButton: View {
    let title: String
    let text: String
    var prominent = false
    @State private var copied = false

    var body: some View {
        PillButton(title: copied ? "Copied" : title, prominent: prominent, height: 28) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            announce("Copied")
            withAnimation(Look.settle) { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(Look.settle) { copied = false }
            }
        }
    }
}

struct ResultView: View {
    @Bindable var model: ResultModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            switch model.kind {
            case .translation, .summary: text
            case .codes: codes
            }
        }
        .padding(20)
        .frame(width: 460, alignment: .topLeading)
        .flatCard(in: .rect(cornerRadius: 22, style: .continuous))
        .padding(24)
        .font(Look.font(13))
        .foregroundStyle(Look.text)
        .tint(Look.accent)
        .translationTask(model.configuration) { session in
            await runDownloadedTranslation(session)
        }
        .onExitCommand { model.onClose() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: model.kind == .translation ? "translate" : model.kind == .summary ? "text.append" : "qrcode.viewfinder")
                .font(.system(size: 16))
                .accessibilityHidden(true)
            Text(title).font(Look.font(15, .medium)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            CloseButton { model.onClose() }
        }
    }

    private var title: String {
        switch model.kind {
        case .translation: model.translationTitle
        case .codes: model.codes.count == 1 ? model.codes[0].symbology : "\(model.codes.count) codes"
        case .summary: "Summary"
        }
    }

    private var isSummary: Bool { model.kind == .summary }

    /// A small caption over a block of text. Both blocks of a summary carry one, so the exact
    /// text is never mistaken for the model's answer.
    private func caption(_ text: String) -> some View {
        Text(text).font(Look.font(11, .medium)).foregroundStyle(Look.secondary)
    }

    @ViewBuilder private var text: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isSummary { caption("Exact text") }
            FittingScroll(maxHeight: 96, long: model.original.count > 280 || model.original.filter(\.isNewline).count > 5) {
                Text(model.original)
                    // A summary's source is the thing to check against, so it reads at full strength;
                    // a translation's source is context for the result below.
                    .font(Look.font(13))
                    .foregroundStyle(isSummary ? Look.text : Look.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        Rectangle().fill(Look.divider).frame(height: 1)
        if isSummary { caption("Written by Apple Intelligence. It can be wrong, so check it against the text above.") }
        switch model.phase {
        case .working:
            // The summary streams in while the model writes it.
            if !model.translated.isEmpty { resultText }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(isSummary ? "Summarizing on this Mac…" : "Translating on this Mac…").foregroundStyle(Look.secondary)
            }
            .frame(height: 28)
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Look.secondary)
            HStack { Spacer(); CopyButton(title: "Copy Exact Text", text: model.original) }
        case .done:
            resultText
            HStack(spacing: 8) {
                Spacer()
                if isSummary {
                    // Two equal choices: neither is the default.
                    CopyButton(title: "Copy Exact Text", text: model.original)
                    CopyButton(title: "Copy Summary", text: model.translated)
                } else {
                    CopyButton(title: "Copy", text: model.translated, prominent: true)
                        .keyboardShortcut("c", modifiers: .command)
                }
            }
        }
    }

    private var resultText: some View {
        FittingScroll(maxHeight: 240, long: model.translated.count > 600 || model.translated.filter(\.isNewline).count > 11) {
            Text(model.translated)
                .font(Look.font(15))
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var codes: some View {
        FittingScroll(maxHeight: 420, long: model.codes.count > 3) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.codes) { code in
                    VStack(alignment: .leading, spacing: 10) {
                        if model.codes.count > 1 { caption(code.symbology) }
                        Text(code.payload)
                            .font(code.openableURL == nil ? Look.font(13) : .system(size: 13, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 8) {
                            Spacer()
                            CopyButton(title: "Copy", text: code.payload, prominent: code.openableURL == nil && model.codes.count == 1)
                            if let url = code.openableURL {
                                PillButton(title: "Open \(url.host ?? "Link")", prominent: model.codes.count == 1, height: 28) {
                                    NSWorkspace.shared.open(url)
                                    model.onClose()
                                }
                                .accessibilityHint("Opens \(url.absoluteString) in your browser")
                            }
                        }
                    }
                    .padding(14)
                    .lookCard()
                }
            }
        }
    }

    /// Used when the language pair still has to be downloaded: the system shows its download sheet.
    private func runDownloadedTranslation(_ session: TranslationSession) async {
        // The session is handed to this task by SwiftUI and used only here, one call at a time.
        nonisolated(unsafe) let session = session
        do {
            try await session.prepareTranslation()
            let response = try await session.translate(model.original)
            model.translated = response.targetText
            model.phase = .done
        } catch {
            model.phase = .failed("The languages were not downloaded, so there is no translation. Try again to download them.")
        }
    }
}

/// Shows short text as is and scrolls only long text, so short results don't sit in an empty box.
struct FittingScroll<Content: View>: View {
    let maxHeight: CGFloat
    var long = false
    @ViewBuilder let content: Content

    var body: some View {
        if long {
            ScrollView { content }.frame(height: maxHeight)
        } else {
            content.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A panel of the app that floats over the work in progress and takes the keyboard without taking the
/// front: when it goes, the keyboard is back where it was. It is as large as its content and follows it
/// with its top edge still, and it fades in and out.
@MainActor
final class CardPanel {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }

        /// ⌘C copies the text the user selected, if any, before it can fire a Copy button. Toolchest
        /// has no Edit menu while only this panel is open, so nothing else would deliver it.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
                let before = NSPasteboard.general.changeCount
                let actions: [String: Selector] = ["c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:))]
                if let key = event.charactersIgnoringModifiers, let action = actions[key], let responder = firstResponder,
                   // With nothing selected, copy does nothing and the pasteboard stays as it was.
                   NSApp.sendAction(action, to: responder, from: self), key != "c" || NSPasteboard.general.changeCount != before {
                    return true
                }
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    private var panel: Panel?
    private let content: () -> AnyView
    weak var delegate: NSWindowDelegate?

    init<Content: View>(@ViewBuilder content: @escaping () -> Content) { self.content = { AnyView(content()) } }

    var isVisible: Bool { panel?.isVisible ?? false }
    var hasSheet: Bool { panel?.attachedSheet != nil }

    func show() {
        let panel = self.panel ?? make()
        self.panel = panel
        let size = fitting(panel)
        if let area = screenUnderMouse?.visibleFrame {
            panel.setFrame(CGRect(x: area.midX - size.width / 2, y: min(area.midY + area.height * 0.3, area.maxY - 20) - size.height,
                                  width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        AppWindows.clearInitialFocus(panel)
        fade(to: 1)
    }

    /// Follows the content, keeping the top edge where it is.
    private func fit() {
        guard let panel, panel.isVisible else { return }
        let size = fitting(panel)
        guard abs(size.height - panel.frame.height) > 0.5 || abs(size.width - panel.frame.width) > 0.5 else { return }
        var frame = CGRect(x: panel.frame.minX, y: panel.frame.maxY - size.height, width: size.width, height: size.height)
        if let area = panel.screen?.visibleFrame { frame.origin.y = max(frame.minY, area.minY) }
        panel.setFrame(frame, display: true)
    }

    private func fitting(_ panel: NSPanel) -> CGSize {
        // The hosting view has no size until it lays out once.
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? .zero
        return size.width < 100 || size.height < 60 ? CGSize(width: 508, height: 300) : size
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        panel.delegate = nil
        panel.ignoresMouseEvents = true
        // Quick, because the keyboard goes back to the app in front only when the panel is gone.
        fade(to: 0, panel)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            panel.orderOut(nil)
            panel.contentView = nil
        }
    }

    private func fade(to alpha: CGFloat, _ closing: NSPanel? = nil) {
        guard let panel = closing ?? panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = closing == nil ? 0.18 : 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = alpha
        }
    }

    private func make() -> Panel {
        let panel = Panel(contentRect: CGRect(x: 0, y: 0, width: 508, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.canHide = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = true
        panel.delegate = delegate
        let host = NSHostingView(rootView: content())
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        return panel
    }

    /// Call when what is shown changed.
    func contentChanged() { DispatchQueue.main.async { [weak self] in self?.fit() } }
}

/// The panel for translations, summaries and codes. It closes on Esc, on its close button, and when the
/// user goes on working somewhere else.
@MainActor
final class ResultPanel: NSObject, NSWindowDelegate {
    let model = ResultModel()
    /// Told when the panel closes, however it was closed.
    var onClosed: (() -> Void)?
    private lazy var card = CardPanel { [model] in ResultView(model: model) }
    private var showing = 0

    func show() {
        model.onClose = { [weak self] in self?.close() }
        card.delegate = self
        card.show()
        showing += 1
        follow(showing)
    }

    /// Keeps the panel as large as what is in it, for as long as this one is up.
    private func follow(_ current: Int) {
        withObservationTracking {
            _ = (model.phase, model.translated, model.original, model.codes, model.sourceName)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.showing == current, self.card.isVisible else { return }
                self.card.contentChanged()
                self.follow(current)
            }
        }
    }

    func close() {
        guard card.isVisible else { return }
        card.close()
        model.configuration = nil
        onClosed?()
    }

    func windowDidResignKey(_ notification: Notification) {
        // The system's language download prompt takes focus; closing then would cancel the download.
        if model.configuration != nil && model.phase == .working { return }
        if card.hasSheet { return }
        close()
    }
}
