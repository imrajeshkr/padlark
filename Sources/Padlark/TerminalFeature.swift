import AppKit
import PadCore
import SwiftUI

/// Whether a shell runs, for the settings, which would end it.
final class TerminalLife: ObservableObject {
    static let shared = TerminalLife()
    @Published fileprivate(set) var running = false
    fileprivate weak var session: ShellSession?
    /// Something in it would be lost.
    var busy: Bool { running && session?.busy == true }
    /// As if one ran, for rendering.
    func preview() { running = true }
}

/// The user's own shell in the island. It starts when the tool is first opened,
/// goes on while the island is closed, and ends with the app or the switch.
final class TerminalFeature: IslandFeature, ObservableObject {
    enum State { case idle, running, ended, failed }

    let id = "terminal"
    @Published private(set) var state = State.idle {
        didSet { if life.running != (state == .running) { life.running = state == .running } }
    }
    @Published private(set) var fullScreen = false
    /// Several lines waiting for the user's yes.
    @Published var paste: TerminalPaste?
    @Published private(set) var focused = false
    private(set) var session: ShellSession? { didSet { life.session = session } }
    private let life: TerminalLife
    /// Drawn instead of a shell's, for rendering.
    private var shown: TerminalScreen?
    weak var view: TerminalView?
    private weak var model: IslandModel?
    private let make: (_ columns: Int, _ rows: Int) throws -> ShellSession

    var tool: IslandTool? {
        IslandTool(id: id, title: "Terminal", symbol: "terminal", wide: true) { [self] in AnyView(TerminalPane(feature: self)) }
    }

    init(life: TerminalLife = .shared,
         make: @escaping (_ columns: Int, _ rows: Int) throws -> ShellSession = { try ShellSession(columns: $0, rows: $1) }) {
        (self.life, self.make) = (life, make)
    }

    func start(_ model: IslandModel) { self.model = model }

    func stop() {
        session?.end()
        (session, state, paste, fullScreen, model) = (nil, .idle, nil, false, nil)
    }

    var screen: TerminalScreen? { shown ?? session?.current }

    /// The tool is on show with room for this much.
    func fit(columns: Int, rows: Int) {
        guard shown == nil, model != nil else { return }
        if let session { session.resize(columns: columns, rows: rows) } else if state == .idle { launch(columns, rows) }
    }

    func again() {
        session = nil
        state = .idle
        view?.fitSoon()
    }

    private func launch(_ columns: Int, _ rows: Int) {
        do {
            let next = try make(columns, rows)
            next.changed = { [weak self] in self?.changed() }
            next.ended = { [weak self, weak next] in
                guard let self, let next, session === next else { return }
                (state, paste, fullScreen) = (.ended, nil, false)
                view?.needsDisplay = true
                note("terminal shell ended")
            }
            session = next
            state = .running
            next.run()
            note("terminal shell started")
        } catch {
            state = .failed
            note("terminal shell failed \((error as? ShellSession.Failed)?.code ?? -1)")
        }
    }

    private func changed() {
        view?.needsDisplay = true
        let full = state == .running && session?.current.fullScreen == true
        if full != fullScreen { fullScreen = full }
    }

    /// Only what the user typed or pasted comes here.
    func send(_ bytes: [UInt8]) { if state == .running { session?.send(bytes) } }

    func pasted(_ text: String) {
        let next = TerminalPaste(text)
        guard state == .running, next.tooLong || !next.text.isEmpty else { return }
        if next.tooLong || next.asksFirst { paste = next } else { deliver(next) }
    }

    func confirmPaste() {
        if let paste, !paste.tooLong { deliver(paste) }
        paste = nil
    }

    private func deliver(_ paste: TerminalPaste) {
        send(paste.bytes(marked: session?.current.marksPaste == true))
        view?.follow()
    }

    func typing(_ on: Bool) { model?.typing(on) }
    func focus(_ on: Bool) { if focused != on { focused = on } }

    func openInTerminal() {
        let folder = session?.folder ?? .homeDirectory
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func preview(_ state: State, _ screen: TerminalScreen, paste: TerminalPaste? = nil, focused: Bool = false) {
        (self.state, shown, self.paste, self.focused, fullScreen) = (state, screen, paste, focused, screen.fullScreen)
    }
}

struct TerminalPane: View {
    @ObservedObject var feature: TerminalFeature

