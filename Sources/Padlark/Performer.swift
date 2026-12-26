import Foundation
import PadCore

/// Runs actions and haptic ticks off the main thread, which the event tap needs free.
final class Performer {
    private let switcher = AppSwitcher()
    private let seeker = TrackSeeker.shared
    private var keyCodes = KeyCodes()
    private lazy var actions: [SliderFunction: SliderAction] = [
        .volume: VolumeAction(),
        .brightness: LevelAction(name: "Brightness", level: DisplayServicesBrightness()),
        .keyboardBrightness: LevelAction(name: "Keyboard", level: KeyboardBacklight()),
        .scroll: ScrollAction(),
        .zoom: keyAction(.zoom),
        .tabs: keyAction(.tabs),
        .desktops: keyAction(.desktops),
        .undoRedo: keyAction(.undoRedo),
    ]
    private let runner = ActionRunner()
    private let haptics: Haptics = MultitouchHaptics()
    private let worker = DispatchQueue(label: "local.padlark.actions", qos: .userInteractive)
    private let lock = NSLock()
    private var queue = StepQueue()
    private var sliders = Sliders()
    private var haptic = true
    private var latestGesture = 0

    /// Called on the main thread with the text for the indicator.
    var onDone: ((String) -> Void)?

    init() {
        seeker.onDone = { [weak self] in self?.report($0) }
        runner.onDone = { [weak self] in self?.report($0) }
    }

    private func keyAction(_ function: SliderFunction) -> KeyAction {
        KeyAction(function: function) { [unowned self] in lock.withLock { keyCodes } }
    }

    func apply(_ layout: Layout, haptics: Bool) {
        lock.withLock { (sliders, haptic) = (layout.sliders, haptics) }
    }

    func apply(_ codes: KeyCodes) {
        lock.withLock { keyCodes = codes }
    }

    /// The current gesture; read it before computing the steps passed to `perform`.
    var gesture: Int { switcher.generation }

    /// Feedback for a press that took a slider.
    func grabbed() {
        worker.async { [self] in tick() }
    }

    /// Called on the main thread when an action moves to another track.
    var onSkip: () -> Void = {}

    func press(_ action: Action) {
        if action.kind == .next || action.kind == .previous { DispatchQueue.main.async { [self] in onSkip() } }
        worker.async { [self] in
            if action.kind == Action.Kind.none {
                note("button has no action")
                return
            }
            tick()
            runner.perform(action, codes: lock.withLock { keyCodes })
        }
    }

    /// Returns the steps taken up. The track slider's are not: `Scrubbing`
    /// follows that finger itself.
    @discardableResult
    func perform(_ all: [Step], gesture: Int) -> [Step] {
        var steps: [Step] = []
        guard lock.withLock({
            steps = all.filter { sliders[$0.edge].function != .trackPosition }
            if !steps.isEmpty { latestGesture = gesture }
            return queue.add(steps)
        }) else { return steps }
        worker.async { [self] in
            let (pending, sliders, gesture) = lock.withLock { (queue.drain(), self.sliders, latestGesture) }
            for (edge, count) in pending {
                note("slider \(edge.rawValue) \(sliders[edge].function.rawValue) count=\(count)")
                switch sliders[edge].function {
                case .apps: switcher.step(count, generation: gesture)   // the switcher is its own indicator
                case .trackPosition: break   // never queued
                case let function:
                    if let text = actions[function]?.step(count, on: edge) { report(text) }
                }
            }
            if !pending.isEmpty { tick() }
        }
        return steps
    }

    /// Lets go of anything held for the gesture. Safe to call on quit: it never
    /// waits for the action queues.
    func endGesture() {
        switcher.end()
    }

    private func tick() {
        if lock.withLock({ haptic }) { note("haptic result=\(haptics.tick())") }
    }

    private func report(_ text: String) {
        DispatchQueue.main.async { [self] in onDone?(text) }
    }
}
