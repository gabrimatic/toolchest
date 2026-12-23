import AppKit
import NaturalLanguage
import ScreenCaptureKit
import Translation
import Vision

/// Reads text off a picture, on this Mac.
enum TextReader {
    /// Every line as it stands, column by column, in the order Vision reads the page.
    static func lines(in image: CGImage) async -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        let found = (try? await request.perform(on: image)) ?? []
        return found.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// The same words as whole paragraphs: Vision sees from the page which lines belong together, and
    /// plain rules mend what is left.
    static func paragraphs(in image: CGImage) async -> String {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        request.textRecognitionOptions.useLanguageCorrection = true
        let text = ((try? await request.perform(on: image)) ?? []).map(\.document.text.transcript).joined(separator: "\n\n")
        let read = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? await lines(in: image) : text
        return TextReflow.reflow(read)
    }
}

/// Capture Text, Capture and Translate, code scanning and the color picker.
@MainActor
final class ScreenModule {
    var settings = ScreenSettings()
    private let selector = RegionSelector()
    private let results = ResultPanel()
    /// The user is dragging, or about to. Set before the work starts, so a second press cannot slip in.
    private var choosing = false
    /// The capture under way. A new one, or closing the panel, ends it.
    private var work: Task<Void, Never>?
    /// The system color sampler, held until it answers (a sampler that is released early cancels).
    private var sampler: NSColorSampler?

    // MARK: Capture

    /// Lets the user drag over a part of the screen and hands it on. The same hotkey again calls it off.
    private func capture(_ title: String, symbol: String, _ then: @escaping @MainActor (CGImage) async -> Void) {
        if choosing { return selector.cancel() }
        ToolAccess.use(.screenRecording, for: title) { [self] in
            guard !choosing else { return }
            choosing = true
            start { [self] in
                let area = await selector.select(title: title, symbol: symbol)
                choosing = false
                guard let rect = area else { return }
                // Let the window server take the selection overlay off screen before capturing.
                try? await Task.sleep(for: .milliseconds(120))
                let explaining = explainWait()
                defer { explaining.cancel() }
                do {
                    let image = try await SCScreenshotManager.captureImage(in: rect)
                    explaining.cancel()
                    if !Task.isCancelled { await then(image) }
                } catch {
                    guard !Task.isCancelled else { return }
                    let refused = (error as? SCStreamError)?.code == .userDeclined
                    HUD.shared.error("The screen could not be read", refused ? "macOS did not allow it. Permissions in Toolchest’s settings has the switch." : error.localizedDescription)
                }
            }
        }
    }

