import AppKit
import CoreImage
import PadCore

/// Padlark's real views as pictures, for a screen of `Scene.screen` points.
struct ScenePieces {
    /// The notch closed with music, and open on each view. The top edge is the
    /// screen's, and the middle is the notch's.
    let closed, player, timer, shelf, terminal: NSImage
    /// The pad during a slide and a drawing, with `PadView.margin` around it.
    let slide, shape: NSImage
}

/// Whole made-up screens for the docs: everything but Padlark's parts is our own
/// drawing, blurred and dimmed.
struct Scene {
    /// A 14 inch notebook at its second-largest text size, and its sizes in millimetres.
    static let screen = CGSize(width: 1352, height: 878), screenMM = CGSize(width: 302, height: 196)
    static let notch = CGSize(width: 165, height: 29)
    static let padMM = CGSize(width: 130, height: 80), deckMM = CGSize(width: 312, height: 221)
    /// The finger's way over the trackpad, and so over the picture of it.
    static let slide = [CGPoint(x: 0.96, y: 0.6)]
    static let circle = (0...60).map { step in
        let angle = Double(step) / 60 * 2 * .pi
        return CGPoint(x: 0.5 + 0.13 * cos(angle), y: 0.55 + 0.21 * sin(angle))
    }

    let pieces: ScenePieces
    private let desktop = Scene.desktop()

    init(_ pieces: ScenePieces) { self.pieces = pieces }

    func write(to folder: URL) {
        save("hero.png", 2560, 1440, folder, grey: true) {
            backdrop($0)
            laptop(top: 46, middle: 1280, screenWidth: 1300, deck: 416, label: 27)
        }
        save("social.png", 1280, 640, folder) {
            backdrop($0)
            text("Padlark", 76, .bold, 0.1, at: CGPoint(x: 60, y: 196))
            text("Control your Mac from", 30, .medium, 0.32, at: CGPoint(x: 62, y: 298))
            text("the trackpad and the notch", 30, .medium, 0.32, at: CGPoint(x: 62, y: 338))
            laptop(top: 44, middle: 862, screenWidth: 580, deck: 164, label: 13)
        }
        save("linkedin.png", 1200, 1200, folder) {
            backdrop($0)
            text("Padlark", 74, .bold, 0.1, at: CGPoint(x: 600, y: 34), centred: true)
            text("Control your Mac from the trackpad and the notch", 36, .medium, 0.32, at: CGPoint(x: 600, y: 126), centred: true)
            laptop(top: 204, middle: 600, screenWidth: 940, deck: 306, label: 27)
        }
        save("scene-shape.png", 1600, 900, folder) {
            backdrop($0)
            laptop(top: -384, middle: 800, screenWidth: 1300, deck: 370, label: 27, drawing: true)
        }
        save("scene-notch.png", 1600, 900, folder) { top($0, pieces.closed) }
        save("scene-player.png", 1600, 900, folder) { top($0, pieces.player, pointer: CGPoint(x: 13, y: 156)) }
        save("scene-timer.png", 1600, 900, folder) { top($0, pieces.timer, pointer: CGPoint(x: 168, y: 157)) }
        save("scene-shelf.png", 1600, 900, folder) { top($0, pieces.shelf, pointer: CGPoint(x: -30, y: 98)) }
        save("scene-terminal.png", 1600, 900, folder) { top($0, pieces.terminal, pointer: CGPoint(x: 120, y: 118)) }
    }

    // MARK: The pictures

    private func backdrop(_ rect: CGRect) { gradient(NSBezierPath(rect: rect), 0.97, 0.86) }

    /// The top of the screen, close up.
    private func top(_ rect: CGRect, _ panel: NSImage, pointer: CGPoint? = nil) {
        backdrop(rect)
        let scale = 1.5, lid = 34.0, bezel = 20.0
        let screen = CGRect(x: rect.midX - Self.screen.width * scale / 2, y: lid + bezel,
                            width: Self.screen.width * scale, height: Self.screen.height * scale)
        fill(CGRect(x: -100, y: lid, width: rect.width + 200, height: 2000), 0, 0.03)
        fill(CGRect(x: -100, y: lid, width: rect.width + 200, height: 5), 0, 0.42)
        show(screen, scale, panel)
        if let pointer { arrow(at: CGPoint(x: screen.midX + pointer.x * scale, y: screen.minY + pointer.y * scale), scale) }
    }

