import AppKit
import Combine
import PadCore
import SwiftUI

/// A few plain-text notes, saved as they are typed.
final class NotesFeature: IslandFeature, ObservableObject {
    /// Typing is on disk within this long.
    private static let saveDelay = 0.6

    let id = "notes"
    @Published private(set) var book = NoteBook()
    @Published private(set) var problem: String?
    /// Asking whether to delete the note on show.
    @Published var asking = false
    private let store: Keeper<NoteBook>
    private var closing: AnyCancellable?
    private weak var model: IslandModel?

    var tool: IslandTool? {
        IslandTool(id: id, title: "Notes", symbol: "note.text") { [self] in AnyView(NotesView(feature: self)) }
    }

    init(directory: URL = .applicationSupportDirectory.appending(path: "Padlark")) {
        store = Keeper(directory.appending(path: "notes.json"))
        store.tell = { [weak self] in if self?.problem != $0 { self?.problem = $0 } }
    }

    func start(_ model: IslandModel) {
        self.model = model
        if !store.loaded { book = store.load() ?? NoteBook() }
        closing = model.$open.dropFirst().sink { [weak self] open in
            guard !open else { return }
            self?.asking = false
            self?.store.save()
        }
    }

    /// Also when the app quits.
    func stop() {
        closing = nil
        store.save()
    }

    func edit(_ text: String) {
        if text != book.current.text { change { $0.edit(text) } }
    }

    func select(_ id: UUID) { change { $0.select(id) } }
    func add() { change { $0.add() } }

    func delete(confirmed: Bool = false) {
        if confirmed || book.current.isBlank { change { $0.deleteCurrent() } } else { asking = true }
    }

    func typing(_ on: Bool) { model?.typing(on) }

    /// Fills the notes without a file, for rendering.
    func preview(_ texts: [String], asking: Bool = false, problem: String? = nil) {
        for text in texts {
            book.add()
            book.edit(text)
        }
        (self.asking, self.problem) = (asking, problem)
    }

    private func change(_ edit: (inout NoteBook) -> Void) {
        var next = book
        edit(&next)
        if asking { asking = false }
        guard next != book else { return }
        book = next
        // A crash loses a moment's typing at most.
        store.keep(next, within: Self.saveDelay)
    }
}

struct NotesView: View {
    @ObservedObject var feature: NotesFeature

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 4) {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(feature.book.notes) { row($0) }
                    }
                    .padding(.bottom, 8)
                }
                .mask(EdgeFade(axis: .vertical))
                HStack(spacing: 4) {
                    button("plus", "New note") { feature.add() }
                    button("trash", "Delete note") { feature.delete() }
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 116)
            page
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ note: Note) -> some View {
        let shown = note.id == feature.book.selected
        return Button { feature.select(note.id) } label: {
            Text(verbatim: note.title).font(.system(size: 12)).lineLimit(1)
                .foregroundStyle(shown ? Ink.text : Ink.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(shown ? Color(white: 0.24) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown ? .isSelected : [])
    }

    private func button(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).frame(width: 26, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(Pressable())
        .help(title)
        .accessibilityLabel(title)
    }

    private var page: some View {
        VStack(spacing: 0) {
            if let problem = feature.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(Ink.dim).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 11).padding(.top, 8)
            }
            ZStack(alignment: .topLeading) {
                NoteText(note: feature.book.current, edit: feature.edit, typing: feature.typing)
                if feature.book.current.text.isEmpty {
                    Text("Click to write").font(.system(size: 13)).foregroundStyle(Ink.dim)
                        .padding(.leading, 11).padding(.top, 8).allowsHitTesting(false)
                }
            }
            .opacity(feature.asking ? 0.25 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.11)))
        .overlay {
            if feature.asking {
                VStack(spacing: 8) {
                    Text("Delete this note?").font(.system(size: 12, weight: .medium))
                    HStack(spacing: 8) {
                        SmallButton("Delete") { feature.delete(confirmed: true) }
                        SmallButton("Keep") { feature.asking = false }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.11, opacity: 0.85)))
            }
        }
    }
}

/// The text itself. It asks for the keyboard only when clicked.
struct NoteText: NSViewRepresentable {
    let note: Note
    let edit: (String) -> Void
    let typing: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let text = NoteTextView(frame: .zero)
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.font = .systemFont(ofSize: 13)
        text.textColor = NSColor(white: 0.92, alpha: 1)
        text.insertionPointColor = .white
        text.selectedTextAttributes = [.backgroundColor: NSColor(white: 0.38, alpha: 1)]
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        // As typed: no curly quotes or dashes.
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.setAccessibilityLabel("Note")
        text.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NoteTextView else { return }
        text.typing = typing
        context.coordinator.edit = edit
        context.coordinator.show(note, in: text)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var shown: UUID?
        var edit: (String) -> Void = { _ in }
        let undo = UndoManager()

        func show(_ note: Note, in text: NSTextView) {
            let switched = shown != note.id
            guard switched || (text.string != note.text && !text.hasMarkedText()) else { return }
            shown = note.id
            text.breakUndoCoalescing()
            text.string = note.text
            // The steps so far belong to the text that was here before.
            undo.removeAllActions()
            if switched { text.scrollToBeginningOfDocument(nil) }
        }

        func textDidChange(_ notification: Notification) {
            if let text = notification.object as? NSTextView { edit(text.string) }
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }
    }
}

final class NoteTextView: NSTextView {
    var typing: (Bool) -> Void = { _ in }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        typing(true)
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    /// Another view took its place: the keyboard goes back.
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil, self.window != nil {
            let typing = typing
            DispatchQueue.main.async { typing(false) }
        }
    }

    /// Escape closes the island rather than offering completions.
    override func cancelOperation(_ sender: Any?) { window?.cancelOperation(sender) }

    /// An app without a menu bar has no Edit menu to supply these.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "x"): cut(nil)
        case (.command, "c"): copy(nil)
        case (.command, "v"): pasteAsPlainText(nil)
        case (.command, "a"): selectAll(nil)
        case (.command, "z"): undoManager?.undo()
        case ([.command, .shift], "z"): undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
