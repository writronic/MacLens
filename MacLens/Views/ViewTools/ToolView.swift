import AppKit
import SwiftUI

struct ToolView: View {
    enum Place {
        case toolbar, statusBar
    }

    let item: ViewerToolbar.Item
    let show: ToolbarShow
    let inputs: ViewerToolbar.Inputs
    let model: ViewerModel
    let zoom: ZoomModel
    let slideshow: SlideshowModel
    let tools: ToolsItems
    let navigation: NavigationItems
    var place = Place.toolbar

    var body: some View {
        let bar: BarSlot.Bar = place == .statusBar ? .bottom : .top
        styled
            .accessibilityAction(named: Text(verbatim: BarMenus.title(.across, from: bar))) { move(.across) }
            .accessibilityAction(named: Text(verbatim: BarMenus.title(.left, from: bar))) { move(.left) }
            .accessibilityAction(named: Text(verbatim: BarMenus.title(.right, from: bar))) { move(.right) }
            .accessibilityAction(named: Text(verbatim: BarMenus.title(.remove, from: bar))) { move(.remove) }
    }

    private func move(_ move: BarMove) {
        if let tool = BarTool(item: item) { BarMenus.run(move, on: tool, in: model.defaults) }
    }

    @ViewBuilder private var styled: some View {
        switch place {
        case .toolbar:
            if show == .textOnly {
                tool.labelStyle(.titleOnly)
            } else {
                tool
            }
        case .statusBar:
            switch show {
            case .iconOnly: tool.labelStyle(.iconOnly)
            case .iconAndText: tool.labelStyle(.titleAndIcon)
            case .textOnly: tool.labelStyle(.titleOnly)
            }
        }
    }

    static func symbol(_ item: ViewerToolbar.Item) -> String {
        switch item {
        case .open: "folder"
        case .zoomOut: "minus.magnifyingglass"
        case .zoomIn: "plus.magnifyingglass"
        case .actualSize: "1.magnifyingglass"
        case .zoomToFit: "arrow.up.left.and.down.right.magnifyingglass"
        case .previous: "chevron.left"
        case .next: "chevron.right"
        case .rotateLeft: "rotate.left"
        case .rotateRight: "rotate.right"
        case .flipHorizontal: "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .tools: "wrench.and.screwdriver"
        case .navigation: "arrow.left.arrow.right"
        case .quickSettings: "slider.horizontal.3"
        case .share: "square.and.arrow.up"
        }
    }

    static func title(_ item: ViewerToolbar.Item) -> Text {
        switch item {
        case .open: Text("Open", tableName: "ViewTools")
        case .zoomOut: Text("Zoom Out", tableName: "Zoom")
        case .zoomIn: Text("Zoom In", tableName: "Zoom")
        case .actualSize: Text("Actual Size", tableName: "Zoom")
        case .zoomToFit: Text("Zoom to Fit", tableName: "Zoom")
        case .previous: Text("Previous Item", tableName: "ViewTools")
        case .next: Text("Next Item", tableName: "ViewTools")
        case .rotateLeft: Text("Rotate Left", tableName: "ViewTools")
        case .rotateRight: Text("Rotate Right", tableName: "ViewTools")
        case .flipHorizontal: Text("Flip Horizontal", tableName: "ViewTools")
        case .tools: Text("Tools", tableName: "ViewTools")
        case .navigation: Text("Navigation", tableName: "ViewTools")
        case .quickSettings: Text("Quick Settings", tableName: "ViewTools")
        case .share: Text("Share", tableName: "ViewTools")
        }
    }

    @ViewBuilder private var tool: some View {
        switch item {
        case .open, .zoomOut, .zoomIn, .actualSize, .zoomToFit, .rotateLeft, .rotateRight: button(Self.symbol(item), Self.title(item))
        case .previous: step(Self.symbol(item), short: Text("Previous", tableName: "ViewTools"), name: Self.title(item))
        case .next: step(Self.symbol(item), short: Text("Next", tableName: "ViewTools"), name: Self.title(item))
        case .flipHorizontal: flip
        case .tools: menu(Self.symbol(item), Self.title(item)) { tools }
        case .navigation:
            menu(Self.symbol(item), Self.title(item)) {
                navigation
                Divider()
                SlideshowItems(slideshow: slideshow)
            }
        case .quickSettings: menu(Self.symbol(item), Self.title(item)) { QuickSettingsItems() }
        case .share:
            if place == .statusBar {
                ShareLink(items: inputs.file.map { [$0] } ?? []) { barLabel(Self.symbol(item), Self.title(item)) }
                    .buttonStyle(StatusButtonStyle(width: StatusBar.button, padded: show != .iconOnly))
                    .disabled(!inputs.enables(.share))
            } else {
                ShareLink(items: inputs.file.map { [$0] } ?? []) {
                    Label {
                        Self.title(item)
                    } icon: {
                        Image(systemName: Self.symbol(item))
                    }
                }
                .disabled(!inputs.enables(.share))
            }
        }
    }

