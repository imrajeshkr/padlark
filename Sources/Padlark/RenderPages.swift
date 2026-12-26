import AppKit
import PadCore

/// Padlark's real views for the pages, on the same screen as in `ScenePieces`.
struct PagePieces {
    let running, drop, download, downloads, notes, meetings, devices, colors, stats: NSImage
    /// Closed notches with a word for each.
    let signs: [(caption: String, picture: NSImage)]
}

/// `--render-pages folder`: a set of portrait pages, one idea each, and all of them
/// in one PDF.
extension Scene {
    private static let page = CGSize(width: 1200, height: 1350), side: CGFloat = 60
    /// Where the pictures go, under the title and its line.
    private static let room = CGRect(x: 60, y: 286, width: 1080, height: 1004)

    func writePages(_ more: PagePieces, to folder: URL) {
        let half = Self.room.height / 2 - 16
        let top = CGRect(x: Self.room.minX, y: Self.room.minY, width: Self.room.width, height: half)
        let bottom = CGRect(x: Self.room.minX, y: Self.room.maxY - half, width: Self.room.width, height: half)
        /// A closed notch above, and open below.
        func opening(_ closed: NSImage, _ open: NSImage) {
            let first = CGRect(x: top.minX, y: top.minY, width: top.width, height: 290)
            card(first, 4, closed)
            card(CGRect(x: top.minX, y: first.maxY + 32, width: top.width, height: Self.room.maxY - first.maxY - 32), 2.45, open)
        }
        func pair(_ first: NSImage, _ second: NSImage) {
            card(top, 2.45, first)
            card(bottom, 2.45, second)
        }
        let pages: [(name: String, title: String, line: String, draw: () -> Void)] = [
            ("01-cover", "Padlark", "Control your Mac from the trackpad and the notch", {
                laptop(top: 262, middle: 600, screenWidth: 944, deck: 388, label: 28)
            }),
            ("02-trackpad", "Slide an edge, tap a button", "Hold left Command and the trackpad is a control pad.", { padCard(pieces.slide) }),
            ("03-draw-a-shape", "Draw a shape", "Teach it one, and it runs the action you choose.", { padCard(pieces.shape) }),
            ("04-music", "Music at the notch", "A small sign while it plays. Point at it to open the player.", { opening(pieces.closed, pieces.player) }),
            ("05-timer", "Set a timer", "Drag the ruler or tap a preset, then watch it run.", { pair(pieces.timer, more.running) }),
            ("06-shelf", "Keep files at hand", "Drop them on the notch now, drag them out later.", {
                pair(more.drop, pieces.shelf)
                carried(at: CGPoint(x: top.midX + 330, y: top.minY + 290))
            }),
            ("07-downloads", "See your downloads", "How far along they are. Off until you turn it on.", { opening(more.download, more.downloads) }),
            ("08-notes-and-terminal", "Notes and a terminal", "Write something down, or run a command.", {
                card(top, 2.45, more.notes)
                // Wider than the page: its beginning is what matters.
                card(bottom, 2.45, pieces.terminal, shift: 240)
            }),
            ("09-meetings-and-devices", "Next meeting, connected devices", "Join with a click, check batteries. Off until you turn it on.", { pair(more.meetings, more.devices) }),
            ("10-signs", "Small signs, right on time", "Beside the notch, only when there is something to say.", { signs(more.signs) }),
            ("11-colors-and-stats", "Pick colors, check stats", "Any color on the screen, and how busy your Mac is.", { pair(more.colors, more.stats) }),
            ("12-open-source", "Free and open source", "macOS, Apple silicon. Build it with Xcode.", { ending() }),
        ]

        var sheets: [Data] = []
        for page in pages {
            let whole = CGRect(origin: .zero, size: Self.page)
            func draw() {
                gradient(NSBezierPath(rect: whole), 0.97, 0.86)
                text(page.title, 70, .bold, 0.1, at: CGPoint(x: Self.side - 3, y: 72))
                text(page.line, 37, .medium, 0.32, at: CGPoint(x: Self.side, y: 170))
                page.draw()
            }
            let image = Self.bitmap(whole.size, 1, draw)
            try? image?.representation(using: .png, properties: [:])?.write(to: folder.appending(path: page.name + ".png"))
            // Twice as sharp in the PDF, where a reader may zoom in.
            Self.bitmap(whole.size, 2, draw)?.representation(using: .jpeg, properties: [.compressionFactor: 0.92]).map { sheets.append($0) }
        }
        var box = CGRect(origin: .zero, size: Self.page)
        guard let file = CGContext(folder.appending(path: "padlark-linkedin.pdf") as CFURL, mediaBox: &box,
                                   [kCGPDFContextTitle: "Padlark"] as CFDictionary) else { return }
        for sheet in sheets {
            guard let source = CGDataProvider(data: sheet as CFData),
                  let image = CGImage(jpegDataProviderSource: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { continue }
            file.beginPDFPage(nil)
            file.draw(image, in: box)
            file.endPDFPage()
        }
        file.closePDF()
    }

    /// A piece of the screen in a rounded frame.
    private func framed(_ rect: CGRect, radius: CGFloat = 34, _ inside: () -> Void) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        (shadow.shadowColor, shadow.shadowBlurRadius, shadow.shadowOffset) = (NSColor(white: 0, alpha: 0.25), 24, NSSize(width: 0, height: -8))
        shadow.set()
        NSColor(white: 0.03, alpha: 1).setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        inside()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The middle of the screen's top edge, with a panel hanging from it.
    private func card(_ rect: CGRect, _ scale: CGFloat, _ panel: NSImage, shift: CGFloat = 0, radius: CGFloat = 34) {
        framed(rect, radius: radius) {
            show(CGRect(x: rect.midX + shift - Self.screen.width * scale / 2, y: rect.minY + 16,
                        width: Self.screen.width * scale, height: Self.screen.height * scale), scale, panel)
        }
    }

    /// The lower part of the screen, with the pad where the app puts it.
    private func padCard(_ picture: NSImage) {
        let rect = Self.room, scale = 1.74
        framed(rect) {
            let size = CGSize(width: Self.screen.width * scale, height: Self.screen.height * scale)
            let screen = CGRect(x: rect.midX - size.width / 2, y: rect.maxY - 26 - size.height, width: size.width, height: size.height)
            draw(desktop, screen)
            let pad = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
            draw(picture, CGRect(x: screen.midX - pad.width / 2, y: screen.maxY - 80 * scale - pad.height, width: pad.width, height: pad.height))
        }
    }

    private func signs(_ list: [(caption: String, picture: NSImage)]) {
        let step = Self.room.height / CGFloat(list.count)
        for (index, sign) in list.enumerated() {
            let y = Self.room.minY + CGFloat(index) * step
            card(CGRect(x: Self.room.minX, y: y, width: Self.room.width, height: 132), 3, sign.picture, radius: 26)
            text(sign.caption, 31, .semibold, 0.2, at: CGPoint(x: Self.room.midX, y: y + 140), centred: true)
        }
    }

    /// A file on its way, under the pointer.
    private func carried(at place: CGPoint) {
        let page = NSBezierPath(), size = CGSize(width: 92, height: 118), fold: CGFloat = 28
        let origin = CGPoint(x: place.x - 46, y: place.y - 62)
        for (index, point) in [(0, 0), (size.width - fold, 0), (size.width, fold), (size.width, size.height), (0, size.height)].enumerated() {
            let corner = CGPoint(x: origin.x + point.0, y: origin.y + point.1)
            if index == 0 { page.move(to: corner) } else { page.line(to: corner) }
        }
        page.close()
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        (shadow.shadowColor, shadow.shadowBlurRadius, shadow.shadowOffset) = (NSColor(white: 0, alpha: 0.6), 18, NSSize(width: 0, height: -6))
        shadow.set()
        NSColor(white: 0.95, alpha: 1).setFill()
        page.fill()
        NSGraphicsContext.restoreGraphicsState()
        for (row, width) in [34.0, 60, 60, 46].enumerated() {
            fill(CGRect(x: origin.x + 16, y: origin.y + 34 + CGFloat(row) * 18, width: width, height: 7), 3.5, 0.68)
        }
        arrow(at: CGPoint(x: place.x + 18, y: place.y + 20), 2.45)
    }

    /// The app's icon, as `scripts/icon.swift` draws it, and where to find it.
    private func ending() {
        let side = 560.0, unit = side / 824, corner = CGPoint(x: Self.page.width / 2 - side / 2, y: 380)
        func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double, _ white: Double) {
            fill(CGRect(x: corner.x + x * unit, y: corner.y + y * unit, width: width * unit, height: height * unit), radius * unit, white)
        }
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        (shadow.shadowColor, shadow.shadowBlurRadius, shadow.shadowOffset) = (NSColor(white: 0, alpha: 0.3), 40, NSSize(width: 0, height: -16))
        shadow.set()
        box(0, 0, 824, 824, 185, 0.2)
        NSGraphicsContext.restoreGraphicsState()
        gradient(NSBezierPath(roundedRect: CGRect(x: corner.x, y: corner.y, width: side, height: side), xRadius: 185 * unit, yRadius: 185 * unit), 0.27, 0.09)
        box(82, 172, 660, 480, 56, 0.97)
        for index in 0..<3 { box(114 + Double(index) * 204, 204, 188, 80, 24, 0.8) }
        box(114, 308, 72, 312, 30, 0.8)
        box(638, 308, 72, 312, 30, 0.8)
        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: corner.x + (x - 100) * unit, y: corner.y + (924 - y) * unit) }
        let stroke = NSBezierPath()
        stroke.move(to: point(370, 390))
        stroke.curve(to: point(512, 540), controlPoint1: point(430, 390), controlPoint2: point(440, 540))
        stroke.curve(to: point(654, 430), controlPoint1: point(590, 540), controlPoint2: point(590, 430))
        (stroke.lineWidth, stroke.lineCapStyle) = (40 * unit, .round)
        NSColor(white: 0.08, alpha: 1).setStroke()
        stroke.stroke()
        box(518, 458, 72, 72, 36, 0.08)
        text("github.com/imrajeshkr/padlark", 56, .semibold, 0.1, at: CGPoint(x: Self.page.width / 2, y: 1060), centred: true)
    }
}
