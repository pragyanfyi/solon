import SolonProviders
import SwiftUI

/// Settings → AI.
struct AISettingsView: View {
    @Bindable var model: AISettingsModel
    @State private var keyBeingAdded: AIConnection?

    var body: some View {
        Form {
            defaultSection
            chatGPTSection
            onThisMacSection
            keysSection
        }
        .formStyle(.grouped)
        .onAppear { model.refresh() }
        .sheet(isPresented: $model.showsPlanNotice) { PlanNotice() }
        .sheet(item: $keyBeingAdded) { APIKeySheet(connection: $0, model: model) }
    }

    // MARK: Default

    private var defaultSection: some View {
        Section {
            Picker("Answer with", selection: $model.connection) {
                ForEach(model.choices) { Text(model.name(of: $0)).tag($0) }
            }
            if let options = model.models[model.connection], !options.isEmpty {
                Picker("Model", selection: $model.chosenModel) {
                    Text("Automatic").tag(String?.none)
                    Divider()
                    ForEach(options) { Text($0.name).tag(String?.some($0.id)) }
                    // A saved model the service no longer lists.
                    if let chosen = model.chosenModel, !options.contains(where: { $0.id == chosen })
                    {
                        Text(chosen).tag(String?.some(chosen))
                    }
                }
            }
            if model.connection == .chatGPT, case .ready = model.chatGPT {
                LabeledContent("Using ChatGPT plan") {
                    Link("Manage Usage", destination: ChatGPTAccount.usageURL)
                }
            }
        } footer: {
            if let problem = model.problem(with: model.connection) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            } else {
                Text("Solon only uses the model you choose here.")
            }
        }
    }

    // MARK: ChatGPT

    private var chatGPTSection: some View {
        Section {
            ConnectionRow(
                title: "ChatGPT", detail: chatGPTDetail, result: model.tests[.chatGPT]
            ) {
                Image("ChatGPTLogo").resizable().scaledToFit().padding(3)
            } controls: {
                chatGPTControls
            }
            if let message = model.chatGPTMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var chatGPTDetail: String {
        switch model.chatGPT {
        case _ where model.isSigningIn: "Finish signing in with your browser."
        case .notLoaded: "Solon could not read the Keychain."
        case .signInAgain: "OpenAI ended this sign-in."
        case .signedOut: "Use your ChatGPT plan"
        case .planNotAllowed: "Signed in, but Solon may not use your plan."
        case .ready(let email): email ?? "Connected"
        }
    }

    @ViewBuilder private var chatGPTControls: some View {
        if model.isSigningIn {
            ProgressView().controlSize(.small)
            Button("Cancel") { model.cancelSignIn() }
        } else {
            switch model.chatGPT {
            case .notLoaded:
                Button("Try Again") { model.refresh() }
            case .signedOut, .signInAgain:
                ContinueWithChatGPTButton { model.signIn() }
                if model.canUseAnotherAccount { chatGPTMenu }
            case .planNotAllowed:
                Button("Allow…") { model.signIn() }
                chatGPTMenu
            case .ready:
                TestButton(connection: .chatGPT, model: model)
                chatGPTMenu
            }
        }
    }

    private var chatGPTMenu: some View {
        OptionsMenu(name: "ChatGPT") {
            Link("Manage Usage", destination: ChatGPTAccount.usageURL)
            Divider()
            Button("Use Another Account…") { model.signIn(useAnotherAccount: true) }
            if model.chatGPT != .signedOut { Button("Sign Out") { model.signOut() } }
        }
    }

    // MARK: On this Mac

    private var onThisMacSection: some View {
        Section("On This Mac") {
            ConnectionRow(
                title: "Apple Intelligence",
                detail: model.problem(with: .appleIntelligence)
                    ?? "Private, free and works offline",
                result: model.tests[.appleIntelligence]
            ) {
                Image(systemName: "apple.intelligence").resizable().scaledToFit().padding(3)
            } controls: {
                if model.problem(with: .appleIntelligence) == nil {
                    TestButton(connection: .appleIntelligence, model: model)
                }
            }
            if model.isInstalled(.claudeCode) {
                toolRow(
                    .claudeCode, symbol: "terminal",
                    detail: "Uses your Claude Code sign-in and its limits",
                    signIn: "Not signed in. Run “claude auth login” in Terminal.")
            }
            if model.isInstalled(.codex) {
                toolRow(
                    .codex, symbol: "chevron.left.forwardslash.chevron.right",
                    detail: model.isEnabled(.codex)
                        ? "Uses your Codex sign-in and its limits" : "Found on this Mac",
                    signIn: "Not signed in. Run “codex login” in Terminal.")
            }
        }
    }
}

extension AISettingsView {
    fileprivate var keysSection: some View {
        Section {
            keyRow(.openAIKey)
            keyRow(.claudeKey)
        } header: {
            Text("API Keys")
        } footer: {
            Text("Billed to your own account with each service. Keys stay in your Keychain.")
        }
    }

    private func keyRow(_ connection: AIConnection) -> some View {
        ConnectionRow(
            title: model.name(of: connection),
            detail: keyDetail(connection),
            result: model.tests[connection]
        ) {
            Image(systemName: "key").resizable().scaledToFit().padding(5)
        } controls: {
            switch model.keyStatus(of: connection) {
            case .saved:
                TestButton(connection: connection, model: model)
                OptionsMenu(name: model.name(of: connection)) {
                    Button("Replace Key…") { keyBeingAdded = connection }
                    Button("Remove Key") { model.removeKey(for: connection) }
                }
            case .missing:
                Button("Add Key…") { keyBeingAdded = connection }
                    .accessibilityLabel("Add \(model.name(of: connection)) key")
            case .notLoaded:
                Button("Try Again") { model.refresh() }
            }
        }
    }

    private func keyDetail(_ connection: AIConnection) -> String {
        switch model.keyStatus(of: connection) {
        case .saved: "Key saved"
        case .missing: "No key"
        case .notLoaded: "Solon could not read the Keychain."
        }
    }

    /// A command-line tool that is installed on this Mac.
    fileprivate func toolRow(
        _ tool: AIConnection, symbol: String, detail: String, signIn: String
    ) -> some View {
        ConnectionRow(
            title: model.name(of: tool),
            detail: model.tools[tool] == .signedOut ? signIn : detail,
            result: model.tests[tool]
        ) {
            Image(systemName: symbol).resizable().scaledToFit().padding(4)
        } controls: {
            if model.tools[tool] == .signedOut {
                Button("Check Again") { model.refresh() }
            } else if model.isEnabled(tool) {
                TestButton(connection: tool, model: model)
            } else {
                Button("Use \(model.name(of: tool))") { model.use(tool) }
            }
            if model.isEnabled(tool) {
                OptionsMenu(name: model.name(of: tool)) {
                    Button("Stop Using \(model.name(of: tool))") { model.stopUsing(tool) }
                }
            }
        }
    }
}

/// The less common choices of a connection.
private struct OptionsMenu<Items: View>: View {
    let name: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu {
            items
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(name) options")
    }
}

/// One way to reach a model: what it is, how it is doing, and what the user can do.
private struct ConnectionRow<Icon: View, Controls: View>: View {
    let title: String
    let detail: String
    let result: AISettingsModel.TestResult?
    @ViewBuilder let icon: Icon
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                resultLabel
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { controls }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var resultLabel: some View {
        switch result {
        case .passed(let seconds):
            Label(
                "Working · \(seconds.formatted(.number.precision(.fractionLength(1)))) s",
                systemImage: "checkmark.circle.fill"
            )
            .font(.callout)
            .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .symbolRenderingMode(.multicolor)
                .fixedSize(horizontal: false, vertical: true)
        case .running, nil:
            EmptyView()
        }
    }
}

private struct TestButton: View {
    let connection: AIConnection
    let model: AISettingsModel

    var body: some View {
        if model.tests[connection] == .running {
            ProgressView().controlSize(.small)
        }
        Button("Test") { model.test(connection) }
            .disabled(model.tests[connection] == .running)
            .accessibilityLabel("Test \(model.name(of: connection))")
    }
}

/// OpenAI's sign-in button: the ChatGPT logo and this label, in black or white.
/// https://developers.openai.com/siwc/website
private struct ContinueWithChatGPTButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                // The button is the opposite of the window, and so is its logo.
                Image("ChatGPTLogo").resizable().scaledToFit().frame(width: 16, height: 16)
                    .environment(\.colorScheme, colorScheme == .dark ? .light : .dark)
                Text("Continue with ChatGPT").fontWeight(.medium)
            }
        }
        .buttonStyle(Style())
    }

    private struct Style: ButtonStyle {
        @Environment(\.colorScheme) private var colorScheme

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(colorScheme == .dark ? .black : .white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(colorScheme == .dark ? .white : .black, in: .capsule)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(.capsule)
        }
    }
}

