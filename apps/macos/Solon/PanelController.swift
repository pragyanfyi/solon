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
    private let settings: GeneralSettingsModel
    private let contextCapture = ContextCapture()
    private lazy var panel = makePanel()
    /// ⌘, in the panel.
    var openSettings: () -> Void = {}
    /// Solon hid the panel itself, and may show it again as it was.
    private var hasYieldedFocus = false

    /// Makes the window smaller once the glass has shrunk.
    private var shrinking: Task<Void, Never>?

    /// On screen but invisible, see `prewarm()`.
    private var isWarming = false

    init(model: PanelModel, settings: GeneralSettingsModel) {
        self.model = model
        self.settings = settings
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
        model.prepareForShow(context: contextCapture.snapshot(), restoringAnswer: true)
        // Drops what was shown last time before anyone sees it.
        panel.contentView?.layoutSubtreeIfNeeded()
        reveal()
        // Typing replaces a question that was kept with its answer.
        if !model.query.isEmpty { (panel.firstResponder as? NSText)?.selectAll(nil) }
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
        let dismiss: () -> Void = { [weak self] in
            // Hiding the panel also takes key focus from it, which is not the user leaving.
            guard let self, !hasYieldedFocus else { return }
            model.loseFocus()
            panel.orderOut(nil)
        }
        let panel = FloatingPanel(onDismiss: dismiss)
        model.onClose = dismiss
        panel.onEscape = { [weak self] in
            if self?.model.goBack() != true { dismiss() }
        }
        panel.onNumber = { [weak self] number in
            guard let self else { return }
            Task { await self.model.runRow(at: number - 1) }
        }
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
        let view = PanelView(model: model, settings: settings) { [weak self] in
            self?.resize(to: $0) ?? false
        }
        let hosting = NSHostingView(
            rootView: view.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        // The window follows `resize(to:)` instead, so that it does not cut off the animation.
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    /// Fits the window to the glass, keeping its top edge in place. Returns whether the glass
    /// should animate: the window is big enough for all of it at once, and shrinks afterwards.
    private func resize(to glassHeight: CGFloat) -> Bool {
        let height = glassHeight + PanelView.margin * 2
        shrinking?.cancel()
        guard isVisible, height < panel.frame.height else {
            setHeight(height)
            return isVisible
        }
        shrinking = Task {
            try? await Task.sleep(for: .seconds(PanelView.resizeDuration + 0.1))
            guard !Task.isCancelled else { return }
            setHeight(height)
        }
        return true
    }

    private func setHeight(_ height: CGFloat) {
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }

    /// Horizontally centered, a fifth of the way down the screen with the mouse.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen =
            NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameTopLeftPoint(
            NSPoint(
                x: frame.midX - panel.frame.width / 2,
                y: frame.maxY - frame.height / 5 + PanelView.margin))
    }
}

/// A borderless panel that floats above other apps, including full-screen ones, and
/// takes keyboard focus without activating Solon.
final class FloatingPanel: NSPanel {
    private let onDismiss: () -> Void
    var onSettings: () -> Void = {}
    var onCommandReturn: () -> Void = {}
    var onEscape: () -> Void = {}
    /// ⌘1 to ⌘9.
    var onNumber: (Int) -> Void = { _ in }
    /// ⏎ pressed outside the search field. Returns whether it was used.
    var onReturn: () -> Bool = { false }

    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        super.init(
            contentRect: NSRect(
                x: 0, y: 0, width: PanelView.width + PanelView.margin * 2,
                height: 56 + PanelView.margin * 2),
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
        // The view draws its own.
        hasShadow = false
        isMovableByWindowBackground = false
        // The system's fade makes closing take 0.2 seconds.
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private static let numberKeys = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7,
        kVK_ANSI_8, kVK_ANSI_9,
    ]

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
            // By key and not by character, because some keyboards need ⇧ for digits.
            if let index = Self.numberKeys.firstIndex(of: Int(event.keyCode)) {
                if !event.isARepeat { onNumber(index + 1) }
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
        onEscape()
    }

    /// Clicking anywhere else hides the panel.
    override func resignKey() {
        super.resignKey()
        onDismiss()
    }
}
