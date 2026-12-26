import AppKit
import PadCore
import SwiftUI

/// The ruler a timer is set with, slid by two fingers or a drag.
struct TimerRulerControl: NSViewRepresentable {
    let minutes: Int
    let changed: (Int) -> Void
    /// The user takes hold of it.
    let grabbed: () -> Void
    /// And is quite done, the system's momentum included.
    let letGo: () -> Void
    let tick: () -> Void

    func makeNSView(context: Context) -> TimerRulerView { TimerRulerView(minutes: minutes) }

    func updateNSView(_ view: TimerRulerView, context: Context) {
        (view.changed, view.grabbed, view.letGo, view.tick) = (changed, grabbed, letGo, tick)
        view.show(minutes)
    }
}

final class TimerRulerView: NSView {
    /// Between two ticks.
    static let spacing: CGFloat = 10
    private static let fade: CGFloat = 56
    /// No scroll event for this long: the gesture is over.
    private static let quiet = 0.2

    var changed: (Int) -> Void = { _ in }
    var grabbed: () -> Void = {}
    var letGo: () -> Void = {}
    var tick: () -> Void = {}
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private(set) var minutes: Int
    private var slide: RulerSlide
    private var axis = ScrollAxis()
    private var ticks = StepTicks()
    /// A wheel's movement short of a step.
    private var wheel = 0.0
    private var dragX: CGFloat?
    /// Exists only while the ruler moves on its own.
    private(set) var link: CADisplayLink?
    /// Set while it moves because of the user's hand.
    private var byHand = false
    /// `grabbed` was called and `letGo` not yet.
    private var holding = false
    private var ending: DispatchWorkItem?
    private var monitor: Any?

    init(minutes: Int) {
        self.minutes = minutes
        slide = RulerSlide(TimerRuler.place(of: minutes))
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Timer length")
        setAccessibilityMinValue(TimerRuler.minutes.lowerBound)
        setAccessibilityMaxValue(TimerRuler.minutes.upperBound)
    }

    required init?(coder: NSCoder) { nil }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    // MARK: Showing

    /// A time set in another way, by typing or a key.
    func show(_ minutes: Int) {
        guard minutes != self.minutes else { return }
        self.minutes = minutes
        byHand = false
        slide.go(to: TimerRuler.place(of: minutes), at: now, animated: window != nil && !reduceMotion())
        moved()
    }