    var body: some View {
        VStack(spacing: 6) {
            if feature.fullScreen {
                bar("macwindow", "This program needs a full window. Terminal opens in the same folder.") {
                    SmallButton("Open in Terminal") { feature.openInTerminal() }
                }
            } else if feature.state == .ended {
                bar("checkmark.circle", "The shell has ended.") { SmallButton("Start Again") { feature.again() } }
            } else if feature.state == .failed {
                bar("exclamationmark.triangle", "The shell could not be started.") { SmallButton("Try Again") { feature.again() } }
            }
            TerminalText(feature: feature)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.11)))
                .overlay(alignment: .bottomTrailing) {
                    if feature.state == .running, !feature.focused, feature.paste == nil {
                        Text("Click to type").font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.dim)
                            .padding(.horizontal, 8).frame(height: 18)
                            .background(Capsule().fill(Color(white: 0.17))).padding(8).allowsHitTesting(false)
                    }
                }
                .overlay { if let paste = feature.paste { question(paste) } }
        }
    }

    private func bar(_ symbol: String, _ text: String, @ViewBuilder _ action: () -> some View) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Ink.dim)
            Text(text).lineLimit(1)
            Spacer(minLength: 4)
            action()
        }
        .font(.system(size: 11)).frame(height: 22)
    }

    private func question(_ paste: TerminalPaste) -> some View {
        VStack(spacing: 7) {
            Text(paste.tooLong ? "That is too much to paste here" : "Paste \(paste.lines) lines?").font(.system(size: 12, weight: .medium))
            if !paste.tooLong {
                Text(verbatim: paste.text.split(separator: "\n", omittingEmptySubsequences: false).prefix(3)
                    .map { String($0.prefix(120)) }.joined(separator: "\n") + (paste.lines > 3 ? "\n\u{2026}" : ""))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Ink.dim).lineLimit(4)
                    .frame(maxWidth: 420)
            }
            HStack(spacing: 8) {
                if paste.tooLong {
                    SmallButton("OK") { feature.paste = nil }
                } else {
                    SmallButton("Paste") { feature.confirmPaste() }
                    SmallButton("Cancel") { feature.paste = nil }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.11)))
    }
}

private struct TerminalText: NSViewRepresentable {
    let feature: TerminalFeature

    func makeNSView(context: Context) -> TerminalView { TerminalView(feature) }
    func updateNSView(_ view: TerminalView, context: Context) { view.needsDisplay = true }
}

/// Draws the screen and takes the keys. It asks for the keyboard only when clicked.
final class TerminalView: NSView, NSTextInputClient {
    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private static let boldFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
    private static let cell = CGSize(width: font.maximumAdvancement.width, height: 14)
    private static let ink = NSColor(white: 0.92, alpha: 1)

    private let feature: TerminalFeature
    /// The first line on show while looking back; nil follows the output.
    private var anchor: Int?
    private var scrolled: CGFloat = 0
    private var selection: (from: TerminalScreen.Place, to: TerminalScreen.Place)?
    private var fitting: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    init(_ feature: TerminalFeature) {
        self.feature = feature
        super.init(frame: .zero)
        feature.view = self
        setAccessibilityElement(true)
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("Terminal")
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityValue() -> Any? {
        feature.screen.map { $0.text(from: .init(line: $0.lines.upperBound - $0.rows, column: 0), to: .init(line: $0.lines.upperBound, column: 0)) }
    }

    // MARK: Size and focus

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        fitSoon()
    }

