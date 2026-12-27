import Carbon.HIToolbox
import CoreGraphics

/// Presses ⌘ plus a letter in the app that has keyboard focus.
@MainActor
protocol CommandKeySending {
    /// A password field is active somewhere, and macOS is protecting the keyboard.
    var isSecureInputActive: Bool { get }
    func press(_ letter: Character) -> Bool
}

struct CommandKeySender: CommandKeySending {
    var isSecureInputActive: Bool { IsSecureEventInputEnabled() }

    func press(_ letter: Character) -> Bool {
        guard let keyCode = Self.keyCode(for: letter) else { return false }
        // A private source, so keys the user is still holding are not mixed in.
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    /// The key that types `letter` while ⌘ is held, in the current keyboard layout.
    /// Key codes are positions, so on Dvorak the US "V" key would be another shortcut.
    static func keyCode(for letter: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data

        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return nil
            }
            for keyCode in UInt16(0)..<128 {
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, keyCode, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8),
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeys, characters.count, &length, &characters)
                if status == noErr,
                    String(utf16CodeUnits: characters, count: length) == String(letter)
                {
                    return keyCode
                }
            }
            return nil
        }
    }
}