    /// The place changed, or will by itself.
    private func moved() {
        needsDisplay = true
        if byHand {
            let shown = TimerRuler.minutes(at: slide.place)
            if ticks.shouldTick(step: Int(slide.place.rounded()), at: now) { tick() }
            if shown != minutes {
                minutes = shown
                changed(shown)
                NSAccessibility.post(element: self, notification: .valueChanged)
            }
        }
        if slide.gliding, window != nil {
            guard link == nil else { return }
            link = displayLink(target: self, selector: #selector(frame(_:)))
            link?.add(to: .main, forMode: .common)
        } else {
            link?.invalidate()
            link = nil
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        slide.advance(to: now)
        moved()
    }

    // MARK: Hands

    private func hold() {
        ending?.cancel()
        holding = true
        grabbed()
    }

    /// After a scroll the system may go on sending momentum; it is over when none
    /// has come for a moment.
    private func done(after delay: Double = 0) {
        ending?.cancel()
        guard holding else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, holding else { return }
            holding = false
            letGo()
        }
        ending = work
        if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) } else { work.perform() }
    }

    private func grab(at time: Double) {
        // Caught on the way to a typed time: from here on the hand decides.
        if slide.gliding, !byHand {
            byHand = true
            hold()
        }
        slide.grab(at: time)
        _ = ticks.shouldTick(step: Int(slide.place.rounded()), at: time)
        moved()
    }

    private func move(by points: Double, at time: Double) {
        guard points != 0 else { return }
        hold()
        byHand = true
        slide.move(by: -points / Self.spacing, at: time)
        moved()
    }

    private func release(at time: Double) {
        slide.release(at: time, momentum: !reduceMotion())
        moved()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        dragX = event.locationInWindow.x
        grab(at: event.timestamp)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = dragX else { return }
        dragX = event.locationInWindow.x
        move(by: event.locationInWindow.x - last, at: event.timestamp)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragX != nil else { return }
        dragX = nil
        release(at: event.timestamp)
        done()
    }

    /// A scroll anywhere on the island while the ruler is there. The system's own
    /// momentum is left out: the ruler's ends on a step. `y` counts only for a plain
    /// wheel, up for more.
    func scroll(x: Double, y: Double, phase: NSEvent.Phase, momentum: Bool = false, precise: Bool = true, at time: Double) {
        if momentum { return done(after: Self.quiet) }
        if !precise {
            // A notch is a step, however fast.
            let turn = abs(x) > abs(y) ? -x : y
            if turn != 0, step(up: turn > 0, quiet: Self.quiet), ticks.shouldTick(step: Int(TimerRuler.place(of: minutes).rounded()), at: time) {
                tick()
            }
            return
        }
        if phase.isEmpty {
            // A finer wheel, or one that does not say when it ends.
            wheel += abs(x) > abs(y) ? x / Self.spacing : 0
            let steps = wheel.rounded(.towardZero)
            guard steps != 0 else { return }
            wheel -= steps
            grab(at: time)
            move(by: steps * Self.spacing, at: time)
            slide.release(at: time, momentum: false)
            moved()
            return done(after: Self.quiet)
        }
        if !phase.isDisjoint(with: [.mayBegin, .began]) {
            (axis, wheel) = (ScrollAxis(), 0)
            grab(at: time)
        }
        move(by: axis.take(x: x, y: y), at: time)
        if !phase.isDisjoint(with: [.ended, .cancelled]) {
            release(at: time)
            done(after: Self.quiet)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        guard window != nil else {
            // Gone on its way: it counts as having arrived, without a tick.
            let target = byHand && slide.gliding
            slide.finish()
            link?.invalidate()
            (link, dragX) = (nil, nil)
            if target { minutes = TimerRuler.minutes(at: slide.place) }
            // Not while SwiftUI is taking the view away.
            return DispatchQueue.main.async { [self] in
                if target { changed(minutes) }
                done()
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown]) { [weak self] event in
            guard let self, let window, event.window === window else { return event }
            if event.type == .leftMouseDown {
                // What shows when a button is pressed is what it starts.
                if slide.gliding, byHand, !bounds.contains(convert(event.locationInWindow, from: nil)) {
                    slide.go(to: slide.place.rounded(), at: now, animated: false)
                    moved()
                }
                return event
            }
            // A plain wheel turned up is more, whichever way the system scrolls.
            let flipped = !event.hasPreciseScrollingDeltas && event.isDirectionInvertedFromDevice
            scroll(x: event.scrollingDeltaX, y: event.scrollingDeltaY * (flipped ? -1 : 1), phase: event.phase,
                   momentum: !event.momentumPhase.isEmpty, precise: event.hasPreciseScrollingDeltas, at: event.timestamp)
            return nil
        }
    }

    deinit {
        monitor.map(NSEvent.removeMonitor)
        link?.invalidate()
    }

    // MARK: VoiceOver

    override func accessibilityValue() -> Any? { minutes }
    override func accessibilityValueDescription() -> String? { minutes == 1 ? "1 minute" : "\(minutes) minutes" }
    override func accessibilityPerformIncrement() -> Bool { step(up: true) }
    override func accessibilityPerformDecrement() -> Bool { step(up: false) }

    private func step(up: Bool, quiet: Double = 0) -> Bool {
        let next = TimerRuler.next(minutes, up: up)
        guard next != minutes else { return false }
        if quiet > 0 { _ = ticks.shouldTick(step: Int(TimerRuler.place(of: minutes).rounded()), at: 0) }
        hold()
        show(next)
        changed(next)
        done(after: quiet)
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }

    // MARK: Drawing

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let middle = bounds.midX, reach = Double(middle / Self.spacing) + 2
        let from = max(Int(slide.place - reach), TimerRuler.steps.lowerBound)
        let to = min(Int(slide.place + reach), TimerRuler.steps.upperBound)
        guard from <= to else { return }
        for step in from...to {
            let x = middle + CGFloat(Double(step) - slide.place) * Self.spacing
            // Fades out towards both edges.
            let alpha = min(max((middle - abs(x - middle)) / Self.fade, 0), 1)
            guard alpha > 0 else { continue }
            let major = TimerRuler.isMajor(step: step)
            bar(x: x, width: 1.5, height: major ? 14 : 8, NSColor(white: major ? 0.72 : 0.42, alpha: alpha))
            guard major else { continue }
            let text = NSAttributedString(string: "\(TimerRuler.minutes(step: step))", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor(white: 0.60, alpha: alpha)])
            text.draw(at: NSPoint(x: x - text.size().width / 2, y: 19))
        }
        // The mark, with a little black around it to stand clear of the ticks.
        bar(x: middle, width: 7, height: 18, .black)
        bar(x: middle, width: 3, height: 18, NSColor(white: 1, alpha: 1))
    }

    private func bar(x: CGFloat, width: CGFloat, height: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x - width / 2, y: 0, width: width, height: height),
                     xRadius: min(width / 2, 1.5), yRadius: min(width / 2, 1.5)).fill()
    }
}
