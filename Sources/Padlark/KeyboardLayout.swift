import Carbon.HIToolbox
import PadCore

/// The layout-dependent key codes. Text Input Sources wants the main thread.
enum KeyboardLayout {
    static let changed = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)

    /// The current layout first; the ASCII one covers non-Latin layouts.
    static func codes() -> KeyCodes {
        let sources = [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()]
        return KeyCodes.resolve(sources.compactMap { $0.flatMap { translator($0.takeRetainedValue()) } })
    }

    /// A readable name such as "⇧⌘4" for a stored key press.
    static func label(_ stroke: KeyStroke) -> String {
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        return stroke.label(typed: source.flatMap(translator)?(stroke.code))
    }

    /// What each key types with Command held, as shortcuts see it.
    private static func translator(_ source: TISInputSource) -> ((UInt16) -> String?)? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return { code in
            data.withUnsafeBytes { bytes in
                var dead: UInt32 = 0
                var length = 0
                var text = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(bytes.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self), code,
                                            UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, text.count, &length, &text)
                return status == noErr ? String(utf16CodeUnits: text, count: length) : nil
            }
        }
    }
}