    /// Once the island has settled, not at every step of its growing.
    func fitSoon() {
        fitting?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, window != nil else { return }
            let columns = Int(bounds.width / Self.cell.width), rows = Int(bounds.height / Self.cell.height)
            if columns >= 10, rows >= 2 { feature.fit(columns: columns, rows: rows) }
        }
        fitting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private var focused: Bool { window?.isKeyWindow == true && window?.firstResponder === self }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = window.map { window in
            [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { [weak self] _ in self?.showFocus() }
            }
        } ?? []
        if window != nil { fitSoon() }
    }

    /// Another view took its place: the keyboard goes back.
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil, self.window != nil {
            DispatchQueue.main.async { [feature] in
                feature.typing(false)
                feature.focus(false)
                feature.paste = nil
            }
        }
    }

    override func becomeFirstResponder() -> Bool { showFocus(); return true }
    override func resignFirstResponder() -> Bool { showFocus(); return true }

    private func showFocus() {
        needsDisplay = true
        DispatchQueue.main.async { [weak self] in
            guard let self, window != nil else { return }
            feature.focus(focused)
        }
    }

    // MARK: Drawing

    private func top(_ screen: TerminalScreen) -> Int {
        let last = screen.lines.upperBound - screen.rows
        return anchor.map { min(max($0, screen.lines.lowerBound), last) } ?? last
    }

    func follow() {
        (anchor, scrolled) = (nil, 0)
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        guard let screen = feature.screen, let context = NSGraphicsContext.current?.cgContext else { return }
        let first = top(screen), marked = selected
        for row in 0..<max(screen.rows, 1) {
            draw(screen[first + row], columns: screen.columns, at: CGFloat(row) * Self.cell.height, context)
            if let marked { highlight(first + row, marked, screen.columns, row) }
        }
        let place = screen.place
        if feature.state == .running, screen.cursorShown, (first..<first + screen.rows).contains(place.line) {
            let box = NSRect(x: CGFloat(place.column) * Self.cell.width, y: CGFloat(place.line - first) * Self.cell.height,
                             width: Self.cell.width, height: Self.cell.height)
            if focused || feature.focused {
                NSColor(white: 0.92, alpha: 0.55).setFill()
                box.fill(using: .sourceOver)
            } else {
                NSColor(white: 0.6, alpha: 1).setStroke()
                NSBezierPath(rect: box.insetBy(dx: 0.5, dy: 0.5)).stroke()
            }
        }
        if anchor != nil { thumb(first, screen) }
    }

    /// Where one is while looking back.
    private func thumb(_ first: Int, _ screen: TerminalScreen) {
        let total = CGFloat(screen.lines.count), height = max(bounds.height * CGFloat(screen.rows) / total, 14)
        let last = max(total - CGFloat(screen.rows), 1)
        let y = (bounds.height - height) * CGFloat(first - screen.lines.lowerBound) / last
        NSColor(white: 0.45, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: bounds.maxX - 3, y: y, width: 3, height: height), xRadius: 1.5, yRadius: 1.5).fill()
    }

    private func draw(_ line: TerminalScreen.Line, columns: Int, at y: CGFloat, _ context: CGContext) {
        let cells = line.cells.prefix(columns)
        var column = 0
        while column < cells.count {
            let style = cells[column].style, start = column
            var text = ""
            // Plain letters of one style together; anything else on its own, so a
            // borrowed font cannot push the rest out of line.
            repeat {
                text.append(cells[column].text)
                column += 1
            } while column < cells.count && cells[column].style == style && cells[column].width == 1
                && cells[column].text.isASCII && cells[column - 1].text.isASCII && cells[column - 1].width == 1
            while column < cells.count, cells[column].width == 0 { column += 1 }
            var ink = Self.color(style.ink) ?? Self.ink, paper = Self.color(style.paper)
            if style.inverse { (ink, paper) = (paper ?? NSColor(white: 0.11, alpha: 1), ink) }
            if style.faint { ink = ink.withAlphaComponent(0.6) }
            let x = CGFloat(start) * Self.cell.width
            if let paper {
                paper.setFill()
                NSRect(x: x, y: y, width: CGFloat(column - start) * Self.cell.width, height: Self.cell.height).fill()
            }
            if text.allSatisfy({ $0 == " " }), !style.underline, !style.struck { continue }
            var attributes: [NSAttributedString.Key: Any] = [.font: style.bold ? Self.boldFont : Self.font, .foregroundColor: ink]
            if style.italic { attributes[.obliqueness] = 0.18 }
            if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if style.struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            NSAttributedString(string: text, attributes: attributes).draw(at: NSPoint(x: x, y: y))
        }
    }

    private static func color(_ color: TerminalScreen.Color) -> NSColor? {
        let parts: (red: UInt8, green: UInt8, blue: UInt8)
        switch color {
        case .standard: return nil
        case .palette(let index): parts = terminalPalette(index)
        case .rgb(let red, let green, let blue): parts = (red, green, blue)
        }
        return NSColor(srgbRed: CGFloat(parts.red) / 255, green: CGFloat(parts.green) / 255, blue: CGFloat(parts.blue) / 255, alpha: 1)
    }

    // MARK: Selecting

    private var selected: (from: TerminalScreen.Place, to: TerminalScreen.Place)? {
        guard let selection, selection.from != selection.to else { return nil }
        return (min(selection.from, selection.to), max(selection.from, selection.to))
    }

    private func highlight(_ line: Int, _ marked: (from: TerminalScreen.Place, to: TerminalScreen.Place), _ columns: Int, _ row: Int) {
        guard (marked.from.line...marked.to.line).contains(line) else { return }
        let from = line == marked.from.line ? marked.from.column : 0, to = line == marked.to.line ? marked.to.column : columns
        NSColor(white: 1, alpha: 0.25).setFill()
        NSRect(x: CGFloat(from) * Self.cell.width, y: CGFloat(row) * Self.cell.height,
               width: CGFloat(max(to - from, 0)) * Self.cell.width, height: Self.cell.height).fill(using: .sourceOver)
    }

    private func place(_ event: NSEvent) -> TerminalScreen.Place? {
        guard let screen = feature.screen else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let row = min(max(Int((point.y / Self.cell.height).rounded(.down)), 0), screen.rows - 1)
        return .init(line: top(screen) + row, column: min(max(Int((point.x / Self.cell.width).rounded()), 0), screen.columns))
    }

    override func mouseDown(with event: NSEvent) {
        feature.typing(true)
        window?.makeFirstResponder(self)
        showFocus()
        selection = place(event).map { ($0, $0) }
        if event.clickCount == 2, let at = selection?.from, let cells = feature.screen?[at.line].cells, !cells.isEmpty {
            // The word under the pointer.
            let middle = min(Int(convert(event.locationInWindow, from: nil).x / Self.cell.width), cells.count - 1)
            var (from, to) = (max(middle, 0), max(middle, 0))
            while from > 0, cells[from - 1].text != " " { from -= 1 }
            while to < cells.count, cells[to].text != " " { to += 1 }
            selection = (.init(line: at.line, column: from), .init(line: at.line, column: to))
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from = selection?.from, let to = place(event) else { return }
        selection = (from, to)
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard let screen = feature.screen, !screen.fullScreen else { return }
        scrolled += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / Self.cell.height : event.scrollingDeltaY
        let lines = Int(scrolled)
        guard lines != 0 else { return }
        scrolled -= CGFloat(lines)
        look(back: lines, screen)
    }

    private func look(back lines: Int, _ screen: TerminalScreen) {
        let last = screen.lines.upperBound - screen.rows, next = max(top(screen) - lines, screen.lines.lowerBound)
        anchor = next >= last ? nil : next
        needsDisplay = true
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {     // Escape closes the island, as in Notes.
            if feature.paste != nil { feature.paste = nil } else { window?.cancelOperation(nil) }
            return
        }
        guard feature.paste == nil, let screen = feature.screen else { return }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags.contains(.command) { return super.keyDown(with: event) }
        if event.specialKey == .pageUp || event.specialKey == .pageDown {
            return look(back: event.specialKey == .pageUp ? screen.rows - 1 : 1 - screen.rows, screen)
        }
        if !hasMarkedText(), let key = Self.key(event, flags) { return type(key.bytes(cursorKeys: screen.cursorKeys)) }
        if flags.contains(.control) {
            if let code = event.characters?.unicodeScalars.first?.value, code < 0x20 || code == 0x7F { type([UInt8(code)]) }
            return
        }
        interpretKeyEvents([event])
    }

    private static func key(_ event: NSEvent, _ flags: NSEvent.ModifierFlags) -> TerminalKey? {
        switch event.specialKey {
        case .upArrow: .up
        case .downArrow: .down
        case .leftArrow: flags.contains(.option) ? .wordLeft : .left
        case .rightArrow: flags.contains(.option) ? .wordRight : .right
        case .home: .home
        case .end: .end
        case .delete, .backspace: .delete
        case .deleteForward: .forwardDelete
        case .carriageReturn, .enter, .newline: .enter
        case .tab: .tab
        case .backTab: .backTab
        default: nil
        }
    }

    private func type(_ bytes: [UInt8]) {
        selection = nil
        feature.send(bytes)
        follow()
    }

    /// An app without a menu bar has no Edit menu to supply these.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard focused, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": copySelection()
        case "v": if feature.paste == nil, let text = NSPasteboard.general.string(forType: .string) { feature.pasted(text) }
        case "a":
            if let lines = feature.screen?.lines { selection = (.init(line: lines.lowerBound, column: 0), .init(line: lines.upperBound, column: 0)) }
            needsDisplay = true
        case "k":
            selection = nil
            feature.session?.clear()
            follow()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    private func copySelection() {
        guard let selected, let screen = feature.screen else { return }
        var text = screen.text(from: selected.from, to: selected.to)
        // Empty lines below the last output are not worth copying.
        if selected.to.line >= screen.lines.upperBound { while text.last == "\n" { text.removeLast() } }
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Accents and input methods

    private var composing = ""

    func insertText(_ string: Any, replacementRange: NSRange) {
        composing = ""
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        // The private characters AppKit uses for function keys are not text.
        type(Array(String(String.UnicodeScalarView(text.unicodeScalars.filter { !(0xF700...0xF8FF).contains($0.value) })).utf8))
    }

    override func doCommand(by selector: Selector) {}
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        composing = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    }
    func unmarkText() { composing = "" }
    func hasMarkedText() -> Bool { !composing.isEmpty }
    func markedRange() -> NSRange { composing.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: composing.utf16.count) }
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { 0 }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let screen = feature.screen, let window else { return .zero }
        let place = screen.place
        let box = NSRect(x: CGFloat(place.column) * Self.cell.width, y: CGFloat(place.line - top(screen)) * Self.cell.height,
                         width: Self.cell.width, height: Self.cell.height)
        return window.convertToScreen(convert(box, to: nil))
    }
}