    /// About once a month macOS asks whether an app may go on reading the screen, and until that is answered
    /// a capture simply waits. So the user hears why nothing happens.
    private func explainWait() -> Task<Void, Never> {
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !SystemPrompt.windows.isEmpty else { return }
            HUD.shared.show("hand.raised", "macOS has a question first", detail: "Choose Allow where it asks about Toolchest, and this goes on.", duration: 7)
        }
    }

    private func start(_ job: @escaping @MainActor () async -> Void) {
        work?.cancel()
        results.close()
        work = Task { await job() }
    }

    private func present(_ kind: ResultModel.Kind, _ fill: (ResultModel) -> Void) -> ResultModel {
        results.onClosed = { [weak self] in self?.work?.cancel() }
        results.model.reset(kind)
        fill(results.model)
        results.show()
        return results.model
    }

    private func nothingFound() { HUD.shared.show("text.magnifyingglass", "There is no text there") }

    // MARK: Capture Text

    func captureText() {
        capture("Capture Text", symbol: "text.viewfinder") { [self] image in
            let text = settings.cleanUpText ? await TextReader.paragraphs(in: image) : await TextReader.lines(in: image)
            guard !Task.isCancelled else { return }
            guard !text.isEmpty else { return nothingFound() }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let lines = text.split(separator: "\n")
            HUD.shared.show("doc.on.clipboard.fill", lines.count == 1 ? "Text copied" : "\(lines.count) lines copied",
                            detail: String(lines[0].prefix(60)) + (lines.count > 1 || lines[0].count > 60 ? "…" : ""))
        }
    }

    // MARK: Summarize

    func captureAndSummarize() {
        capture("Capture and Summarize", symbol: "text.append") { [self] image in
            async let exact = TextReader.lines(in: image)
            async let whole = TextReader.paragraphs(in: image)
            let (original, input) = await (exact, whole)
            guard !Task.isCancelled else { return }
            guard !original.isEmpty else { return nothingFound() }
            let model = present(.summary) { $0.original = original }
            do {
                let summary = try await Intelligence.summarize(input) { if !Task.isCancelled { model.translated = $0 } }
                guard !Task.isCancelled else { return }
                model.translated = summary
                model.phase = .done
            } catch {
                if !Task.isCancelled { model.phase = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: Translate

    func captureAndTranslate() {
        capture("Capture and Translate", symbol: "translate") { [self] image in
            let text = await TextReader.paragraphs(in: image)
            guard !Task.isCancelled else { return }
            guard !text.isEmpty else { return nothingFound() }
            await translate(text)
        }
    }

    private func translate(_ text: String) async {
        let model = present(.translation) { $0.original = text }
        let route: TextTranslator.Route
        do {
            route = try await TextTranslator.route(for: text, into: settings.translateTarget)
        } catch TextTranslator.Failure.sameLanguage(let name) {
            model.phase = .failed("This is \(name) already. Settings > Screen has the language to translate into.")
            return
        } catch {
            model.phase = .failed(error.localizedDescription)
            return
        }
        guard !Task.isCancelled else { return }
        model.sourceName = route.sourceName
        model.targetName = route.targetName

        switch route.status {
        case .installed:
            do {
                let translated = try await TextTranslator.translate(text, along: route)
                guard !Task.isCancelled else { return }
                model.translated = translated
                model.phase = .done
            } catch {
                if !Task.isCancelled { model.phase = .failed("The translation did not work: \(error.localizedDescription)") }
            }
        case .supported:
            // Not downloaded yet: the SwiftUI translation task shows the system's download prompt.
            model.configuration = TranslationSession.Configuration(source: route.source, target: route.target)
        default:
            model.phase = .failed(TextTranslator.Failure.unsupported(route.sourceName, route.targetName).localizedDescription)
        }
    }

    nonisolated static func name(of language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? language.minimalIdentifier
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    // MARK: Codes

    func scanRegion() {
        capture("Scan Code", symbol: "qrcode.viewfinder") { [self] image in await showCodes(in: image) }
    }

    func scanClipboard() {
        guard let image = NSImage(pasteboard: NSPasteboard.general),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            HUD.shared.show("photo", "There is no picture on the clipboard")
            return
        }
        start { [self] in await showCodes(in: cgImage) }
    }

    private func showCodes(in image: CGImage) async {
        let codes = await Self.detectCodes(in: image)
        guard !Task.isCancelled else { return }
        guard !codes.isEmpty else { return HUD.shared.show("qrcode", "There is no code there") }
        _ = present(.codes) {
            $0.codes = codes
            $0.phase = .done
        }
    }

    nonisolated static func detectCodes(in image: CGImage) async -> [ScannedCode] {
        let request = DetectBarcodesRequest()
        guard let observations = try? await request.perform(on: image) else { return [] }
        var seen = Set<String>()
        return observations.compactMap { observation in
            guard let payload = observation.payloadString, !payload.isEmpty, seen.insert(payload).inserted else { return nil }
            return ScannedCode(payload: payload, symbology: symbologyName(observation.symbology))
        }
    }

    nonisolated static func symbologyName(_ symbology: BarcodeSymbology) -> String {
        switch symbology {
        case .qr, .microQR: "QR code"
        case .aztec: "Aztec code"
        case .dataMatrix: "Data Matrix"
        case .pdf417, .microPDF417: "PDF417"
        case .ean13, .ean8, .upce: "Product barcode"
        default: "Barcode"
        }
    }

    // MARK: Color picker

    func pickColor() {
        guard sampler == nil else { return }
        let format = settings.colorFormat
        let sampler = NSColorSampler()
        self.sampler = sampler
        sampler.show { color in
            MainActor.assumeIsolated { self.sampler = nil }
            guard let color, let rgb = color.usingColorSpace(.sRGB) else { return }
            let value = ColorFormats.format(.init(r: rgb.redComponent, g: rgb.greenComponent, b: rgb.blueComponent), as: format)
            MainActor.assumeIsolated {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
                HUD.shared.color(rgb, value, detail: "Copied")
            }
        }
    }
}

/// On-device translation with Apple's Translation framework, shared by the result panel and
/// Shortcuts. The panel can also offer a pair that still has to be downloaded; Shortcuts can't.
enum TextTranslator {
    enum Failure: Error, LocalizedError {
        case unknownLanguage, sameLanguage(String), notDownloaded(String, String), unsupported(String, String)
        var errorDescription: String? {
            switch self {
            case .unknownLanguage: "It is not clear which language this is. A longer piece of text helps."
            case .sameLanguage(let name): "The text is \(name) already."
            case .notDownloaded(let a, let b): "Download \(a) and \(b) in System Settings > General > Language & Region > Translation Languages."
            case .unsupported(let a, let b): "macOS cannot translate \(a) into \(b)."
            }
        }
    }

    struct Route {
        let source: Locale.Language, target: Locale.Language
        let status: LanguageAvailability.Status
        var sourceName: String { ScreenModule.name(of: source) }
        var targetName: String { ScreenModule.name(of: target) }
    }

    /// The text's language, the wanted one (the system language when `code` is empty) and whether
    /// macOS can translate between them. Throws when the language is unknown or already the target.
    static func route(for text: String, into code: String?) async throws -> Route {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let detected = recognizer.dominantLanguage else { throw Failure.unknownLanguage }
        let source = Locale.Language(identifier: detected.rawValue)
        let target = (code?.isEmpty ?? true) ? Locale.current.language : Locale.Language(identifier: code ?? "")
        if source.languageCode == target.languageCode { throw Failure.sameLanguage(ScreenModule.name(of: target)) }
        return Route(source: source, target: target, status: await LanguageAvailability().status(from: source, to: target))
    }

    /// Translates along a route whose pair is installed.
    static func translate(_ text: String, along route: Route) async throws -> String {
        try await TranslationSession(installedSource: route.source, target: route.target).translate(text).targetText
    }

    /// Headless translation for Shortcuts: only pairs that are already downloaded.
    static func translate(_ text: String, into code: String?) async throws -> String {
        let route = try await route(for: text, into: code)
        switch route.status {
        case .installed: return try await translate(text, along: route)
        case .supported: throw Failure.notDownloaded(route.sourceName, route.targetName)
        default: throw Failure.unsupported(route.sourceName, route.targetName)
        }
    }
}
