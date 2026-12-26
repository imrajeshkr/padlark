import AppKit
import PadCore
import struct SwiftUI.RoundedRectangle

/// Fixed greys, so the pad looks the same in light and dark mode and whatever
/// the accent colour is.
enum Graphite {
    static let background = NSColor(white: 0.085, alpha: 1)
    static let tile = NSColor(white: 0.165, alpha: 1)
    static let touched = NSColor(white: 0.26, alpha: 1)
    static let pressed = NSColor(white: 0.38, alpha: 1)
    static let fill = NSColor(white: 0.34, alpha: 1)
    static let edge = NSColor(white: 1, alpha: 0.14)
    static let text = NSColor(white: 0.93, alpha: 1)
    static let secondary = NSColor(white: 0.62, alpha: 1)
}

private extension SliderFunction {
    var symbol: String {
        switch self {
        case .off: ""
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .keyboardBrightness: "keyboard.fill"
        case .scroll: "scroll.fill"
        case .zoom: "plus.magnifyingglass"
        case .apps: "square.stack.fill"
        case .tabs: "rectangle.on.rectangle"
        case .desktops: "rectangle.3.group.fill"
        case .undoRedo: "arrow.uturn.backward"
        case .trackPosition: "goforward"
        }
    }
}

private extension Action {
    var symbol: String {
        switch kind {
        case nil: "questionmark"
        case .some(.none): "circle.dashed"
        case .previous: "backward.fill"
        case .playPause: "playpause.fill"
        case .next: "forward.fill"
        case .mute: "speaker.slash.fill"
        case .volumeUp: "speaker.wave.3.fill"
        case .volumeDown: "speaker.wave.1.fill"
        case .brightnessUp: "sun.max.fill"
        case .brightnessDown: "sun.min.fill"
        case .sleepDisplay: "moon.fill"
        case .lockScreen: "lock.fill"
        case .screenshot: "camera.viewfinder"
        case .missionControl: "rectangle.3.group"
        case .appWindows: "macwindow.on.rectangle"
        case .showDesktop: "menubar.dock.rectangle"
        case .spotlight: "magnifyingglass"
        case .copy: "doc.on.doc"
        case .cut: "scissors"
        case .paste: "doc.on.clipboard"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .selectAll: "selection.pin.in.out"
        case .save: "square.and.arrow.down"
        case .find: "text.magnifyingglass"
        case .newTab: "plus.square.on.square"
        case .closeTab: "xmark.square"
        case .reopenTab: "arrow.counterclockwise"
        case .nextTab: "arrow.right.square"
        case .previousTab: "arrow.left.square"
        case .newWindow: "macwindow.badge.plus"
        case .closeWindow: "xmark.circle"
        case .minimiseWindow: "minus.circle"
        case .openApp: "app.fill"
        case .openFile: "doc.fill"
        case .openFolder: "folder.fill"
        case .openLink: "link"
        case .keys: "command"
        case .typeText: "character.cursor.ibeam"
        case .runShortcut: "square.2.layers.3d.fill"
        }
    }
}

/// Draws the pad: a rounded body with a tile for each zone. The Test View window
/// and the full-pad indicator both use it. The finger and its stroke are on a
/// layer of their own, so moving does not redraw the tiles.
final class PadView: NSView {
    /// Room around the body for its shadow.
    static let margin: CGFloat = 20
    private static let gap: CGFloat = 6

    var touches: [Touch] = [] { didSet { if touches != oldValue { track() } } }
    var active = false {
        didSet {
            guard active != oldValue else { return }
            if !active { (pressed, owned) = (nil, nil); trail.clear() }
            needsDisplay = true
        }
    }
    var buttons: [Action] = [] { didSet { needsDisplay = true } }
    var widths: [Double] = [] { didSet { needsDisplay = true } }
    var sliders = Sliders() { didSet { needsDisplay = true } }
    var edgeWidth = SliderEngine.edgeWidth { didSet { needsDisplay = true } }
    var rowHeight = SliderEngine.rowHeight { didSet { needsDisplay = true } }
    var buttonsAtBottom = true { didSet { needsDisplay = true } }
    /// The slider the finger belongs to.
    var owned: Edge? { didSet { if owned != oldValue { needsDisplay = true } } }
    /// The current level of the edges that have one, 0..1.
    var levels: [Edge: Double] = [:] { didSet { if levels != oldValue { needsDisplay = true } } }
    /// How far into the track the player is, 0..1.
    var trackPosition: Double? {
        didSet {
            // Only once the line would move by a pixel.
            if linePixel != oldValue.map({ ($0 * surface.width * 2).rounded() }) {
                needsDisplay = true
            }
        }
    }
    /// What was just done.
    var message = "" { didSet { if message != oldValue { needsDisplay = true } } }
    var keyNames = "" { didSet { needsDisplay = true } }
    /// The test window says how to turn the pad on; the panel never does.
    var showsHint = true
    /// When the frame now being shown arrived, to report how long drawing took.
    var stamp: Double?
    var drawn: (_ lag: Double) -> Void = { _ in }

