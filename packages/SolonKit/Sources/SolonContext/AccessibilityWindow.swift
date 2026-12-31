import ApplicationServices
import SolonCore

/// Finds the windows of other apps.
///
/// Unlike `AccessibilityTextAccess` this is not tied to the main actor: an app that is
/// starting or laying out its window can take long to answer, and the panel must not wait.
protocol AccessibilityWindowAccess: Sendable {
    var isTrusted: Bool { get }
    /// Shows the system prompt that leads to the Accessibility settings.
    func requestTrust()
    /// The window the user would expect to move, or `nil` if there is none.
    ///
    /// Throws `AccessibilityNotResponding` if the app does not answer, as when it is starting.
    func focusedWindow(in processIdentifier: Int32) throws -> (any MovableWindow)?
}

struct AccessibilityNotResponding: Error {}

/// A window of another app. Its frame has the origin at the top left of the primary screen,
/// with y growing downwards.
protocol MovableWindow {
    var isFullScreen: Bool { get }
    var isMovable: Bool { get }
    var frame: CGRect? { get }
    /// Both return whether the app accepted the change. It may still pick another size.
    func setOrigin(_ origin: CGPoint) -> Bool
    func setSize(_ size: CGSize) -> Bool
}

struct AccessibilityWindows: AccessibilityWindowAccess {
    private static let timeout: Float = 1

    var isTrusted: Bool { AccessibilityPermission.isTrusted }

    func requestTrust() { AccessibilityPermission.request() }

    func focusedWindow(in processIdentifier: Int32) throws -> (any MovableWindow)? {
        let app = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(app, Self.timeout)

        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            app, kAXFocusedWindowAttribute as CFString, &value)
        // Stop here, or every question below would wait for the timeout as well.
        if status == .cannotComplete { throw AccessibilityNotResponding() }

        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let window = app.element(attribute), isOpenWindow(window) {
                return AccessibilityWindow(element: window)
            }
        }
        // An app that is not in front may have no focused window. Its windows are listed from
        // front to back, together with palettes and the like.
        let windows = app.value(kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.first {
            isOpenWindow($0) && $0.string(kAXSubroleAttribute) == kAXStandardWindowSubrole
        }.map(AccessibilityWindow.init)
    }

    /// The role leaves out sheets, which move with their window, and the Finder desktop.
    private func isOpenWindow(_ element: AXUIElement) -> Bool {
        // The timeout belongs to one element and is not passed on from the app.
        AXUIElementSetMessagingTimeout(element, Self.timeout)
        return element.string(kAXRoleAttribute) == kAXWindowRole
            && element.bool(kAXMinimizedAttribute) != true
    }
}

private struct AccessibilityWindow: MovableWindow {
    let element: AXUIElement

    var isFullScreen: Bool { element.bool("AXFullScreen") == true }
    var isMovable: Bool { element.isSettable(kAXPositionAttribute) }

    var frame: CGRect? {
        guard let origin = element.point(kAXPositionAttribute),
            let size = element.size(kAXSizeAttribute)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func setOrigin(_ origin: CGPoint) -> Bool {
        var origin = origin
        return set(kAXPositionAttribute, to: AXValueCreate(.cgPoint, &origin))
    }

    func setSize(_ size: CGSize) -> Bool {
        var size = size
        return set(kAXSizeAttribute, to: AXValueCreate(.cgSize, &size))
    }

    private func set(_ attribute: String, to value: AXValue?) -> Bool {
        guard let value else { return false }
        return AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }
}
