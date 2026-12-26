import CPrivate

/// A 0..1 level kept by a private framework.
protocol Level {
    var value: Float? { get }
    func set(_ value: Float) -> Bool
}

struct DisplayServicesBrightness: Level {
    var value: Float? {
        var result: Float = 0
        return CTGetBrightness(&result) ? result : nil
    }
    func set(_ value: Float) -> Bool { CTSetBrightness(value) }
}

struct KeyboardBacklight: Level {
    var value: Float? {
        var result: Float = 0
        return CTGetKeyboardBrightness(&result) ? result : nil
    }
    func set(_ value: Float) -> Bool { CTSetKeyboardBrightness(value) }
}

protocol Haptics {
    var count: Int { get }
    /// 0 on success.
    func tick() -> Int32
}

struct MultitouchHaptics: Haptics {
    var count: Int { Int(CTHapticCount()) }
    func tick() -> Int32 { CTHapticTick() }
}

protocol Dock {
    var available: Bool { get }
    func send(_ notification: String) -> Bool
}

struct CoreDock: Dock {
    var available: Bool { CTDockAvailable() }
    func send(_ notification: String) -> Bool { CTDockSend(notification) }
}