    /// A frame of the track slider. It is timed only if the picture changes, and
    /// that is decided here: `needsDisplay` reads false on a layer-backed view.
    func showTrack(_ position: Double?, text: String, stamp: Double) {
        let before = (linePixel, message)
        (trackPosition, message) = (position, text)
        if (linePixel, message) != before, stamp > 0 { self.stamp = stamp }
    }

    /// Where the line ends, in pixels, or nil for no line.
    private var linePixel: Double? { trackPosition.map { ($0 * surface.width * 2).rounded() } }

    private var touchedButton: Int? { didSet { if touchedButton != oldValue { needsDisplay = true } } }
    private var pressed: Int? { didSet { if pressed != oldValue { needsDisplay = true } } }
    private var release: DispatchWorkItem?
    private let trail = TrailView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        trail.frame = bounds
        trail.autoresizingMask = [.width, .height]
        addSubview(trail)
    }

    required init?(coder: NSCoder) { nil }

    static func window(with view: PadView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Padlark Test View"
        window.contentView = view
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    /// A button fired: show it pushed for a moment.
    func flash(button: Int) {
        pressed = button
        release?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.pressed = nil }
        release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    /// The stroke just drawn matched a shape, or did not.
    func strokeEnded(matched: Bool) { trail.confirm(matched) }

    private var surface: NSRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }

    private var tiles: PadTiles {
        PadTiles(left: sliders.left.function != .off, right: sliders.right.function != .off,
                 bottom: sliders.bottom.function != .off, edgeWidth: edgeWidth, rowHeight: rowHeight,
                 buttonsAtBottom: buttonsAtBottom, widths: widths)
    }

    /// A zone on the surface, less its share of the gaps.
    private func rect(_ zone: CGRect) -> NSRect {
        let inner = surface.insetBy(dx: Self.gap / 2, dy: Self.gap / 2)
        return NSRect(x: inner.minX + zone.minX * inner.width, y: inner.minY + zone.minY * inner.height,
                      width: zone.width * inner.width, height: zone.height * inner.height)
            .insetBy(dx: Self.gap / 2, dy: Self.gap / 2)
    }

    private func point(_ touch: Touch) -> NSPoint {
        NSPoint(x: surface.minX + touch.x * surface.width, y: surface.minY + touch.y * surface.height)
    }

    private func track() {
        let tiles = tiles
        let touch = touches.first
        touchedButton = touch.flatMap { touch in
            tiles.buttons.firstIndex { $0.contains(CGPoint(x: touch.x, y: touch.y)) }
        }
        trail.update(touches.map(point), inMiddle: touch.map {
            tiles.middle.contains(CGPoint(x: $0.x, y: $0.y))
        } ?? false)
    }

    /// The body and its blurred shadow: the costly part, drawn once per size.
    private static var bodies: [String: NSImage] = [:]

    private func body(_ size: NSSize) -> NSImage {
        let key = "\(size.width)x\(size.height)"
        if let image = Self.bodies[key] { return image }
        let surface = surface
        let image = NSImage(size: size, flipped: false) { _ in
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(white: 0, alpha: 0.45)
            shadow.shadowBlurRadius = 16
            shadow.shadowOffset = NSSize(width: 0, height: -5)
            shadow.set()
            Graphite.background.setFill()
            NSBezierPath.continuous(surface, radius: 24).fill()
            return true
        }
        if Self.bodies.count > 4 { Self.bodies = [:] }
        Self.bodies[key] = image
        return image
    }

    override func draw(_ dirtyRect: NSRect) {
        body(bounds.size).draw(in: bounds)
        stroke(surface, radius: 24)

        let tiles = tiles
        let row = buttonsAtBottom ? sliders.bottom.function : .off
        for (side, zone) in [(Edge.left, tiles.left), (.right, tiles.right), (.bottom, tiles.bottom)] {
            if let zone { slider(side, in: rect(zone)) }
        }
        tile(rect(tiles.middle), state: 0)
        for (index, zone) in tiles.buttons.enumerated() where index < buttons.count {
            let state = index == pressed ? 2 : index == touchedButton || owned == .bottom && row != .off ? 1 : 0
            tile(rect(zone), state: state)
            // Equal tiles all get their names, or none does.
            let equal = (widths.max() ?? 0) - (widths.min() ?? 0) < 1e-6
            label(buttons[index], in: rect(zone),
                  named: !equal || buttons.allSatisfy { fits($0, in: rect(zone)) })
        }
        let middle = rect(tiles.middle)
        if row == .trackPosition, let position = trackPosition {
            // Just inside the middle, on the side of the row.
            let line = NSRect(x: middle.minX + 14, y: middle.minY + 8, width: middle.width - 28, height: 3)
            capsule(line, Graphite.touched)
            capsule(NSRect(x: line.minX, y: line.minY, width: max(line.width * min(max(position, 0), 1), 3), height: 3),
                    owned == .bottom ? Graphite.text : Graphite.secondary)
        } else if row != .off {
            symbol(row.symbol, size: 11, at: NSPoint(x: middle.midX, y: middle.minY + 12), color: Graphite.secondary)
        }
        if let stamp, stamp > 0 {
            drawn(ProcessInfo.processInfo.systemUptime - stamp)
            self.stamp = nil
        }
        let text = !message.isEmpty ? message : active || !showsHint ? "" : "Hold \(keyNames)"
        if !text.isEmpty { pill(text, in: middle) }
    }

    private func tile(_ rect: NSRect, state: Int) {
        guard rect.width > 0, rect.height > 0 else { return }
        [Graphite.tile, Graphite.touched, Graphite.pressed][state].setFill()
        let radius = min(16, min(rect.width, rect.height) / 2.6)
        NSBezierPath.continuous(rect, radius: radius).fill()
        stroke(rect, radius: radius)
    }

    /// A 1 px light edge, inside the shape.
    private func stroke(_ rect: NSRect, radius: CGFloat) {
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        let path = NSBezierPath.continuous(rect.insetBy(dx: pixel / 2, dy: pixel / 2), radius: radius)
        path.lineWidth = pixel
        Graphite.edge.setStroke()
        path.stroke()
    }

    /// A strip with its icon at the near end and, if it has a level, a fill up to it.
    private func slider(_ side: Edge, in rect: NSRect) {
        let function = sliders[side].function
        tile(rect, state: side == owned ? 1 : 0)
        let flat = side == .bottom
        // A bottom slider with its own strip shows the track position in it.
        if let level = levels[side] ?? (function == .trackPosition ? trackPosition : nil) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath.continuous(rect, radius: min(16, min(rect.width, rect.height) / 2.6)).addClip()
            (side == owned ? Graphite.pressed : Graphite.fill).setFill()
            var filled = rect
            if flat { filled.size.width *= min(max(level, 0), 1) } else { filled.size.height *= min(max(level, 0), 1) }
            filled.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let size = min(17, min(rect.width, rect.height) * 0.55)
        let inset = max(size, 18)
        let centre = flat ? NSPoint(x: rect.minX + inset, y: rect.midY) : NSPoint(x: rect.midX, y: rect.minY + inset)
        symbol(function.symbol, size: size, at: centre, color: Graphite.text)
    }

    private func name(_ action: Action) -> NSAttributedString {
        NSAttributedString(string: action.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: Graphite.text,
        ])
    }

    private func iconSize(_ rect: NSRect) -> CGFloat { min(16, max(rect.height * 0.42, 7)) }

    private func fits(_ action: Action, in rect: NSRect) -> Bool {
        rect.height >= 22 && iconSize(rect) * 1.4 + 6 + name(action).size().width + 14 <= rect.width
    }

    /// Icon and name side by side; only the icon when the name will not fit.
    private func label(_ action: Action, in rect: NSRect, named: Bool) {
        let size = iconSize(rect), icon = size * 1.4, space: CGFloat = 6
        if named, fits(action, in: rect) {
            let text = name(action)
            let start = rect.midX - (icon + space + text.size().width) / 2
            symbol(action.symbol, size: size, at: NSPoint(x: start + icon / 2, y: rect.midY), color: Graphite.text)
            text.draw(at: NSPoint(x: start + icon + space, y: rect.midY - text.size().height / 2))
        } else {
            symbol(action.symbol, size: size, at: NSPoint(x: rect.midX, y: rect.midY), color: Graphite.text)
        }
    }

    private static var symbols: [String: NSImage] = [:]

    private func symbol(_ name: String, size: CGFloat, at centre: NSPoint, color: NSColor) {
        let key = "\(name) \(size) \(color)"
        let made = Self.symbols[key] ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium).applying(.init(paletteColors: [color])))
        guard let image = made else { return }
        Self.symbols[key] = image
        image.draw(in: NSRect(x: centre.x - image.size.width / 2, y: centre.y - image.size.height / 2,
                              width: image.size.width, height: image.size.height))
    }

    private func capsule(_ rect: NSRect, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    }

    private func pill(_ string: String, in area: NSRect) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let text = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: Graphite.text,
            .paragraphStyle: style,
        ])
        let width = min(text.size().width + 34, area.width - 16)
        let box = NSRect(x: area.midX - width / 2, y: area.midY - 18, width: width, height: 36)
        capsule(box, NSColor(white: 0.04, alpha: 0.85))
        text.draw(in: NSRect(x: box.minX + 12, y: box.midY - text.size().height / 2,
                             width: box.width - 24, height: text.size().height))
    }
}

