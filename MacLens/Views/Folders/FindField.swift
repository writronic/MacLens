import SwiftUI

struct FindField: View {
    let find: FindModel
    @Environment(\.isSearching) private var isSearching

    var body: some View {
        Color.clear.onChange(of: isSearching) { [find] in find.searching($0) }
    }
}
