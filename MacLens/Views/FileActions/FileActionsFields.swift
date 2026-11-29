extension SettingsFile {
    static let fileActionsFields: [Field] = [
        Field(FileActionsOptions.confirmsTrash),
        Field(FileActionsOptions.confirmsDeleteImmediately),
        Field(FileActionsOptions.deletesWithDeleteKey),
        Field(FileActionsOptions.keepsRecentFiles),
    ]
}