/// The finger dots and the line being drawn in the middle.
private final class TrailView: NSView {
    private var dots: [NSPoint] = []
    private var line: [NSPoint] = []
    /// A finger is drawing the line; false once it has lifted and the line lingers.
    private var drawing = false
    /// The finger on the pad did not start in the middle, or was not alone.
    private var spoilt = false
    private var matched = false

    func update(_ points: [NSPoint], inMiddle: Bool) {
        dots = points
        if points.isEmpty {
            if drawing { fade(after: 0.15) }
            (drawing, spoilt) = (false, false)
        } else if points.count > 1 {
            clearLine()
            spoilt = true
        } else if !spoilt {
            if !drawing {
                clearLine()
                (drawing, spoilt) = (inMiddle, !inMiddle)
            }
            if drawing, line.last.map({ hypot($0.x - points[0].x, $0.y - points[0].y) > 2 }) ?? true {
                line.append(points[0])
                if line.count > 400 { line.removeFirst() }
            }
        }
        needsDisplay = true
    }

    func confirm(_ success: Bool) {
        guard !line.isEmpty else { return }
        (matched, drawing) = (success, false)
        needsDisplay = true
        displayIfNeeded()
        fade(after: success ? 0.3 : 0)
    }

    func clear() {
        dots = []
        (drawing, spoilt) = (false, false)
        clearLine()
        needsDisplay = true
    }

    private var generation = 0

    private func clearLine() {
        generation += 1
        (line, matched) = ([], false)
        alphaValue = 1
    }

    private func fade(after delay: Double) {
        generation += 1
        let started = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, generation == started else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                guard let self, generation == started else { return }
                clearLine()
                needsDisplay = true
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if line.count > 1 {
            let path = NSBezierPath()
            path.move(to: line[0])
            line.dropFirst().forEach(path.line(to:))
            path.lineWidth = matched ? 5 : 3.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor(white: matched ? 1 : 0.78, alpha: matched ? 1 : 0.85).setStroke()
            path.stroke()
        }
        for dot in dots {
            let circle = NSBezierPath(ovalIn: NSRect(x: dot.x - 13, y: dot.y - 13, width: 26, height: 26))
            NSColor(white: 1, alpha: 0.30).setFill()
            circle.fill()
            circle.lineWidth = 1
            NSColor(white: 1, alpha: 0.65).setStroke()
            circle.stroke()
        }
    }
}

private extension NSBezierPath {
    /// A rectangle with continuous corners.
    static func continuous(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
        let path = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
        return NSBezierPath(cgPath: path)
    }
}
