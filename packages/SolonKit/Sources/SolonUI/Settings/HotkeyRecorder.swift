import AppKit
import SolonCore
import SwiftUI

/// Shows a shortcut, and records a new one after a click. Esc cancels, and Delete removes it.
struct HotkeyRecorder: View {
    /// What the shortcut does, for VoiceOver.
    let name: String
    let hotkey: HotkeyCombination?
    let canClear: Bool
    /// Solon's shortcuts must not run while the user presses one to record it.
    let recording: (Bool) -> Void
    let change: (HotkeyCombination?) -> Void

    private static var stopActive: (() -> Void)?

    @State private var monitor: Any?
    @State private var isRefused = false

    var body: some View {
        HStack(spacing: 6) {
            if canClear, hotkey != nil, monitor == nil {
                Button("Remove Shortcut", systemImage: "xmark.circle.fill") { change(nil) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
            }
            Button(action: toggle) {
                Text(label).frame(minWidth: 96)
            }
            .accessibilityLabel("\(name) shortcut")
            .accessibilityValue(hotkey?.symbols ?? "None")
        }
        .onDisappear(perform: stop)
        .onReceive(
            NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)
        ) { _ in stop() }
    }

    private var label: String {
        if monitor != nil { return isRefused ? "Add ⌘, ⌥ or ⌃" : "Type Shortcut…" }
        return hotkey?.symbols ?? "Record…"
    }

    private func toggle() {
        guard monitor == nil else { return stop() }
        // Two recorders would take turns getting the keys.
        Self.stopActive?()
        Self.stopActive = stop
        isRefused = false
        recording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Key events arrive on the main thread.
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, event.keyCode == 53 { return stop() }
        if modifiers.isEmpty, event.keyCode == 51, canClear {
            stop()
            return change(nil)
        }
        guard let new = HotkeyCombination(event: event) else {
            isRefused = true
            return
        }
        // First, so that the shortcut can be registered.
        stop()
        change(new)
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        Self.stopActive = nil
        recording(false)
    }
}