    @ViewBuilder private var flip: some View {
        let symbol = Self.symbol(.flipHorizontal)
        let title = Self.title(.flipHorizontal)
        let flipped = Binding(get: { inputs.flipped }, set: { _ in ViewerToolbar.run(.flipHorizontal, model: model, zoom: zoom) })
        if place == .statusBar {
            Toggle(isOn: flipped) { barLabel(symbol, title) }
                .toggleStyle(StatusToggleStyle(padded: show != .iconOnly))
                .disabled(!inputs.enables(.flipHorizontal))
        } else {
            Toggle(isOn: flipped) {
                Label {
                    title
                } icon: {
                    Image(systemName: symbol)
                }
            }
            .toggleStyle(.button)
            .disabled(!inputs.enables(.flipHorizontal))
        }
    }

    private func barLabel(_ symbol: String, _ title: Text) -> some View {
        Label {
            title.font(.system(size: 11))
        } icon: {
            Image(systemName: symbol).font(.system(size: 14))
        }
    }

    @ViewBuilder private func button(_ symbol: String, _ title: Text, half: Bool = false) -> some View {
        if place == .statusBar {
            Button { ViewerToolbar.run(item, model: model, zoom: zoom) } label: { barLabel(symbol, title) }
                .buttonStyle(StatusButtonStyle(width: half ? StatusBar.half : StatusBar.button, padded: show != .iconOnly, half: half))
                .disabled(!inputs.enables(item))
        } else {
            Button { ViewerToolbar.run(item, model: model, zoom: zoom) } label: {
                Label {
                    title
                } icon: {
                    Image(systemName: symbol)
                }
            }
            .disabled(!inputs.enables(item))
        }
    }

    private func step(_ symbol: String, short: Text, name: Text) -> some View {
        button(symbol, show == .iconOnly ? name : short, half: place == .statusBar)
            .help(name)
            .accessibilityLabel(name)
    }

    @ViewBuilder private func menu<Content: View>(_ symbol: String, _ title: Text, @ViewBuilder content: @escaping () -> Content) -> some View {
        if place == .statusBar {
            Menu(content: content) { barLabel(symbol, title) }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.visible)
                .modifier(StatusLook(width: StatusBar.menu, padded: show != .iconOnly))
                .accessibilityLabel(title)
                .disabled(!inputs.enables(item))
        } else {
            Menu(content: content) {
                Label {
                    title
                } icon: {
                    Image(systemName: symbol)
                }
            }
            .menuIndicator(.visible)
            .accessibilityLabel(title)
            .disabled(!inputs.enables(item))
        }
    }
}

struct StatusLook: ViewModifier {
    let width: CGFloat
    let padded: Bool
    var half = false
    var pressed = false
    var lit = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func body(content: Content) -> some View {
        let active = isEnabled && (hovered || pressed)
        content
            .foregroundStyle(Color(nsColor: isEnabled && hovered ? .labelColor : .secondaryLabelColor))
            .padding(.horizontal, padded ? 8 : 0)
            .frame(minWidth: width, minHeight: StatusBar.button)
            .background {
                if half {
                    Rectangle().fill(Color(nsColor: active || lit ? Availability.tertiaryFill : .clear))
                } else {
                    Availability.statusButtonFace(active: active, lit: lit)
                }
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { hovered = $0 }
    }
}

struct StatusButtonStyle: ButtonStyle {
    let width: CGFloat
    let padded: Bool
    var half = false
    var lit = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(StatusLook(width: width, padded: padded, half: half, pressed: configuration.isPressed, lit: lit))
    }
}

struct StatusToggleStyle: ToggleStyle {
    let padded: Bool

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(StatusButtonStyle(width: StatusBar.button, padded: padded, lit: configuration.isOn))
            .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
