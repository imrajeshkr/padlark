import CoreGraphics
import Foundation
import PadCore

/// Sends keys, marked so InputGuard lets them by.
enum Keyboard {
    static let marker: Int64 = 0x5041_444C   // "PADL"
    private static let source = CGEventSource(stateID: .privateState)

    static func post(_ code: UInt16, down: Bool, flags: UInt64) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = CGEventFlags(rawValue: flags)
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.post(tap: .cghidEventTap)
    }

    private static let lock = NSLock()
    private static var real: UInt64 = 0
    private static var held = false

    /// The modifiers the user holds, from the last real event the tap saw. The
    /// system's state tables are wrong here on some Macs.
    static var userFlags: UInt64 { lock.withLock { real } }
    static func setUserFlags(_ flags: UInt64) { lock.withLock { real = flags } }

    /// Whether the activation keys are held, as the event tap last saw it.
    static var padHeld: Bool { lock.withLock { held } }
    static func setPadHeld(_ value: Bool) { lock.withLock { held = value } }

    /// Whether the user holds this modifier key.
    static func isDown(_ code: UInt16) -> Bool {
        let flags = userFlags
        return Modifier.command.flagsShow(code, in: flags) || Modifier.control.flagsShow(code, in: flags)
    }

    static func tap(_ stroke: KeyStroke) {
        // The system shortcuts for desktops want Control itself to go down,
        // unless the user already holds it.
        let control = stroke.flags & KeyStroke.control != 0 && !Modifier.control.isDown(isDown)
            ? Modifier.control.freeKey(isDown: isDown) : nil
        if let control { post(control, down: true, flags: Modifier.control.flags(pressing: control, held: userFlags)) }
        post(stroke.code, down: true, flags: stroke.flags)
        post(stroke.code, down: false, flags: stroke.flags)
        if let control { post(control, down: false, flags: Modifier.control.flags(releasingWhileHeld: userFlags)) }
    }

    /// Lets go of any Command key left down by an earlier run that was killed.
    static func releaseStuckCommand() {
        let command = Modifier.command
        // By key state only: a stray key shows in the flags just like a held one,
        // and a key-up for a key the user is holding costs one re-press.
        for key in [command.left, command.right] where !CGEventSource.keyState(.hidSystemState, key: key) {
            post(key, down: false, flags: command.flags(releasingWhileHeld: userFlags))
        }
    }

    /// Types text whatever the layout, with no modifiers, so a held pad key does not apply.
    static func type(_ text: String) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return }
            let units = Array(text.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
        }
    }

    static func scroll(vertical: Int32, horizontal: Int32) {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: vertical, wheel2: horizontal, wheel3: 0) else { return }
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.post(tap: .cghidEventTap)
    }
}