    /// The screen's contents with Padlark's panel, hanging from its top edge.
    private func show(_ screen: CGRect, _ scale: CGFloat, _ panel: NSImage) {
        desktop.draw(in: screen, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        let size = CGSize(width: panel.size.width * scale, height: panel.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: screen).addClip()
        draw(panel, CGRect(x: screen.midX - size.width / 2, y: screen.minY, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A plain notebook from the front: the lid, and the deck seen at a slant.
    private func laptop(top: CGFloat, middle: CGFloat, screenWidth: CGFloat, deck height: CGFloat, label: CGFloat, drawing: Bool = false) {
        let scale = screenWidth / Self.screen.width, bezel = screenWidth * 0.013
        let screen = CGRect(x: middle - screenWidth / 2, y: top + bezel, width: screenWidth, height: Self.screen.height * scale)
        let lid = CGRect(x: screen.minX - bezel, y: top, width: screenWidth + 2 * bezel, height: screen.height + 2.4 * bezel)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        (shadow.shadowColor, shadow.shadowBlurRadius, shadow.shadowOffset) = (NSColor(white: 0, alpha: 0.28), 34 * scale, NSSize(width: 0, height: -14 * scale))
        shadow.set()
        fill(lid, 24 * scale, 0.03)
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 0.42, alpha: 1).setStroke()
        let rim = NSBezierPath(roundedRect: lid.insetBy(dx: scale, dy: scale), xRadius: 23 * scale, yRadius: 23 * scale)
        rim.lineWidth = 2 * scale
        rim.stroke()

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: screen, xRadius: 13 * scale, yRadius: 13 * scale).addClip()
        show(screen, scale, drawing ? pieces.closed : pieces.player)
        // Low in the middle, as the app puts it, with its size on the trackpad.
        let picture = drawing ? pieces.shape : pieces.slide
        let pad = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        draw(picture, CGRect(x: screen.midX - pad.width / 2, y: screen.maxY - 80 * scale - pad.height, width: pad.width, height: pad.height))
        NSGraphicsContext.restoreGraphicsState()

        keyboardDeck(back: lid.maxY, middle: middle, width: lid.width, height: height, scale: scale, label: label, drawing: drawing)
    }

    private func keyboardDeck(back: CGFloat, middle: CGFloat, width: CGFloat, height: CGFloat, scale: CGFloat, label: CGFloat, drawing: Bool) {
        // The far edge is narrower than the near one; nearer rows look deeper.
        let narrow = 0.86
        func place(_ point: CGPoint) -> CGPoint {
            let depth = 1 - point.y * (1 - narrow)
            return CGPoint(x: middle + (point.x - 0.5) * width / depth, y: back + height * point.y * narrow / depth)
        }
        /// A rounded rectangle lying on the deck, in parts of its width and depth.
        func lying(_ rect: CGRect, _ corner: CGFloat) -> NSBezierPath {
            let path = NSBezierPath(), x = corner / Self.deckMM.width, y = corner / Self.deckMM.height
            let turns = [(rect.maxX - x, rect.minY + y, -90.0), (rect.maxX - x, rect.maxY - y, 0),
                         (rect.minX + x, rect.maxY - y, 90), (rect.minX + x, rect.minY + y, 180)]
            for (centreX, centreY, start) in turns {
                for step in 0...8 {
                    let angle = (start + Double(step) * 90 / 8) * .pi / 180
                    let point = place(CGPoint(x: centreX + x * cos(angle), y: centreY + y * sin(angle)))
                    if path.isEmpty { path.move(to: point) } else { path.line(to: point) }
                }
            }
            path.close()
            return path
        }
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

        // The front lip, then the deck on it.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        (shadow.shadowColor, shadow.shadowBlurRadius, shadow.shadowOffset) = (NSColor(white: 0, alpha: 0.3), 30 * scale, NSSize(width: 0, height: -12 * scale))
        shadow.set()
        let lip = lying(whole, 9)
        lip.transform(using: AffineTransform(translationByX: 0, byY: 11 * scale))
        NSColor(white: 0.46, alpha: 1).setFill()
        lip.fill()
        NSGraphicsContext.restoreGraphicsState()
        gradient(lying(whole, 9), 0.66, 0.82)
        // The hinge.
        fill(CGRect(x: middle - width * 0.4, y: back - 1, width: width * 0.8, height: 8 * scale), 0, 0.12)

        // Keys, in units of an ordinary one.
        let keys = CGRect(x: 0.055, y: 0.085, width: 0.89, height: 0.475), units = 14.5, gap = 0.0065
        gradient(lying(keys.insetBy(dx: -0.006, dy: -0.01), 4), 0.5, 0.58)
        let rows: [[Double]] = [[1.5] + Array(repeating: 1, count: 13), Array(repeating: 1, count: 13) + [1.5],
                                [1.5] + Array(repeating: 1, count: 13), [1.75] + Array(repeating: 1, count: 11) + [1.75],
                                [2.25] + Array(repeating: 1, count: 10) + [2.25], [1, 1, 1, 1.25, 5, 1.25, 1, 1, 1, 1]]
        for (row, widths) in rows.enumerated() {
            var x = keys.minX
            for (index, units_) in widths.enumerated() {
                let size = units_ / units * keys.width, deep = keys.height / Double(rows.count)
                let key = CGRect(x: x + gap / 2, y: keys.minY + Double(row) * deep + gap / 2, width: size - gap, height: deep - gap * 1.4)
                let held = row == 5 && index == 3     // left Command
                NSColor(white: held ? 0.99 : 0.13, alpha: 1).setFill()
                lying(key, 2.6).fill()
                if held {
                    NSColor(white: 0.1, alpha: 1).setStroke()
                    let line = lying(key, 2.6)
                    line.lineWidth = 2.5 * scale
                    line.stroke()
                    let middle = place(CGPoint(x: key.midX, y: key.midY))
                    text("\u{2318}", 25 * scale, .semibold, 0.1, at: CGPoint(x: middle.x, y: middle.y - 15 * scale), centred: true)
                }
                x += size
            }
        }

        // The trackpad, with the edge the finger slides on.
        let size = CGSize(width: Self.padMM.width / Self.deckMM.width, height: Self.padMM.height / Self.deckMM.height)
        let pad = CGRect(x: 0.5 - size.width / 2, y: 0.605, width: size.width, height: size.height)
        gradient(lying(pad, 5), 0.8, 0.9)
        let way = (drawing ? Self.circle : Self.slide).map { place(CGPoint(x: pad.minX + pad.width * $0.x, y: pad.minY + pad.height * (1 - $0.y))) }
        let edge = CGRect(x: pad.maxX - pad.width * SliderEngine.edgeWidth, y: pad.minY, width: pad.width * SliderEngine.edgeWidth, height: pad.height)
        NSGraphicsContext.saveGraphicsState()
        lying(pad, 5).addClip()
        NSColor(white: 0, alpha: 0.13).setFill()
        if !drawing { lying(edge.insetBy(dx: 0, dy: -0.02), 0.1).fill() }
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 0.5, alpha: 1).setStroke()
        let outline = lying(pad, 5)
        outline.lineWidth = 1.5 * scale
        outline.stroke()
        let tip = way.last ?? .zero, trail = NSBezierPath()
        for (index, point) in way.enumerated() { if index == 0 { trail.move(to: point) } else { trail.line(to: point) } }
        NSColor(white: 0.35, alpha: 1).setStroke()
        trail.lineWidth = 6 * scale
        trail.stroke()
        let across = 40 * scale, down = 29 * scale
        let dot = NSBezierPath(ovalIn: CGRect(x: tip.x - across / 2, y: tip.y - down / 2, width: across, height: down))
        NSColor(white: 0.1, alpha: 1).setFill()
        dot.fill()
        NSColor.white.setStroke()
        dot.lineWidth = 3 * scale
        dot.stroke()

        // On the palm rests, right beside what they are about.
        let left = place(CGPoint(x: 0.265, y: 0.6)), right = place(CGPoint(x: pad.maxX + 0.02, y: 0.6))
        text("Hold the key", label, .semibold, 0.12, at: CGPoint(x: left.x, y: left.y + label * 0.35), end: true)
        text(drawing ? "Draw a shape" : "Slide the edge", label, .semibold, 0.12, at: CGPoint(x: right.x, y: tip.y - label * 0.62))
    }

    /// A pointer of our own, white with a dark rim.
    private func arrow(at tip: CGPoint, _ scale: CGFloat) {
        let path = NSBezierPath()
        for (index, point) in [(0.0, 0.0), (0, 17), (4.6, 13.4), (11.8, 12.2)].enumerated() {
            let place = CGPoint(x: tip.x + point.0 * scale * 1.25, y: tip.y + point.1 * scale * 1.25)
            if index == 0 { path.move(to: place) } else { path.line(to: place) }
        }
        path.close()
        (path.lineJoinStyle, path.lineWidth) = (.round, 3.4 * scale)
        NSColor(white: 0.05, alpha: 1).set()
        path.stroke()
        NSColor.white.setFill()
        path.fill()
    }

    // MARK: The made-up desktop

    private static func desktop() -> NSImage {
        let size = screen, scale = 2.0
        func layer(blur: Double, _ body: () -> Void) -> CIImage {
            let image = bitmap(size, scale, body)!
            let whole = CIImage(bitmapImageRep: image)!
            return whole.clampedToExtent().applyingGaussianBlur(sigma: blur * scale).cropped(to: whole.extent)
        }
        let scene = Scene.self
        let back = layer(blur: 3.4) {
            scene.gradient(NSBezierPath(rect: CGRect(origin: .zero, size: size)), 0.5, 0.3)
            // Soft hills.
            for (height, white, phase) in [(0.42, 0.44, 0.4), (0.6, 0.36, 2.1), (0.78, 0.27, 4.0)] {
                let hill = NSBezierPath()
                hill.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: 0, through: size.width, by: 8) {
                    hill.line(to: CGPoint(x: x, y: size.height * height + 60 * sin(x / 230 + phase) + 22 * sin(x / 90 + phase)))
                }
                hill.line(to: CGPoint(x: size.width, y: size.height))
                NSColor(white: white, alpha: 1).setFill()
                hill.fill()
            }
            func window(_ rect: CGRect, _ inside: (CGRect) -> Void) {
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                (shadow.shadowColor, shadow.shadowBlurRadius) = (NSColor(white: 0, alpha: 0.4), 40)
                shadow.set()
                scene.fill(rect, 11, 0.74)
                NSGraphicsContext.restoreGraphicsState()
                scene.fill(CGRect(x: rect.minX, y: rect.minY + 34, width: rect.width, height: 1), 0, 0.62)
                for dot in 0..<3 { scene.fill(CGRect(x: rect.minX + 14 + CGFloat(dot) * 20, y: rect.minY + 11, width: 12, height: 12), 6, 0.52) }
                inside(CGRect(x: rect.minX, y: rect.minY + 35, width: rect.width, height: rect.height - 35))
            }
            func lines(_ x: CGFloat, _ y: CGFloat, _ widths: [CGFloat], step: CGFloat = 22, height: CGFloat = 8) {
                for (row, width) in widths.enumerated() where width > 0 {
                    scene.fill(CGRect(x: x, y: y + CGFloat(row) * step, width: width, height: height), height / 2, 0.56)
                }
            }
            window(CGRect(x: 84, y: 92, width: 640, height: 560)) { room in
                scene.fill(CGRect(x: room.minX, y: room.minY, width: 160, height: room.height - 11), 0, 0.67)
                lines(room.minX + 18, room.minY + 22, [96, 74, 110, 88, 60, 102], step: 30)
                scene.fill(CGRect(x: room.minX + 190, y: room.minY + 26, width: 240, height: 18), 6, 0.45)
                lines(room.minX + 190, room.minY + 70, [410, 396, 418, 300, 0, 404, 414, 380, 408, 210, 0, 400, 416, 392, 160])
            }
            window(CGRect(x: 776, y: 176, width: 494, height: 470)) { room in
                for (index, height) in [70.0, 120, 96, 168, 140, 210, 184].enumerated() {
                    scene.fill(CGRect(x: room.minX + 40 + CGFloat(index) * 62, y: room.maxY - 60 - height, width: 38, height: height), 5, index == 5 ? 0.4 : 0.55)
                }
                lines(room.minX + 40, room.minY + 28, [180, 120])
            }
        }
        let bar = layer(blur: 0.9) {
            scene.fill(CGRect(x: 0, y: 0, width: size.width, height: notch.height), 0, 0.2)
            scene.fill(CGRect(x: 18, y: 8.5, width: 12, height: 12), 6, 0.85)
            var x: CGFloat = 46
            for (index, word) in ["Notebook", "File", "Edit", "View", "Help"].enumerated() {
                let title = scene.styled(word, 13.5, index == 0 ? .bold : .medium, 0.88)
                title.draw(at: CGPoint(x: x, y: 6))
                x += title.size().width + (index == 0 ? 42 : 19)
            }
            let clock = scene.styled("Wed 23  09:42", 13.5, .medium, 0.88)
            var right = size.width - 18 - clock.size().width
            clock.draw(at: CGPoint(x: right, y: 6))
            right -= 62
            scene.fill(CGRect(x: right, y: 9, width: 24, height: 11), 3.5, 0.55)
            scene.fill(CGRect(x: right, y: 9, width: 16, height: 11), 3.5, 0.88)
            for (index, height) in [4.0, 7, 10, 13].enumerated() {
                scene.fill(CGRect(x: right - 38 + CGFloat(index) * 5.5, y: 21 - height, width: 3.5, height: height), 1, 0.88)
            }
            scene.fill(CGRect(x: right - 72, y: 8, width: 13, height: 13), 6.5, 0.88)
        }
        let strip = CGRect(x: 0, y: (size.height - notch.height) * scale, width: size.width * scale, height: notch.height * scale)
        let both = bar.cropped(to: strip).composited(over: back)
        let image = NSImage(size: size)
        if let made = CIContext().createCGImage(both, from: both.extent) { image.addRepresentation(NSBitmapImageRep(cgImage: made)) }
        return image
    }

