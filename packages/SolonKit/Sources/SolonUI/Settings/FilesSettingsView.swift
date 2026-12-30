import SolonActions
import SwiftUI

/// Settings → Files.
struct FilesSettingsView: View {
    let preferences: FilePreferences
    @State private var isOn = false
    @State private var folders: [URL] = []
    @State private var isAdding = false

    var body: some View {
        Form {
            Section {
                Toggle("Find files by name", isOn: $isOn)
                    .onChange(of: isOn) { preferences.isEnabled = isOn }
            } footer: {
                Text(
                    "macOS asks for access to folders such as Desktop and Documents the first time you search. Solon reads file names on your Mac and sends them nowhere."
                )
            }
            Section("Search In") {
                ForEach(folders, id: \.self) { folder in
                    LabeledContent {
                        Button("Remove", systemImage: "minus.circle") {
                            save(folders.filter { $0 != folder })
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(folder.lastPathComponent)")
                    } label: {
                        Label(name(of: folder), systemImage: "folder")
                    }
                }
                Button("Add Folder…") { isAdding = true }
            }
            .disabled(!isOn)
        }
        .formStyle(.grouped)
        .onAppear {
            isOn = preferences.isEnabled
            folders = preferences.folders
        }
        .fileImporter(
            isPresented: $isAdding, allowedContentTypes: [.folder], allowsMultipleSelection: true
        ) { result in
            guard let added = try? result.get() else { return }
            save(folders + added.filter { new in !folders.contains { $0.path == new.path } })
        }
    }

    private func save(_ new: [URL]) {
        folders = new
        preferences.folders = new
    }

    private func name(of folder: URL) -> String {
        folder.path == FileSearch.homeFolder.path
            ? "Home folder" : (folder.path as NSString).abbreviatingWithTildeInPath
    }
}
