import AppKit
import SolonActions
import SolonCore
import SwiftUI

/// Settings → Commands.
struct CommandsSettingsView: View {
    let library: CommandLibrary
    let make: MakeCommandAction
    let recording: (Bool) -> Void

    @State private var isMaking = false
    @State private var renamed: CommandLibrary.Command?
    @State private var deleted: CommandLibrary.Command?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                ForEach(library.commands) { row($0) }
                if library.commands.isEmpty {
                    ContentUnavailableView(
                        "No Commands", systemImage: "bolt",
                        description: Text("Describe what you often do, and run it by its name."))
                }
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    if let problem { ProblemLabel(problem) }
                    Spacer()
                    Button("New Command…") { isMaking = true }
                }
            }
            if !library.unreadable.isEmpty {
                Section("Files Solon Cannot Read") {
                    ForEach(library.unreadable, id: \.file) { file in
                        LabeledContent {
                            Button("Show in Finder") { reveal(file.file) }
                        } label: {
                            Text(file.file.lastPathComponent)
                            Text(file.reason)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { perform { try await library.load() } }
        .sheet(isPresented: $isMaking) { NewCommandSheet(make: make) }
        .sheet(item: $renamed) { command in
            RenameSheet(name: command.name) { name in
                perform { try await library.rename(command.id, to: name) }
            }
        }
        .confirmationDialog(
            "Delete “\(deleted?.name ?? "")”?", isPresented: .constant(deleted != nil),
            presenting: deleted
        ) { command in
            Button("Delete", role: .destructive) {
                deleted = nil
                perform { try await library.remove(command.id) }
            }
            Button("Cancel", role: .cancel) { deleted = nil }
        } message: { _ in
            Text("You can’t undo this.")
        }
    }

    private func row(_ command: CommandLibrary.Command) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(command.name)
                if let problem = command.problem {
                    ProblemLabel(problem)
                } else {
                    Text(command.steps.joined(separator: ", "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let hotkey = command.hotkey, library.refusedHotkeys.contains(hotkey) {
                    ProblemLabel("\(hotkey.symbols) is not available. Another app may use it.")
                }
            }
            Spacer(minLength: 12)
            HotkeyRecorder(
                name: command.name, hotkey: command.hotkey, canClear: true, recording: recording
            ) { hotkey in
                perform { try await library.setHotkey(hotkey, for: command.id) }
            }
            Menu {
                Button("Rename…") { renamed = command }
                Button("Show File in Finder") {
                    reveal(library.folder.appending(path: "\(command.id).json"))
                }
                Divider()
                Button("Delete…", role: .destructive) { deleted = command }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(command.name) options")
        }
        .padding(.vertical, 4)
    }

    private func reveal(_ file: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        problem = nil
        Task {
            do { try await work() } catch { problem = error.localizedDescription }
        }
    }
}

/// Describes a command, then shows what it will do before saving it.
private struct NewCommandSheet: View {
    let make: MakeCommandAction
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var proposal: (preview: ActionPreview, save: any Action)?
    @State private var problem: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What should the command do?").font(.headline)
            TextField(
                "Description", text: $text,
                prompt: Text("Open Notes on the left and Calendar on the right"),
                axis: .vertical
            )
            .labelsHidden()
            .lineLimit(2...4)
            .textFieldStyle(.roundedBorder)
            .onChange(of: text) {
                proposal = nil
                problem = nil
            }
            if let preview = proposal?.preview {
                VStack(alignment: .leading, spacing: 6) {
                    Text(preview.title).fontWeight(.medium)
                    ForEach(Array(preview.steps.enumerated()), id: \.offset) { index, step in
                        Text("\(index + 1).  \(step)").foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
            if let problem { ProblemLabel(problem) }
            HStack(spacing: 8) {
                Text(make.subtitle ?? "").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if work != nil { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(proposal == nil ? "Show Steps" : "Save", action: next)
                    .keyboardShortcut(.defaultAction)
                    .disabled(work != nil || !text.contains { !$0.isWhitespace })
            }
        }
        .padding(20)
        .frame(width: 440)
        .onDisappear { work?.cancel() }
    }

    private func next() {
        problem = nil
        let description = text
        work = Task {
            defer { work = nil }
            do {
                if let save = proposal?.save {
                    _ = try await save.perform(.init(query: description, context: .empty))
                    return dismiss()
                }
                let result = try await make.propose(description)
                // The user changed the description meanwhile.
                guard !Task.isCancelled, text == description else { return }
                switch result {
                case .review(let preview, let save): proposal = (preview, save)
                case .message(let message): problem = message
                default: break
                }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}

private struct RenameSheet: View {
    @State var name: String
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Command").font(.headline)
            TextField("Name", text: $name).labelsHidden().textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") {
                    save(name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!name.contains { !$0.isWhitespace })
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
