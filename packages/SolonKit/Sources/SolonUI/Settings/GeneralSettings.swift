import Foundation
import Observation
import ServiceManagement
import SolonCore
import SwiftUI

/// State for Settings → General.
@MainActor
@Observable
public final class GeneralSettingsModel {
    public static let defaultHotkey = "opt+space"
    private static let key = "panel.hotkey"
    private static let clearGlassKey = "panel.clearGlass"

    /// Opens the panel.
    public private(set) var hotkey: HotkeyCombination?
    /// Shows more of what is behind the panel. Off until the user turns it on, because it makes
    /// text harder to read.
    public var usesClearGlass: Bool {
        didSet { defaults.set(usesClearGlass, forKey: Self.clearGlassKey) }
    }
    /// Why the last change did not work.
    public private(set) var problem: String?
    public private(set) var opensAtLogin = false
    /// The user has to allow it in System Settings first.
    public private(set) var needsLoginApproval = false

    /// Registers the shortcut in place of the last one. Returns false if macOS refuses it, and
    /// then keeps the last one. Set by the app.
    @ObservationIgnored public var register: (HotkeyCombination) -> Bool = { _ in true }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        usesClearGlass = defaults.bool(forKey: Self.clearGlassKey)
        hotkey = HotkeyCombination(defaults.string(forKey: Self.key) ?? Self.defaultHotkey)
    }

    /// Registers the saved shortcut.
    public func start() {
        guard let hotkey else { return }
        problem = register(hotkey) ? nil : Self.taken(hotkey)
    }

    public func setHotkey(_ new: HotkeyCombination?) {
        guard let new, new != hotkey else { return }
        guard register(new) else {
            problem = Self.taken(new)
            return
        }
        problem = nil
        hotkey = new
        defaults.set(new.description, forKey: Self.key)
    }

    private static func taken(_ hotkey: HotkeyCombination) -> String {
        "\(hotkey.symbols) is not available. Another app may use it."
    }

    /// Can change in System Settings, so call this when Settings opens.
    public func refresh() {
        let status = SMAppService.mainApp.status
        opensAtLogin = status == .enabled || status == .requiresApproval
        needsLoginApproval = status == .requiresApproval
    }

    public func setOpensAtLogin(_ isOn: Bool) {
        problem = nil
        do {
            if isOn {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            problem = "macOS did not change this. \(error.localizedDescription)"
        }
        refresh()
    }
}

/// Settings → General.
struct GeneralSettingsView: View {
    @Bindable var model: GeneralSettingsModel
    let recording: (Bool) -> Void

    var body: some View {
        Form {
            Section {
                LabeledContent("Open Solon") {
                    HotkeyRecorder(
                        name: "Open Solon", hotkey: model.hotkey, canClear: false,
                        recording: recording, change: model.setHotkey)
                }
                Toggle(
                    "Open at login",
                    isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
                if model.needsLoginApproval {
                    LabeledContent("Allow Solon in Login Items first.") {
                        Button("Open System Settings…") {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    }
                }
            } footer: {
                if let problem = model.problem { ProblemLabel(problem) }
            }
            Section {
                Toggle(isOn: $model.usesClearGlass) {
                    Text("Clear glass")
                    Text("Shows more of what is behind the panel. Text can be harder to read.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refresh() }
    }
}

/// Says what went wrong, below the setting it is about.
struct ProblemLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }
}