    // MARK: Drawing, with the origin at the top left

    private func save(_ name: String, _ width: CGFloat, _ height: CGFloat, _ folder: URL, grey: Bool = false, _ body: (CGRect) -> Void) {
        let size = CGSize(width: width, height: height)
        var image = Self.bitmap(size, 1) { body(CGRect(origin: .zero, size: size)) }
        // Nothing in it has a colour, and one channel makes a much smaller file.
        if grey, let whole = image?.cgImage, let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
           let context = CGContext(data: nil, width: whole.width, height: whole.height, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            context.draw(whole, in: CGRect(origin: .zero, size: size))
            image = context.makeImage().map(NSBitmapImageRep.init(cgImage:)) ?? image
        }
        try? image?.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name))
    }

    private static func bitmap(_ size: CGSize, _ scale: CGFloat, _ body: () -> Void) -> NSBitmapImageRep? {
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: image)?.cgContext else { return nil }
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        body()
        NSGraphicsContext.restoreGraphicsState()
        return image
    }

    private func draw(_ image: NSImage, _ rect: CGRect) {
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                   hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    private static func fill(_ rect: CGRect, _ radius: CGFloat, _ white: CGFloat) {
        NSColor(white: white, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
    private func fill(_ rect: CGRect, _ radius: CGFloat, _ white: CGFloat) { Self.fill(rect, radius, white) }

    /// From the top down.
    private static func gradient(_ path: NSBezierPath, _ top: CGFloat, _ bottom: CGFloat) {
        NSGradient(starting: NSColor(white: top, alpha: 1), ending: NSColor(white: bottom, alpha: 1))?.draw(in: path, angle: 90)
    }
    private func gradient(_ path: NSBezierPath, _ top: CGFloat, _ bottom: CGFloat) { Self.gradient(path, top, bottom) }

    private static func styled(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ white: CGFloat) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                        .foregroundColor: NSColor(white: white, alpha: 1)])
    }

    /// `at` is the top left, the top middle or the top right.
    private func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ white: CGFloat, at point: CGPoint,
                      centred: Bool = false, end: Bool = false) {
        let styled = Self.styled(string, size, weight, white), width = styled.size().width
        styled.draw(at: CGPoint(x: point.x - (centred ? width / 2 : end ? width : 0), y: point.y))
    }
}
