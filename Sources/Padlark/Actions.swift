import AppKit
import CoreAudio
import AudioToolbox
import PadCore

/// What a slider step does. Called on the performer's queue.
protocol SliderAction {
    /// `count` steps at once; negative is down or left.
    /// Returns what the indicator should show, or nil if nothing could be done.
    func step(_ count: Int, on edge: Edge) -> String?
}

private func percent(_ name: String, _ value: Float) -> String {
    "\(name) \(Int((value * 100).rounded()))%"
}

/// Presses the keyboard's media key. NX_KEYTYPE_* codes.
func pressMediaKey(_ code: Int) {
    for (state, flags) in [(0xA, 0xA00), (0xB, 0xB00)] {   // down, up
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(flags)),
                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                           data1: code << 16 | state << 8, data2: -1)?
            .cgEvent?.post(tap: .cghidEventTap)
    }
}

private let stepSize: Float = 1.0 / 16

struct VolumeAction: SliderAction {
    func step(_ count: Int, on edge: Edge) -> String? {
        guard let device = Self.outputDevice(), let volume = Self.volume(of: device) else {
            note("volume unreadable")
            return nil
        }
        var value = min(max(volume + Float(count) * stepSize, 0), 1)
        var address = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float>.size), &value)
        note(String(format: "volume %.2f -> %.2f status=%d", volume, value, status))
        if count > 0 {
            var mute: UInt32 = 0
            var muteAddress = Self.address(kAudioDevicePropertyMute)
            AudioObjectSetPropertyData(device, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &mute)
        }
        return percent("Volume", value)
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func outputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    static func volume(of device: AudioDeviceID) -> Float? {
        var value: Float = 0
        var size = UInt32(MemoryLayout<Float>.size)
        var address = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}

struct LevelAction: SliderAction {
    let name: String
    let level: Level

    func step(_ count: Int, on edge: Edge) -> String? {
        guard let value = level.value else {
            note("\(name) unreadable")
            return "\(name) unavailable"
        }
        let next = min(max(value + Float(count) * stepSize, 0), 1)
        let done = level.set(next)
        if done { NotificationCenter.default.post(name: .padlarkLevelChanged, object: name) }
        note(String(format: "%@ %.2f -> %.2f ok=%d", name, value, next, done ? 1 : 0))
        return done ? percent(name, next) : "\(name) unavailable"
    }
}

struct ScrollAction: SliderAction {
    private let pixelsPerStep = 40

    func step(_ count: Int, on edge: Edge) -> String? {
        let amount = Int32(count * pixelsPerStep)
        // Positive wheel values scroll up and left.
        Keyboard.scroll(vertical: edge == .bottom ? 0 : amount, horizontal: edge == .bottom ? -amount : 0)
        return "Scroll"
    }
}

/// Zoom, tabs, desktops and undo/redo: one key press per step.
struct KeyAction: SliderAction {
    let function: SliderFunction
    /// Read on the performer's queue.
    let codes: () -> KeyCodes

    func step(_ count: Int, on edge: Edge) -> String? {
        guard let stroke = KeyStroke.step(function, forward: count > 0, codes: codes()) else { return nil }
        for _ in 0..<abs(count) { Keyboard.tap(stroke) }
        return "\(function.title) \(count > 0 ? "▶︎" : "◀︎")"
    }
}

/// Holds Command while stepping with Tab; releasing it selects the app. `end` may
/// be called from any thread and never waits on anything slow.
final class AppSwitcher {
    private let lock = NSLock()
    private var state = SwitcherState()

    /// Read before computing steps, and pass to `step` with them.
    var generation: Int { lock.withLock { state.generation } }

    func step(_ count: Int, generation: Int) {
        guard let stroke = KeyStroke.step(.apps, forward: count > 0) else { return }
        lock.withLock {
            guard state.accepts(generation) else { return }
            // With both Command keys already down there is nothing to press.
            if state.held == nil, let key = Modifier.command.freeKey(isDown: Keyboard.isDown) {
                state.holding(key)
                Keyboard.post(key, down: true, flags: Modifier.command.flags(pressing: key, held: Keyboard.userFlags))
            }
            for _ in 0..<abs(count) { Keyboard.tap(stroke) }
        }
    }

    func end() {
        lock.withLock {
            guard let key = state.end() else { return }
            Keyboard.post(key, down: false, flags: Modifier.command.flags(releasingWhileHeld: Keyboard.userFlags))
        }
    }
}
