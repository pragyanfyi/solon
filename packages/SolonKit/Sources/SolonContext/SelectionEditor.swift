import AppKit
import SolonCore

/// Reads and replaces the selected text in the app the user came from.
///
/// Accessibility is used where it works. Elsewhere Solon presses ⌘C or ⌘V and puts the
/// user's clipboard back. See `docs/internals/context-compatibility.md`.
@MainActor
public final class SelectionEditor: SelectionReading {
    struct Timing {
        /// Lets keyboard focus return to the app after the panel hides.
        var focusSettle: Duration = .milliseconds(80)
        var copyTimeout: Duration = .milliseconds(500)
        var pollInterval: Duration = .milliseconds(10)
        /// An app reads the clipboard some time after ⌘V. Restoring it sooner would paste
        /// the user's old clipboard instead.
        var pasteSettle: Duration = .milliseconds(400)
    }

    /// Hides the panel, so that key presses reach the app behind it.
    public var yieldFocus: () -> Void = {}

    private let accessibility: any AccessibilityTextAccess
    private let keys: any CommandKeySending
    private let pasteboard: NSPasteboard
    private let timing: Timing
    private let frontmostProcess: () -> Int32?
    /// Solon is copying or pasting in the other app, so the panel must not take the keyboard.
    public private(set) var isBusy = false
    /// Text read with ⌘C, and what it was read for. Accessibility cannot tell whether that
    /// selection has changed since.
    private var lastCopy: (context: ContextSnapshot, text: String)?

    public convenience init() {
        self.init(
            accessibility: AccessibilityText(), keys: CommandKeySender(), pasteboard: .general,
            timing: Timing(),
            frontmostProcess: {
                NSWorkspace.shared.frontmostApplication?.processIdentifier
            })
    }

    init(
        accessibility: any AccessibilityTextAccess, keys: any CommandKeySending,
        pasteboard: NSPasteboard, timing: Timing, frontmostProcess: @escaping () -> Int32?
    ) {
        self.accessibility = accessibility
        self.keys = keys
        self.pasteboard = pasteboard
        self.timing = timing
        self.frontmostProcess = frontmostProcess
    }

    public func selectedText(for context: ContextSnapshot) async throws -> String {
        try requireTrust()
        switch context.selection {
        case .text(let text): return text
        case .none: throw SelectionError.nothingSelected
        case .unknown: break
        }
        return try await exclusively {
            try await focusTarget(of: context)
            let text = try await copySelection()
            lastCopy = (context, text)
            return text
        }
    }

    /// Replaces the selection that `context` was captured with.
    public func replaceSelection(with text: String, in context: ContextSnapshot) async throws {
        try requireTrust()
        try await exclusively {
            let process = try await focusTarget(of: context)

            // The user may have changed the selection while an answer was being written.
            if let original = context.selectedText {
                switch accessibility.selection(in: process) {
                case .text(original): break
                case .text, .none: throw SelectionError.selectionChanged
                case .unknown:
                    // It could be read before, so do not replace it without looking.
                    try await requireUnchanged(original)
                    try requireInFront(process)
                }
            } else if let copy = lastCopy, copy.context == context {
                try await requireUnchanged(copy.text)
                // Copying takes a moment, and the user may have switched apps meanwhile.
                try requireInFront(process)
            }
            switch accessibility.replaceSelection(with: text, in: process) {
            case .replaced: break
            case .uncertain: throw SelectionError.failed
            case .unsupported: try await paste(text)
            }
            // Kept until now, so that trying again after an error is checked too.
            lastCopy = nil
        }
    }

    private func requireTrust() throws {
        guard accessibility.isTrusted else {
            accessibility.requestTrust()
            throw SelectionError.permissionNeeded
        }
    }

    /// Two overlapping edits would save and restore each other's clipboard.
    private func exclusively<T>(_ work: () async throws -> T) async throws -> T {
        guard !isBusy else { throw SelectionError.failed }
        isBusy = true
        defer { isBusy = false }
        return try await work()
    }

    @discardableResult
    private func focusTarget(of context: ContextSnapshot) async throws -> Int32 {
        guard let process = context.frontmostApp?.processIdentifier else {
            throw SelectionError.nothingSelected
        }
        yieldFocus()
        try await Task.sleep(for: timing.focusSettle)
        try requireInFront(process)
        return process
    }

    private func requireInFront(_ process: Int32) throws {
        guard frontmostProcess() == process else { throw SelectionError.targetChanged }
        guard !keys.isSecureInputActive else { throw SelectionError.secureInput }
    }

    /// Copies the selection again and compares it with the text it had before.
    private func requireUnchanged(_ original: String) async throws {
        do {
            guard try await copySelection() == original else {
                throw SelectionError.selectionChanged
            }
        } catch SelectionError.nothingSelected {
            throw SelectionError.selectionChanged
        }
    }

    private func copySelection() async throws -> String {
        let saved = PasteboardSnapshot(pasteboard)
        let before = pasteboard.changeCount
        guard keys.press("c") else { throw SelectionError.failed }

        let deadline = ContinuousClock.now + timing.copyTimeout
        while pasteboard.changeCount == before {
            guard ContinuousClock.now < deadline else { throw SelectionError.nothingSelected }
            await pause(timing.pollInterval)
        }
        // Apps clear the clipboard and then fill it, so the text can arrive a moment later.
        var text = pasteboard.string(forType: .string)
        while text == nil, ContinuousClock.now < deadline {
            await pause(timing.pollInterval)
            text = pasteboard.string(forType: .string)
        }
        saved.restore(to: pasteboard)
        guard let text, !text.isEmpty else { throw SelectionError.nothingSelected }
        return text
    }

    private func paste(_ text: String) async throws {
        let saved = PasteboardSnapshot(pasteboard)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Asks clipboard managers not to record this (nspasteboard.org).
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        let ours = pasteboard.changeCount

        let pressed = keys.press("v")
        if pressed { await pause(timing.pasteSettle) }
        // If something else was copied meanwhile, that is what the user wants to keep.
        if pasteboard.changeCount == ours { saved.restore(to: pasteboard) }
        guard pressed else { throw SelectionError.failed }
    }

    /// Waits the full time even if the task is cancelled, because the user's clipboard is
    /// borrowed until the app has used it.
    private func pause(_ duration: Duration) async {
        await Task { try? await Task.sleep(for: duration) }.value
    }
}
