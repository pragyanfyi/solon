import AppKit
import Carbon.HIToolbox
import SolonContext
import SolonCore
import SolonUI
import SwiftUI

/// Owns the floating command panel and shows or hides it.
@MainActor
final class PanelController {
    private let model: PanelModel
    private let contextCapture = ContextCapture()
    private lazy var panel = makePanel()
    /// ⌘, in the panel.
    var openSettings: () -> Void = {}
    /// Solon hid the panel itself, and may show it again as it was.
    private var hasYieldedFocus = false

    /// On screen but invisible, see `prewarm()`.
    private var isWarming = false

    init(model: PanelModel) {
        self.model = model
    }

    var isVisible: Bool { panel.isVisible && !isWarming }

    /// Goes through the first show without anyone seeing it, so that it is as fast as later
    /// ones: SwiftUI builds its views, and loads fonts and materials, only for a window that is
    /// on screen. The panel does not become key, so the user can go on typing in their app.
    func prewarm() {
        // The first question to another app through Accessibility is slow as well.
        _ = contextCapture.snapshot()
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        position(panel)
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()
        // Prepares the search field for typing.
        panel.selectNextKeyView(nil)
        isWarming = true
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            endWarming()
        }
    }

    private func endWarming() {
        guard isWarming else { return }
        isWarming = false
        panel.orderOut(nil)
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        endWarming()
        // Capture first: once the panel is key, the "current" app would be Solon.
        model.prepareForShow(context: contextCapture.snapshot())
        reveal()
    }

    /// Runs an action from its own shortcut. The panel shows only if there is something to see.
    func run(_ action: any Action) {
        guard !isVisible else { return }
        let context = contextCapture.snapshot()
        Task { await model.run(action, context: context) }
    }

    /// Shows the panel as it was, without capturing the context again.
    func reveal() {
        hasYieldedFocus = false
        guard !isVisible else { return }
        position(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        model.dismiss()
        // A non-activating panel never took focus from the previous app,
        // so ordering it out returns focus there.
        panel.orderOut(nil)
    }

    /// Hides the panel so that an action can use the app behind it, and keeps the action
    /// running.
    func yieldFocus() {
        hasYieldedFocus = true
        panel.orderOut(nil)
    }

    private func makePanel() -> FloatingPanel {
        let panel = FloatingPanel(onDismiss: { [weak self] in
            // Hiding the panel also takes key focus from it, which is not the user leaving.
            guard let self, !hasYieldedFocus else { return }
            model.loseFocus()
            panel.orderOut(nil)
        })
        panel.onSettings = { [weak self] in self?.openSettings() }
        panel.onCommandReturn = { [weak self] in
            guard let self else { return }
            Task { await self.model.submitAlternative() }
        }
        panel.onReturn = { [weak self] in
            guard let self, model.proposal != nil || model.confirmation != nil else { return false }
            Task { await self.model.submit() }
            return true
        }
        let hosting = NSHostingView(rootView: PanelView(model: model))
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        return panel
    }

    /// Horizontally centered, a fifth of the way down the screen with the mouse.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen =
            NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        let origin = NSPoint(
            x: frame.midX - size.width / 2,
            y: frame.maxY - frame.height / 5 - size.height
        )
        panel.setFrameTopLeftPoint(NSPoint(x: origin.x, y: origin.y + size.height))
    }
}

/// A borderless panel that floats above other apps, including full-screen ones, and
/// takes keyboard focus without activating Solon.
final class FloatingPanel: NSPanel {
    private let onDismiss: () -> Void
    var onSettings: () -> Void = {}
    var onCommandReturn: () -> Void = {}
    /// ⏎ pressed outside the search field. Returns whether it was used.
    var onReturn: () -> Bool = { false }

    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 56),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        // The system's fade makes closing take 0.2 seconds.
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The panel does not activate Solon, so the main menu does not get its shortcuts.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            if event.charactersIgnoringModifiers == "," {
                onSettings()
                return true
            }
            if [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
                // Holding the keys must not confirm what they just asked for.
                if !event.isARepeat { onCommandReturn() }
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Selectable text takes ⏎ for itself after the user clicks it, so neither the search field
    /// nor the default button would get it.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)),
            (firstResponder as? NSTextView)?.isFieldEditor != true, onReturn()
        {
            return
        }
        super.sendEvent(event)
    }

    /// Esc.
    override func cancelOperation(_ sender: Any?) {
        onDismiss()
    }

    /// Clicking anywhere else hides the panel.
    override func resignKey() {
        super.resignKey()
        onDismiss()
    }
}