/// Asks for an API key, and closes once the service has accepted it.
private struct APIKeySheet: View {
    let connection: AIConnection
    let model: AISettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String?
    @State private var check: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add your \(model.name(of: connection)) key").font(.headline)
            SecureField("API key", text: $text, prompt: Text("Paste your key"))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .onSubmit(save)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Link("Get a Key", destination: page).font(.callout)
                Spacer()
                if check != nil { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Key", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.isEmpty || check != nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onDisappear { check?.cancel() }
    }

    private var page: URL {
        connection == .openAIKey ? AIConnection.openAIKeyPage : AIConnection.claudeKeyPage
    }

    private func save() {
        guard check == nil, !text.isEmpty else { return }
        problem = nil
        check = Task {
            problem = await model.addKey(text, for: connection)
            check = nil
            if problem == nil { dismiss() }
        }
    }
}

/// Shown after the first sign-in, so the user knows what their plan is used for.
private struct PlanNotice: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            Image("ChatGPTLogo").resizable().scaledToFit().frame(width: 40, height: 40)
                .accessibilityHidden(true)
            Text("You’re using your ChatGPT plan").font(.headline)
            Text(
                "AI requests in Solon now use your ChatGPT plan. You can see and limit this in ChatGPT settings."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Button("Got It") { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 320)
    }
}
