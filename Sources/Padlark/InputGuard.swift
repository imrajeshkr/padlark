import AppKit
import PadCore

/// Watches the activation keys, holds the pointer and filters clicks. Main thread only.
final class InputGuard {
    private var activation = Activation()
    private var anchor: CGPoint?
    private var swallowedMoves = 0
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watchdog: Timer?
    /// `keyReleased` is true when the pad went off because the user let go of the
    /// activation key, and for no other reason.
    var onChange: ((_ active: Bool, _ keyReleased: Bool) -> Void)?
    /// The permission was revoked and the tap is gone; call `start` until it succeeds.
    var onLost: (() -> Void)?
    /// Return true to keep the event from apps. `button` is 0 left, 1 right.
    var onMouseDown: ((_ button: Int, _ subtype: Int64, _ pressure: Double) -> Bool)?
    var onMouseUp: ((_ button: Int) -> Bool)?
    /// True while that button's down was swallowed.
    var isSwallowing: ((_ button: Int) -> Bool)?
    private var recorder: ((KeyStroke?, String) -> Void)?

    /// Takes the next key press for itself; Esc or `cancelRecording` gives nil.
    /// Here rather than in the settings window, so system shortcuts can be recorded.
    func record(_ done: @escaping (KeyStroke?, String) -> Void) {
        cancelRecording()
        if tap == nil { done(nil, "") } else { recorder = done }
    }

    func cancelRecording() {
        let done = recorder
        recorder = nil
        done?(nil, "")
    }

    var keys: ActivationKeys {
        get { activation.keys }
        set {
            activation.keys = newValue
            apply("activation keys changed")
        }
    }

    var active: Bool { anchor != nil }

    var paused = false {
        didSet { release("pause \(paused)") }
    }

    /// False until the permission is granted; safe to call again.
    func start() -> Bool {
        if tap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .mouseMoved, .leftMouseDragged, .rightMouseDragged,
                                    .otherMouseDragged, .leftMouseDown, .leftMouseUp, .rightMouseDown,
                                    .rightMouseUp, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            Unmanaged<InputGuard>.fromOpaque(context!).takeUnretainedValue().handle(type, event)
        }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        // Common modes, so it also runs while a menu is open.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
        return true
    }

    /// After sleep or unlock the system may have left the tap switched off.
    func wake() {
        // With the key still down, releasing would also forget that a shortcut
        // blocked the pad; a lost release shows on the next pointer event.
        if !activation.held { release("wake") }
        if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Lets go of the pointer, whatever the keys say.
    func release(_ reason: String, keyReleased: Bool = false) {
        activation.reset()
        apply(reason, keyReleased: keyReleased)
    }

    private func check() {
        if !AXIsProcessTrusted() { tearDown() }
    }

    /// An active tap without permission can stall all input, so drop it entirely.
    private func tearDown() {
        cancelRecording()
        release("permission lost")
        watchdog?.invalidate()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        (tap, source, watchdog) = (nil, nil, nil)
        onLost?()
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        // Keys Padlark sends for its own actions must not count as the user's.
        if event.getIntegerValueField(.eventSourceUserData) == Keyboard.marker { return pass }
        // Pointer, click and scroll events carry the modifiers as they are now.
        let pointerEvents: Set<CGEventType> = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                               .leftMouseDown, .rightMouseDown, .scrollWheel]
        if activation.held, pointerEvents.contains(type), activation.keys.released(accordingTo: event.flags.rawValue) {
            note(String(format: "release seen on event type=%d flags=0x%llx", type.rawValue, event.flags.rawValue))
            Keyboard.setUserFlags(event.flags.rawValue)
            release("event flags without the activation key", keyReleased: true)
        }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            note("tap disabled type=\(type.rawValue)")
            Keyboard.setUserFlags(0)
            release("tap disabled")   // the key-up may have been missed
            if !AXIsProcessTrusted() {
                tearDown()
            } else if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        case .flagsChanged:
            // Before anything that sends keys in response.
            Keyboard.setUserFlags(event.flags.rawValue)
            if !paused {
                let buttonDown = [CGMouseButton.left, .right, .center]
                    .contains { CGEventSource.buttonState(.hidSystemState, button: $0) }
                activation.flagsChanged(event.flags.rawValue, buttonDown: buttonDown)
            }
            // Modifier bits only.
            note(String(format: "flags=0x%llx held=%d active=%d paused=%d", event.flags.rawValue,
                        activation.held ? 1 : 0, activation.active ? 1 : 0, paused ? 1 : 0))
            apply("flags", keyReleased: !paused && activation.keys.released(accordingTo: event.flags.rawValue))
        case .keyDown:
            if let done = recorder {
                recorder = nil
                let stroke = recordedStroke(event)
                // Outside the tap callback: this updates the UI.
                DispatchQueue.main.async { done(stroke?.0, stroke?.1 ?? "") }
                // Recorded with the pad key held: a shortcut, like any other key.
                activation.keyPressed()
                apply("key recorded")
                return nil
            }
            activation.keyPressed()
            apply("another key pressed")
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            // A drag belonging to a swallowed press must not reach apps either.
            if type == .leftMouseDragged, isSwallowing?(0) == true, anchor == nil { return nil }
            if type == .rightMouseDragged, isSwallowing?(1) == true, anchor == nil { return nil }
            if let anchor {
                // Swallow the move, and put the pointer back if it moved anyway.
                CGWarpMouseCursorPosition(anchor)
                CGAssociateMouseAndMouseCursorPosition(0)
                swallowedMoves += 1
                return nil
            }
        default:
            if type == .leftMouseDown || type == .rightMouseDown,
               onMouseDown?(type == .leftMouseDown ? 0 : 1, event.getIntegerValueField(.mouseEventSubtype),
                            event.getDoubleValueField(.mouseEventPressure)) == true { return nil }
            if type == .leftMouseUp || type == .rightMouseUp,
               onMouseUp?(type == .leftMouseUp ? 0 : 1) == true { return nil }
            if active {
                event.flags = CGEventFlags(rawValue: activation.keys.stripped(from: event.flags.rawValue))
            }
        }
        return pass
    }

    private func recordedStroke(_ event: CGEvent) -> (KeyStroke, String)? {
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if code == 53 { return nil }   // Esc
        // Command, Shift, Control, Option, then what arrow and function keys carry.
        let flags = event.flags.rawValue & KeyStroke.storable
        // Without Shift, so ⇧4 reads "4" rather than "$".
        let typed = NSEvent(cgEvent: event)?.characters(byApplyingModifiers: [])
        return (KeyStroke(code, flags), KeyStroke(code, flags).label(typed: typed))
    }

    private func apply(_ reason: String, keyReleased: Bool = false) {
        Keyboard.setPadHeld(activation.held)
        if activation.active, anchor == nil {
            anchor = CGEvent(source: nil)?.location ?? .zero
            swallowedMoves = 0
            let held = CGAssociateMouseAndMouseCursorPosition(0)
            note("pad on (\(reason)) pointer hold result=\(held.rawValue)")
            onChange?(true, false)
        } else if !activation.active, let start = anchor {
            let now = CGEvent(source: nil)?.location ?? .zero
            note(String(format: "pad off (%@) drift=%.1f movesSwallowed=%d", reason,
                        hypot(now.x - start.x, now.y - start.y), swallowedMoves))
            CGAssociateMouseAndMouseCursorPosition(1)
            anchor = nil
            onChange?(false, keyReleased)
        }
    }
}
