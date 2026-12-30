import ApplicationServices
import SolonCore

/// Reads and replaces the selection through an app's accessibility elements.
@MainActor
protocol AccessibilityTextAccess {
    var isTrusted: Bool { get }
    /// Shows the system prompt that leads to the Accessibility settings.
    func requestTrust()
    func selection(in processIdentifier: Int32) -> ContextSnapshot.Selection
    func replaceSelection(with text: String, in processIdentifier: Int32)
        -> AccessibilityReplacement
}

enum AccessibilityReplacement {
    case replaced
    /// Nothing was changed; another method may be tried.
    case unsupported
    /// The app did not answer in time and may still apply the change, so trying another
    /// method could insert the text twice.
    case uncertain
}

struct AccessibilityText: AccessibilityTextAccess {
    /// Capture runs on the main actor before the panel appears, so a hung app must not
    /// hold it up.
    private static let readTimeout: Float = 0.03
    private static let writeTimeout: Float = 1

    var isTrusted: Bool { AccessibilityPermission.isTrusted }

    func requestTrust() { AccessibilityPermission.request() }

    func selection(in processIdentifier: Int32) -> ContextSnapshot.Selection {
        guard let element = focusedElement(in: processIdentifier, timeout: Self.readTimeout) else {
            return .unknown
        }
        if element.string(kAXSubroleAttribute) == kAXSecureTextFieldSubrole { return .none }
        guard let text = element.string(kAXSelectedTextAttribute) else { return .unknown }
        if !text.isEmpty { return .text(text) }
        // Web content often reports an empty selection even when there is one.
        return isNativeTextElement(element) ? .none : .unknown
    }

    func replaceSelection(
        with text: String, in processIdentifier: Int32
    ) -> AccessibilityReplacement {
        // Web content can report success without changing anything, so only native text
        // elements are written this way.
        guard let element = focusedElement(in: processIdentifier, timeout: Self.writeTimeout),
            isNativeTextElement(element)
        else { return .unsupported }

        guard element.isSettable(kAXSelectedTextAttribute) else { return .unsupported }

        switch AXUIElementSetAttributeValue(
            element, kAXSelectedTextAttribute as CFString, text as CFString)
        {
        case .success: return .replaced
        case .cannotComplete: return .uncertain
        default: return .unsupported
        }
    }

    private func focusedElement(in processIdentifier: Int32, timeout: Float) -> AXUIElement? {
        let app = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let element = app.element(kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    private func isNativeTextElement(_ element: AXUIElement) -> Bool {
        guard let role = element.string(kAXRoleAttribute),
            [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role)
        else { return false }

        var current = element
        for _ in 0..<64 {
            guard let parent = current.element(kAXParentAttribute) else { return false }
            AXUIElementSetMessagingTimeout(parent, Self.readTimeout)
            switch parent.string(kAXRoleAttribute) {
            case "AXWebArea", nil: return false
            case kAXWindowRole, kAXSheetRole, kAXApplicationRole: return true
            default: current = parent
            }
        }
        return false
    }
}

/// The selected text, where the app reports it. Never touches the clipboard.
@MainActor
public struct SelectedTextProvider: ContextProvider {
    private let accessibility: any AccessibilityTextAccess

    public init() { self.init(accessibility: AccessibilityText()) }

    init(accessibility: any AccessibilityTextAccess) { self.accessibility = accessibility }

    public func capture(into snapshot: inout ContextSnapshot) {
        guard let app = snapshot.frontmostApp, accessibility.isTrusted else { return }
        snapshot.selection = accessibility.selection(in: app.processIdentifier)
    }
}
