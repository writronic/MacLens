import SwiftUI

struct SoftwareUpdatesRow: View {
    @ObservedObject var model: UpdatesModel

    var automatic: Binding<Bool> {
        Binding(get: { model.automaticallyChecks }, set: { model.setAutomaticallyChecks($0) })
    }

    var body: some View {
        Toggle(isOn: automatic) { Text("Automatically check for updates", tableName: "Settings") }
            .toggleStyle(.switch)
    }
}
