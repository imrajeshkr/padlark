import AppKit
import PadCore
import SwiftUI

/// Sets a timer, shows it running, and asks what next when it is over.
struct TimerView: View {
    @ObservedObject var feature: TimerFeature

    var body: some View {
        if let timer = feature.timer {
            if timer.finished(at: TimerFeature.clock) { finished } else { running(timer) }
        } else {
            setting
        }
    }

    // MARK: Setting

    private var setting: some View {
        VStack(spacing: 0) {
            number.frame(height: 37)
            // The end moves with the clock, a minute at a time.
            TimelineView(.everyMinute) { _ in
                ending(feature.setting.end(from: feature.today()), size: 12)
            }
            Spacer(minLength: 0)
            TimerRulerControl(minutes: feature.setting.minutes, changed: { feature.slid(to: $0) },
                              grabbed: { feature.holdRuler() }, letGo: { feature.giveBack() },
                              tick: { feature.tick() })
                .frame(height: 33)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(TimerSetting.quick, id: \.self) { minutes in
                    button("\(minutes) min") { feature.begin(minutes: minutes) }
                        .accessibilityLabel("Start \(minutes) minutes")
                }
                button("Start", main: true) { feature.begin(minutes: feature.setting.minutes) }
                    .frame(width: 104).padding(.leading, 6)
            }
            .frame(maxWidth: 380)
        }
    }

    /// The digits stay in the middle, over the ruler's mark; the unit hangs beside them.
    private var number: some View {
        let typing = feature.setting.typing
        return Button { feature.beginTyping() } label: {
            Text(verbatim: "\(feature.setting.minutes)").font(.system(size: 35, weight: .light)).monospacedDigit()
                .opacity(typing ? 0 : 1)
                .overlay(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) {
                    Text("min").font(.system(size: 13)).foregroundStyle(Ink.dim).fixedSize()
                        .alignmentGuide(.trailing) { $0[.leading] - 5 }
                }
                .frame(width: 132, height: 37)
        }
        .buttonStyle(TileStyle(fill: typing ? Ink.tile : .clear))
        .accessibilityLabel("Timer length, \(feature.setting.minutes) minutes")
        .accessibilityHint("Type a number of minutes")
        .overlay {
            // Cut to the tile, so that a selection fills its height.
            if typing { MinutesField(feature: feature).frame(width: 72, height: 42).frame(height: 37).clipped() }
        }
    }

    // MARK: Running

    private func running(_ timer: Countdown) -> some View {
        // Draws with the sign beside the notch, and not at all while paused.
        TimelineView(SecondChanges(clock: feature.time(of: timer), perSecond: 1)) { _ in runningNow(timer) }
    }

    private func runningNow(_ timer: Countdown) -> some View {
        let full = timer.room(for: TimerFeature.more, most: TimerFeature.most, at: TimerFeature.clock) == 0
        return HStack(spacing: 24) {
            dial(timer).frame(width: 122, height: 122)
            VStack(alignment: .leading, spacing: 14) {
                if let end = feature.endDate {
                    ending(end, size: 15)
                } else {
                    Text("Paused").font(.system(size: 15)).foregroundStyle(Ink.dim)
                }
                HStack(spacing: 6) {
                    button(timer.paused ? "Resume" : "Pause", main: timer.paused) { feature.act() }
                    button("+5 min") { feature.extend() }.accessibilityLabel("Add 5 minutes")
                        .disabled(full).opacity(full ? 0.4 : 1)
                    button("Cancel") { feature.cancel() }
                }
                .frame(width: 228)
            }
        }
    }

    private func dial(_ timer: Countdown) -> some View {
        let left = timer.remaining(at: TimerFeature.clock)
        let text = clockText(left.rounded(.up))
        return ProgressRing(fraction: 1 - left / timer.total, line: 6)
            .overlay(Text(verbatim: text).font(.system(size: text.count > 5 ? 23 : 30, weight: .light)).monospacedDigit())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Time left")
            .accessibilityValue(text)
    }

    // MARK: Finished

    private var finished: some View {
        HStack(spacing: 24) {
            ProgressRing(fraction: 1, line: 6)
                .overlay(Image(systemName: "bell.fill").font(.system(size: 28)))
                .frame(width: 122, height: 122)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Text("Time's up").font(.system(size: 20, weight: .medium))
                HStack(spacing: 6) {
                    button("+5 min") { feature.extend() }.accessibilityLabel("Start 5 more minutes")
                    button("Done", main: true) { feature.cancel() }
                }
                .frame(width: 180)
            }
        }
    }

    // MARK: Pieces

    private func ending(_ end: Double, size: CGFloat) -> some View {
        (Text("ends at ").foregroundStyle(Ink.dim)
            + Text(Date(timeIntervalSince1970: end), format: .dateTime.hour().minute()))
            .font(.system(size: size)).monospacedDigit().lineLimit(1)
    }

    private func button(_ title: String, main: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: main ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(main ? Color.black : Ink.text)
                .frame(maxWidth: .infinity).frame(height: 29)
        }
        .buttonStyle(TileStyle(fill: main ? Ink.text : Ink.tile))
    }
}

