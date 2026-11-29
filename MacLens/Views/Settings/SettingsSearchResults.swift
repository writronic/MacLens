import SwiftUI

struct SettingsSearchResults: View {
    @ObservedObject var model: SettingsSearchModel

    var body: some View {
        if model.showsNoResults {
            Text("No Results", tableName: "Settings")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.groups) { group in
                            Text(verbatim: group.pane.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, SettingsWindow.Metrics.resultHeaderIndent)
                                .padding(.top, SettingsWindow.Metrics.resultHeaderTop)
                                .padding(.bottom, SettingsWindow.Metrics.resultHeaderBottom)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.entries, id: \.item) { entry in
                                row(entry)
                            }
                        }
                    }
                }
                .onChange(of: model.selection) { if let item = $0 { proxy.scrollTo(item) } }
            }
        }
    }

    private func row(_ entry: SettingsEntry) -> some View {
        let selected = model.selection == entry.item
        return Button { model.open(entry.item) } label: {
            Text(verbatim: entry.title)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(SettingsWindow.Metrics.resultPadding)
                .background(selected ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: SettingsWindow.Metrics.resultRadius))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, SettingsWindow.Metrics.searchInset)
        .id(entry.item)
        .accessibilityLabel(Text(verbatim: "\(entry.title), \(entry.pane.title)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
