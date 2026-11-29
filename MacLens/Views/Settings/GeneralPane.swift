import SwiftUI

struct GeneralPane: View {
    let defaults: UserDefaults
    let launched: AppLanguage
    let reopen: @MainActor () throws -> Void
    var files = SettingsFileIO()
    var updates = UpdatesModel.idle

    static let startupRows: [OptionRow] = [
        .toggle(item: .reopensLastFile, SettingsOptions.reopensLastFile, Text("Open the last image at launch", tableName: "Settings"), enabledWhile: FileActionsOptions.keepsRecentFiles),
    ]

    static let recentRows: [OptionRow] = [
        .toggle(item: .keepsRecentFiles, FileActionsOptions.keepsRecentFiles, Text("Keep a list of recent files", tableName: "Settings")),
    ]

    static let deletingRows: [OptionRow] = [
        .toggle(item: .confirmsTrash, FileActionsOptions.confirmsTrash, Text("Ask before moving to the Trash", tableName: "Settings")),
        .toggle(item: .confirmsDeleteImmediately, FileActionsOptions.confirmsDeleteImmediately, Text("Ask before deleting immediately", tableName: "Settings")),
        .toggle(item: .deletesWithDeleteKey, FileActionsOptions.deletesWithDeleteKey, Text("Delete key moves the image to the Trash", tableName: "Settings")),
        .choice(item: .afterDelete, FoldersOptions.afterDelete, Text("After deleting, show", tableName: "Settings"), [
            (.previous, Text("Previous Item", tableName: "ViewTools")),
            (.next, Text("Next Item", tableName: "ViewTools")),
        ]),
    ]

    static let batchRows: [OptionRow] = [
        .toggle(item: .showsBatchProgressInDock, BatchOptions.showsProgressInDock, Text("Show Batch Progress in the Dock", tableName: "Settings")),
    ]

    static let printRows: [OptionRow] = [
        .toggle(item: .showsPrintPanel, PrintSettingsOptions.showsPrintPanel, Text("Show Print Panel", tableName: "Settings")),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(Self.startupRows) { OptionRowView(row: $0, defaults: defaults) }
            } header: {
                Text("Startup", tableName: "Settings")
            }
            Section {
                ForEach(Self.recentRows) { OptionRowView(row: $0, defaults: defaults) }
            } header: {
                Text("Recent Items", tableName: "Settings")
            }
            Section {
                ForEach(Self.deletingRows) { OptionRowView(row: $0, defaults: defaults) }
            } header: {
                Text("Deleting", tableName: "Settings")
            }
            Section {
                ForEach(Self.batchRows) { OptionRowView(row: $0, defaults: defaults) }
            } header: {
                Text("Batch Resize", tableName: "Batch")
            }
            Section {
                ForEach(Self.printRows) { OptionRowView(row: $0, defaults: defaults) }
            } header: {
                Text("Print", tableName: "Settings")
            }
            Section {
                AppearanceRow(defaults: defaults).settingsAnchor(.appearance)
            } header: {
                Text("Appearance", tableName: "Settings")
            }
            Section {
                LanguageRow(defaults: defaults, launched: launched, reopen: reopen).settingsAnchor(.language)
            } header: {
                Text("Language", tableName: "Settings")
            }
            Section {
                SoftwareUpdatesRow(model: updates).settingsAnchor(.softwareUpdate)
            } header: {
                Text("Software Update", tableName: "Settings")
            }
            Section {
                EmptyView()
            } header: {
                Text(verbatim: " ").accessibilityHidden(true)
            } footer: {
                SettingsFileRows(defaults: defaults, files: files, reopen: reopen).settingsAnchor(.settingsFile)
            }
            Section {
                ResetRow(defaults: defaults, reopen: reopen).settingsAnchor(.resetSettings)
            } header: {
                Text("Reset Settings", tableName: "Settings")
            }
        }
        .formStyle(.grouped)
    }
}

struct SettingsFileRows: View {
    let defaults: UserDefaults
    let files: SettingsFileIO
    let reopen: @MainActor () throws -> Void
    @State private var problem: SettingsFile.Problem?
    @State private var pending: URL?
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                card(Text("Import Settings", tableName: "Settings"), id: "general-import-card") {
                    Button { choose() } label: { Text("Import…", tableName: "Settings") }
                        .accessibilityLabel(Text("Import Settings…", tableName: "Settings"))
                        .accessibilityIdentifier("general-import")
                }
                card(Text("Export Settings", tableName: "Settings"), id: "general-export-card") {
                    Button { export() } label: { Text("Export…", tableName: "Settings") }
                        .accessibilityLabel(Text("Export Settings…", tableName: "Settings"))
                        .accessibilityIdentifier("general-export")
                }
            }
            .font(.body)
            .foregroundStyle(.primary)
            .padding(.horizontal, -10)
            switch problem {
            case .exportFailed: line { Text("MacLens could not export the settings.", tableName: "Settings") }
            case .diskFull: line { Text("The disk is full.", tableName: "Inspector") }
            case .newer: line { Text("This file is from a newer version of MacLens. Update MacLens, then try again.", tableName: "Settings") }
            case .unreadable: line { Text("MacLens could not read this settings file.", tableName: "Settings") }
            case .reopenFailed:
                line { Text("MacLens could not reopen. The settings are saved and take effect when you quit and reopen MacLens.", tableName: "Settings") }
            case nil: EmptyView()
            }
        }
        .alert(Text("Import settings?", tableName: "Settings"), isPresented: $confirming) {
            Button { apply() } label: { Text("Import", tableName: "Settings") }
            Button(role: .cancel) { pending = nil } label: { Text("Cancel", tableName: "Settings") }
        } message: {
            Text("MacLens replaces your current settings with the ones in the file, then quits and reopens.", tableName: "Settings")
        }
    }

    private func card<Content: View>(_ label: Text, id: String, @ViewBuilder button: () -> Content) -> some View {
        GroupBox {
            HStack {
                label.frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                button()
            }
            .padding(5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    private func line(_ text: () -> Text) -> some View {
        ErrorLine(text())
    }

    private func export() {
        guard let url = files.saveURL() else { return }
        problem = SettingsFile.exportFile(from: defaults, to: url)
    }

    private func choose() {
        guard let url = files.openURL() else { return }
        switch SettingsFile.values(in: url) {
        case .failure(let failure):
            problem = failure
        case .success:
            problem = nil
            pending = url
            confirming = true
        }
    }

    private func apply() {
        guard let url = pending else { return }
        pending = nil
        problem = SettingsFile.importFile(url, into: defaults, reopen: reopen)
    }
}
