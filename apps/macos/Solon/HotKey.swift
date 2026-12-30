import Carbon.HIToolbox
import SolonCore
import SolonUI

/// A system-wide keyboard shortcut, registered with `RegisterEventHotKey`.
///
/// Carbon's hot key API is still the supported way to get a global shortcut without
/// Accessibility or Input Monitoring permission. The registration ends when the
/// `HotKey` is deallocated.
@MainActor
final class HotKey {
    private let id: UInt32
    private var reference: EventHotKeyRef?

    /// - Parameters:
    ///   - keyCode: a virtual key code, such as `kVK_Space`.
    ///   - modifiers: Carbon modifier flags, such as `optionKey | cmdKey`.
    /// Returns `nil` if the shortcut could not be registered (usually: already taken).
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping @MainActor () -> Void) {
        HotKeyCenter.installHandlerIfNeeded()
        id = HotKeyCenter.nextID()

        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: HotKeyCenter.signature, id: id)
        let status = RegisterEventHotKey(
            keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return nil }

        self.reference = reference
        HotKeyCenter.actions[id] = action
    }

    convenience init?(_ hotkey: HotkeyCombination, action: @escaping @MainActor () -> Void) {
        guard let keyCode = hotkey.keyCode else { return nil }
        self.init(keyCode: keyCode, modifiers: hotkey.carbonModifiers, action: action)
    }

    isolated deinit {
        if let reference { UnregisterEventHotKey(reference) }
        HotKeyCenter.actions[id] = nil
    }
}

/// Routes Carbon hot key events to the matching `HotKey`.
@MainActor
private enum HotKeyCenter {
    /// "SOLN"
    static let signature: OSType = 0x534F_4C4E
    static var actions: [UInt32: @MainActor () -> Void] = [:]
    private static var lastID: UInt32 = 0
    private static var handlerInstalled = false

    static func nextID() -> UInt32 {
        lastID += 1
        return lastID
    }

    static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard status == noErr, hotKeyID.signature == HotKeyCenter.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                // Carbon delivers application events on the main thread.
                MainActor.assumeIsolated {
                    HotKeyCenter.actions[hotKeyID.id]?()
                }
                return noErr
            },
            1, &eventType, nil, nil)
    }
}
