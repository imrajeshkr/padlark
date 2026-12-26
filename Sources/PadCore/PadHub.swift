import Foundation

/// The pad's state, shared by the trackpad thread (frames) and the event tap
/// thread (clicks). Frames are applied as they arrive, so a lift is known to the
/// click that follows it.
public final class PadHub: @unchecked Sendable {
    public struct Click: Equatable, Sendable {
        public let swallow: Bool
        /// The click arrived while the finger might still have been lifting.
        public let waited: Bool
        /// The slider the press took.
        public var grabbed: Edge? = nil
        /// The button the press fired.
        public var button: Action? = nil
        public var buttonIndex: Int? = nil
    }

    private let condition = NSCondition()
    private var bank = PadBank()
    private var filter = TapClickFilter()
    private var touches: [Int: [Touch]] = [:]
    private var active = false
    private var buttons: [Action] = []
    private var widths: [Double] = []
    private var sliders = SliderConfig.standard
    /// When and where the finger on each trackpad landed, and whether it has moved since.
    private var landings: [Int: (time: Double, x: Double, y: Double, moved: Bool)] = [:]

    public init() {}

    private func locked<T>(_ body: () -> T) -> T {
        condition.lock()
        defer { condition.unlock() }
        return body()
    }

    public func setActive(_ value: Bool) { locked { active = value } }
    public func setButtons(_ value: [Action], widths custom: [Double] = []) {
        locked { (buttons, widths) = (value, ButtonRow.widths(count: value.count, custom: custom)) }
    }

    public func setSliders(_ value: SliderConfig) { locked { sliders = value } }

    /// Text for the log when fingers land, join or lift; nil while nothing changes.
    private func describe(_ frame: [Touch], before: Int) -> String? {
        guard frame.count != before else { return nil }
        guard let touch = frame.first else { return "lift" }
        if before > 0 { return "fingers \(before) -> \(frame.count)" }
        let zone = sliders.isInRow(touch.y) ? "button row"
            : SliderEngine.zone(of: touch, sliders)?.rawValue ?? "middle"
        return String(format: "land x=%.2f y=%.2f zone=%@ fingers=%d pad=%@", touch.x, touch.y, zone, frame.count,
                      active ? "on" : "off")
    }

    /// Forgets every finger: a device that went away never reports its lift.
    public func reset() {
        locked {
            (bank, filter, touches, landings) = (PadBank(), TapClickFilter(), [:], [:])
            condition.broadcast()
        }
    }

    public var allTouches: [Touch] { locked { touches.values.flatMap { $0 } } }

    /// Every finger down, each with the pad it is on.
    public var fingers: [(key: FingerKey, touch: Touch)] {
        locked {
            touches.flatMap { device, down in down.map { (FingerKey(device: device, id: $0.id), $0) } }
        }
    }

    public func frame(device: Int, _ frame: [Touch], at time: Double, aspect: Double = 1) -> (steps: [Step], button: Action?, stroke: [Point]?, fingers: String?, buttonIndex: Int?) {
        locked {
            let fingers = describe(frame, before: touches[device]?.count ?? 0)
            touches[device] = frame
            track(device, frame, at: time)
            let result = bank.feed(device: device, frame, at: time, active: active, widths: widths,
                                   sliders: sliders, aspect: aspect)
            if result.button != nil { filter.buttonTapped(at: time) }
            condition.broadcast()
            return (result.steps, result.button.map { buttons[$0] }, result.stroke, fingers, result.button)
        }
    }

    /// The slider a finger currently belongs to, for showing it.
    public var owned: Edge? {
        locked { touches.first { !$0.value.isEmpty }.flatMap { bank.owned(device: $0.key) } }
    }

    private func track(_ device: Int, _ frame: [Touch], at time: Double) {
        guard frame.count == 1, let touch = frame.first else {
            landings[device] = nil
            return
        }
        if let landing = landings[device] {
            let limit = TapRecognizer.maxMovement
            if abs(touch.x - landing.x) > limit || abs(touch.y - landing.y) > limit { landings[device]?.moved = true }
        } else {
            landings[device] = (time, touch.x, touch.y, false)
        }
    }

    /// A finger that landed just now and has not moved could be a tap whose lift
    /// is still on its way.
    private func mayBeTapping(at time: Double) -> Bool {
        bank.hasPendingTap(at: time)
            || landings.values.contains { !$0.moved && time - $0.time <= TapRecognizer.maxDuration }
    }

    /// The button under a press: one finger that landed on the button row and is
    /// still on it, not sliding. Tap slack applies, so a press and a tap agree.
    private func pressedButton() -> Int? {
        let down = touches.filter { !$0.value.isEmpty }
        guard active, down.count == 1, let pad = down.first, pad.value.count == 1,
              let landing = landings[pad.key], bank.owned(device: pad.key) == nil,
              abs(pad.value[0].x - landing.x) <= TapRecognizer.maxMovement,
              sliders.isInRow(landing.y, slack: TapRecognizer.slack),
              sliders.isInRow(pad.value[0].y, slack: TapRecognizer.slack) else { return nil }
        return ButtonRow.index(at: landing.x, widths: widths)
    }

    /// The one finger on the pads, if it is where a press takes a side slider.
    private func grab() -> Edge? {
        let down = touches.filter { !$0.value.isEmpty }
        guard active, down.count == 1, let pad = down.first, pad.value.count == 1 else { return nil }
        let x = pad.value[0].x
        // On the button row only a finger already sliding keeps the press from
        // the app; otherwise it stays a click.
        if sliders.isInRow(pad.value[0].y) { return bank.owned(device: pad.key) }
        let edge: Edge? = x <= SliderEngine.grabWidth ? .left : x >= 1 - SliderEngine.grabWidth ? .right : nil
        guard let edge, sliders.travel[edge] != nil, bank.grab(device: pad.key, edge) else { return nil }
        return edge
    }

    /// A trackpad click can overtake the lift that made it, so while the finger
    /// might be tapping this waits up to `patience` seconds for that lift. A click
    /// with a finger still down is a physical press.
    public func mouseDown(fromTrackpad: Bool, button mouseButton: Int = 0, now: () -> Double,
                          patience: TimeInterval = 0.04) -> Click {
        locked {
            var waited = false
            let deadline = Date(timeIntervalSinceNow: patience)
            while fromTrackpad, mayBeTapping(at: now()) {
                waited = true
                if !condition.wait(until: deadline) { break }
            }
            let pressed = fromTrackpad ? pressedButton() : nil
            let button = pressed.map { buttons[$0] }
            let grabbed = fromTrackpad && button == nil ? grab() : nil
            let swallow = filter.mouseDown(at: now(), fromTrackpad: fromTrackpad,
                                           fingersDown: touches.values.contains { !$0.isEmpty },
                                           grabbed: grabbed != nil || button != nil, button: mouseButton)
            // A press is neither a tap nor a drawing, so the lift fires nothing.
            if grabbed != nil || button != nil || !swallow { bank.cancelTaps() }
            return Click(swallow: swallow, waited: waited, grabbed: grabbed, button: button, buttonIndex: pressed)
        }
    }

    public func mouseUp(button: Int = 0) -> Bool { locked { filter.mouseUp(button: button) } }

    public func isSwallowing(button: Int) -> Bool { locked { filter.isSwallowing(button: button) } }
}
