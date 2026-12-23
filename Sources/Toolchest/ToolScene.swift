import SwiftUI

/// Toolchest drawn in the three colours: three of its tools at work side by side. A file is cut from one
/// folder and lands in another, ⌘Q is held until its ring is full and only then the window goes, and the
/// words in a window are picked up by dragging over them.
struct ToolScene: View {
    static let duration = 7.0
    static let still = 3.2

    var body: some View {
        LoopScene(duration: Self.duration, still: Self.still) { context, size, clock in
            Self.draw(&context, size, clock)
        }
    }

    static func draw(_ context: inout GraphicsContext, _ size: CGSize, _ clock: SceneClock) {
        // Three stations of 128 by 124, spread evenly, each a little later than the one before.
        let width: CGFloat = 128, height: CGFloat = 124
        let gap = min((size.width - 3 * width) / 4, 46)
        let left = (size.width - 3 * width - 2 * gap) / 2, top = (size.height - height) / 2 + 2
        func station(_ index: Int) -> CGRect { CGRect(x: left + CGFloat(index) * (width + gap), y: top, width: width, height: height) }
        moveFile(&context, station(0), clock)
        holdToQuit(&context, station(1), clock)
        captureText(&context, station(2), clock)
    }

    private static func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }

    /// A window with its three dots and nothing in it yet.
    private static func window(_ context: inout GraphicsContext, _ rect: CGRect, _ clock: SceneClock) {
        context.fill(rect, radius: 8, clock.ground)
        context.fill(rect, radius: 8, clock.tone(0.09))
        context.line(rect, radius: 8, clock.tone(0.3))
        for dot in 0..<3 {
            context.fill(Path(ellipseIn: CGRect(x: rect.minX + 7 + CGFloat(dot) * 6, y: rect.minY + 6.5, width: 3.5, height: 3.5)), with: .color(clock.tone(0.45)))
        }
    }

    // MARK: A file, cut here and pasted there

    private static let fileSize = CGSize(width: 17, height: 21)

    private static func fileShape(at centre: CGPoint, scale: CGFloat = 1) -> Path {
        let w = fileSize.width * scale, h = fileSize.height * scale, fold = 6 * scale, r = 2.4 * scale
        let x = centre.x - w / 2, y = centre.y - h / 2
        var path = Path()
        path.move(to: CGPoint(x: x + r, y: y))
        path.addLine(to: CGPoint(x: x + w - fold, y: y))
        path.addLine(to: CGPoint(x: x + w, y: y + fold))
        path.addArc(tangent1End: CGPoint(x: x + w, y: y + h), tangent2End: CGPoint(x: x, y: y + h), radius: r)
        path.addArc(tangent1End: CGPoint(x: x, y: y + h), tangent2End: CGPoint(x: x, y: y), radius: r)
        path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + w, y: y), radius: r)
        path.closeSubpath()
        return path
    }

    private static func moveFile(_ context: inout GraphicsContext, _ box: CGRect, _ clock: SceneClock) {
        let from = CGRect(x: box.minX, y: box.minY, width: 90, height: 68), to = CGRect(x: box.maxX - 90, y: box.maxY - 66, width: 90, height: 66)
        func slot(_ window: CGRect, _ index: Int) -> CGPoint { CGPoint(x: window.minX + 20 + CGFloat(index) * 25, y: window.minY + 36) }
        let reset = clock.ramp(6.2, 6.7)
        let lift = clock.ramp(0.8, 1.2) * (1 - reset), fly = clock.ramp(1.3, 2.1), land = clock.spring(2.0, 0.45)

        window(&context, from, clock)
        for index in [0, 2] { context.fill(fileShape(at: slot(from, index)), with: .color(clock.tone(0.4))) }
        // The place it was cut from stays marked until it lands.
        if lift > 0.02 {
            context.stroke(fileShape(at: slot(from, 1), scale: 0.95), with: .color(clock.tone(0.45 * Double(lift))), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5]))
        }
        window(&context, to, clock)
        context.fill(fileShape(at: slot(to, 0)), with: .color(clock.tone(0.4)))

        let start = slot(from, 1), end = slot(to, 1)
        var at = mix(start, end, fly)
        at.y -= sin(fly * .pi) * 12 + lift * (1 - fly) * 4
        let size = 1 + 0.16 * lift * (1 - fly) + (fly >= 1 ? 0.1 * (1 - land) : 0.16 * fly * (1 - fly))
        var file = context
        file.opacity = 1 - Double(reset)
        file.fill(fileShape(at: at, scale: size), with: .color(Look.accent))
        // Before it is cut, and once the loop starts over, it is back in the first folder.
        if reset > 0 {
            var back = context
            back.opacity = Double(reset)
            back.fill(fileShape(at: start), with: .color(Look.accent))
        }
    }

    // MARK: ⌘Q, held

    private static func holdToQuit(_ context: inout GraphicsContext, _ box: CGRect, _ clock: SceneClock) {
        let hold = min(max((clock.time - 1.5) / 2.0, 0), 1), pressed = clock.ramp(1.3, 1.45) * (1 - clock.ramp(3.75, 3.95))
        let back = clock.ramp(5.3, 5.8)
        let gone = clock.ramp(3.55, 3.85) * (1 - back)

        let frame = CGRect(x: box.midX - 52, y: box.minY, width: 104, height: 72)
        var app = context
        app.opacity = 1 - Double(gone)
        let scale = 1 - 0.1 * gone
        app.translateBy(x: frame.midX, y: frame.midY)
        app.scaleBy(x: scale, y: scale)
        app.translateBy(x: -frame.midX, y: -frame.midY)
        window(&app, frame, clock)
        for (row, share) in [0.72, 0.9, 0.54].enumerated() {
            app.fill(CGRect(x: frame.minX + 10, y: frame.minY + 21 + CGFloat(row) * 11, width: (frame.width - 20) * share, height: 4), radius: 2, clock.tone(row == 0 ? 0.5 : 0.26))
        }

        // The ring that fills beside the pointer.
        let shown = clock.ramp(1.4, 1.6) * (1 - clock.ramp(4.3, 4.6))
        if shown > 0.01 {
            let centre = CGPoint(x: frame.maxX - 6, y: frame.maxY - 4), radius: CGFloat = 13
            var ring = context
            ring.opacity = Double(shown)
            ring.fill(Path(ellipseIn: CGRect(x: centre.x - 19, y: centre.y - 19, width: 38, height: 38)), with: .color(clock.ground))
            ring.stroke(Path(ellipseIn: CGRect(x: centre.x - 19, y: centre.y - 19, width: 38, height: 38)), with: .color(clock.tone(0.22)), lineWidth: 1)
            ring.stroke(Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(clock.tone(0.16)), lineWidth: 3.4)
            var arc = Path()
            arc.addArc(center: centre, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * hold), clockwise: false)
            ring.stroke(arc, with: .color(Look.accent), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
            ring.draw(Text(Image(systemName: hold >= 1 ? "checkmark" : "power")).font(.system(size: 11, weight: .semibold)).foregroundStyle(clock.text), at: centre)
        }

        for (index, letter) in ["⌘", "Q"].enumerated() {
            let cap = CGRect(x: box.midX - 33 + CGFloat(index) * 36, y: box.maxY - 32 + 2 * pressed, width: 30, height: 29)
            context.fill(CGRect(x: cap.minX, y: box.maxY - 28, width: 30, height: 28), radius: 7, clock.tone(0.26))
            context.fill(cap, radius: 7, clock.ground)
            context.fill(cap, radius: 7, clock.tone(0.12 + 0.14 * Double(pressed)))
            context.line(cap, radius: 7, clock.tone(0.34))
            context.draw(Text(letter).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundStyle(clock.text), at: CGPoint(x: cap.midX, y: cap.midY))
        }
    }

    // MARK: Words, picked up by dragging over them

    private static func captureText(_ context: inout GraphicsContext, _ box: CGRect, _ clock: SceneClock) {
        let page = CGRect(x: box.minX, y: box.minY, width: 122, height: 84)
        let reset = clock.ramp(6.1, 6.5)
        let drag = clock.ramp(1.9, 2.8), kept = 1 - clock.ramp(4.6, 4.9)
        window(&context, page, clock)
        // A picture with words in it.
        let picture = CGRect(x: page.minX + 10, y: page.minY + 19, width: 34, height: 54)
        context.fill(picture, radius: 4, clock.tone(0.14))
        var hill = Path()
        hill.move(to: CGPoint(x: picture.minX + 3, y: picture.maxY - 6))
        hill.addLine(to: CGPoint(x: picture.minX + 14, y: picture.midY + 4))
        hill.addLine(to: CGPoint(x: picture.minX + 20, y: picture.midY + 13))
        hill.addLine(to: CGPoint(x: picture.minX + 25, y: picture.midY + 7))
        hill.addLine(to: CGPoint(x: picture.maxX - 3, y: picture.maxY - 6))
        hill.closeSubpath()
        context.fill(hill, with: .color(clock.tone(0.34)))
        context.fill(Path(ellipseIn: CGRect(x: picture.maxX - 14, y: picture.minY + 8, width: 7, height: 7)), with: .color(clock.tone(0.34)))

        let words = CGRect(x: page.minX + 52, y: page.minY + 22, width: 60, height: 48)
        for (row, share) in [0.9, 0.62, 1.0, 0.74].enumerated() {
            context.fill(CGRect(x: words.minX, y: words.minY + CGFloat(row) * 12.5, width: words.width * share, height: 4.5), radius: 2.2, clock.tone(0.46))
        }
        let from = CGPoint(x: words.minX - 6, y: words.minY - 7), to = CGPoint(x: words.maxX + 5, y: words.maxY + 2)
        let corner = mix(from, to, drag)
        if drag > 0.01, kept > 0.01 {
            let area = CGRect(x: from.x, y: from.y, width: corner.x - from.x, height: corner.y - from.y)
            var selection = context
            selection.opacity = Double(kept)
            selection.fill(area, radius: 3, Look.accent.opacity(0.2))
            selection.line(area, radius: 3, Look.accent, width: 1.8)
        }

        // The words, on their way to be pasted.
        let rise = clock.spring(2.95) * (1 - reset)
        if rise > 0.01 {
            let card = CGRect(x: box.maxX - 84, y: box.maxY - 32, width: 84, height: 32)
            var note = context
            note.opacity = Double(min(rise, 1))
            note.translateBy(x: 0, y: 12 * (1 - rise))
            note.fill(card, radius: 16, clock.ground)
            note.fill(card, radius: 16, clock.tone(0.08))
            note.line(card, radius: 16, clock.tone(0.26))
            note.draw(Text(Image(systemName: "doc.on.clipboard")).font(.system(size: 12, weight: .medium)).foregroundStyle(Look.accent), at: CGPoint(x: card.minX + 18, y: card.midY))
            for (row, share) in [1.0, 0.62].enumerated() {
                note.fill(CGRect(x: card.minX + 32, y: card.midY - 6.5 + CGFloat(row) * 8.5, width: 38 * share, height: 4), radius: 2, clock.tone(0.55))
            }
        }

        let rest = CGPoint(x: box.maxX - 8, y: box.midY - 22)
        var at = mix(rest, from, clock.ramp(1.1, 1.75))
        at = mix(at, to, drag)
        at = mix(at, rest, clock.ramp(5.0, 5.7))
        context.pointer(at: at, scale: 0.92, clock: clock)
    }
}
