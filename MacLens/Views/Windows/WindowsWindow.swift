import SwiftUI

struct WindowsWindow: ViewModifier {
    let context: ViewerContext

    func body(content: Content) -> some View {
        content.background(WindowAccess { [model = context.model, windows = context.delegate.windows] in windows.attach(model, to: $0) })
    }
}