/// A rounded tile that lightens under the pointer and gives a little when pressed.
private struct TileStyle: ButtonStyle {
    let fill: Color

    func makeBody(configuration: Configuration) -> some View { Face(fill: fill, configuration: configuration) }

    private struct Face: View {
        let fill: Color
        let configuration: ButtonStyleConfiguration
        @State private var over = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .background(shape.fill(fill).overlay(shape.fill(Color(white: 1, opacity: over ? 0.10 : 0))))
                .contentShape(shape)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.easeOut(duration: 0.12), value: over)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { over = $0 }
        }
    }
}

/// The minutes while they are typed. It is there only after a click on the number,
/// and gives the keyboard back however it goes away.
private struct MinutesField: NSViewRepresentable {
    let feature: TimerFeature

    func makeCoordinator() -> Coordinator { Coordinator(feature) }

    func makeNSView(context: Context) -> Field {
        // With Reduce Motion a change of size makes the view anew: carry on in it.
        let old = feature.field as? Field
        let field = Field(string: old?.currentEditor()?.string ?? "\(feature.setting.minutes)")
        field.selection = old?.currentEditor()?.selectedRange
        feature.field = field
        (field.isBordered, field.drawsBackground, field.focusRingType) = (false, false, .none)
        field.font = .monospacedDigitSystemFont(ofSize: 35, weight: .light)
        field.textColor = NSColor(white: 0.92, alpha: 1)
        field.alignment = .center
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        // Only the one in use: another may have taken its place.
        field.gone = { [weak feature, weak field] in if let field, feature?.field === field { feature?.endTyping() } }
        field.setAccessibilityLabel("Minutes")
        return field
    }

    func updateNSView(_ field: Field, context: Context) {}

    final class Field: NSTextField {
        var gone: () -> Void = {}
        /// Nil selects everything.
        var selection: NSRange?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(resigned), name: NSWindow.didResignKeyNotification,
                                                   object: window)
            // Once SwiftUI has placed it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.window?.makeFirstResponder(self)
                guard let editor = currentEditor() as? NSTextView else { return }
                editor.insertionPointColor = .white
                editor.selectedTextAttributes = [.backgroundColor: NSColor(white: 0.38, alpha: 1)]
                if let selection { editor.selectedRange = selection } else { editor.selectAll(nil) }
            }
        }

        override func viewWillMove(toWindow window: NSWindow?) {
            super.viewWillMove(toWindow: window)
            // Kept until then, to tell whether it is still the one in use.
            if window == nil, self.window != nil { DispatchQueue.main.async { self.gone() } }
        }

        /// The user went to another window.
        @objc private func resigned() { gone() }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private let feature: TimerFeature

        init(_ feature: TimerFeature) { self.feature = feature }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let clean = feature.setting.type(field.stringValue)
            if field.stringValue != clean { put(clean, in: field) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                // Nothing typed: nothing to start.
                if textView.string.isEmpty { feature.endTyping(cancel: true) } else { feature.begin(minutes: feature.setting.minutes) }
            case #selector(NSResponder.cancelOperation(_:)): feature.endTyping(cancel: true)
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveRight(_:)): step(up: true, control)
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveLeft(_:)): step(up: false, control)
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
            default: return false
            }
            return true
        }

        private func step(up: Bool, _ field: NSControl) {
            feature.setting.step(up: up)
            put("\(feature.setting.minutes)", in: field)
            field.currentEditor()?.selectAll(nil)
        }

        private func put(_ text: String, in field: NSControl) {
            if let editor = field.currentEditor() { editor.string = text } else { field.stringValue = text }
        }
    }
}
