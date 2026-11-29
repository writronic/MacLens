import AppKit
import SwiftUI

struct WelcomeContent: View {
    static let donate = URL(string: "https://writronic.com/donate")!
    static let repository = URL(string: "https://github.com/writronic/MacLens")!

    let page: WelcomePage
    var bundle: Bundle = .main
    let hasFullDiskAccess: Bool
    let turn: (WelcomePage?) -> Void
    let pressMain: () -> Void
    let grant: () -> Void
    let open: (URL) -> Void
    let engine: VideoEngineRowModel
    let reopen: @MainActor () throws -> Void
    let confirmRemove: (NSAlert) -> Bool

    var body: some View {
        VStack(spacing: WelcomeLayout.spacing) {
            WelcomePageView(page: page, bundle: bundle, hasFullDiskAccess: hasFullDiskAccess, grant: grant, open: open, engine: engine, reopen: reopen, confirmRemove: confirmRemove)
                .frame(maxHeight: .infinity, alignment: page.isCentred ? .center : .top)
            bottomRow
        }
        .padding(WelcomeLayout.padding)
        .controlSize(.large)
        .frame(width: WelcomeLayout.contentSize.width)
        .frame(minHeight: WelcomeLayout.contentSize.height)
    }

    private var bottomRow: some View {
        HStack(spacing: 0) {
            Button { turn(page.previous) } label: { Text("Back", tableName: "Welcome", bundle: bundle) }
                .disabled(page.previous == nil)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                ForEach(WelcomePage.allCases, id: \.self) { dot($0) }
            }
            .accessibilityHidden(true)
            Button(action: pressMain) {
                ZStack {
                    Text("Next", tableName: "Welcome", bundle: bundle).hidden()
                    Text("Let’s Go!", tableName: "Welcome", bundle: bundle).hidden()
                    mainLabel
                }
            }
            .keyboardShortcut(.defaultAction)
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var mainLabel: Text {
        page == .allSet ? Text("Let’s Go!", tableName: "Welcome", bundle: bundle) : Text("Next", tableName: "Welcome", bundle: bundle)
    }

    private func dot(_ dotPage: WelcomePage) -> some View {
        let diameter = WelcomeLayout.dotDiameter(current: dotPage == page)
        return Circle()
            .fill(dotPage == page ? Color.accentColor : Color.primary.opacity(0.45))
            .frame(width: diameter, height: diameter)
            .frame(width: WelcomeLayout.dotCell, height: WelcomeLayout.dotCell)
    }
}

private struct WelcomePageView: View {
    let page: WelcomePage
    let bundle: Bundle
    let hasFullDiskAccess: Bool
    let grant: () -> Void
    let open: (URL) -> Void
    @ObservedObject var engine: VideoEngineRowModel
    let reopen: @MainActor () throws -> Void
    let confirmRemove: (NSAlert) -> Bool

    var body: some View {
        VStack(spacing: WelcomeLayout.spacing) {
            switch page {
            case .welcome: welcomeBody
            case .support: supportBody
            case .allSet: allSetBody
            }
        }
        .multilineTextAlignment(.center)
        .frame(width: WelcomeLayout.columnWidth)
    }

    private var appIcon: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: WelcomeLayout.iconSize, height: WelcomeLayout.iconSize)
            .accessibilityHidden(true)
    }

    private var title: some View {
        Text(verbatim: page.title(bundle: bundle))
            .font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: Text) -> some View {
        text
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func card(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: WelcomeLayout.cardGap, content: rows)
            .multilineTextAlignment(.leading)
            .padding(WelcomeLayout.cardInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: WelcomeLayout.cardRadius, style: .continuous).fill(Color(nsColor: Availability.quaternaryFill)))
    }

    private var accessLine: some View {
        HStack(spacing: WelcomeLayout.accessGap) {
            HStack(spacing: WelcomeLayout.accessNameGap) {
                Circle()
                    .fill(Color(nsColor: WelcomeLayout.dotColor(granted: hasFullDiskAccess)))
                    .frame(width: WelcomeLayout.accessDot, height: WelcomeLayout.accessDot)
                Text("Full Disk Access", tableName: "Welcome", bundle: bundle)
                    .font(.callout)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Full Disk Access", tableName: "Welcome", bundle: bundle))
            .accessibilityValue(hasFullDiskAccess ? Text("Access granted", tableName: "Welcome", bundle: bundle) : Text("Access not granted", tableName: "Welcome", bundle: bundle))
            Spacer(minLength: 0)
            if !hasFullDiskAccess {
                Button(action: grant) { Text("Grant Permission", tableName: "Welcome", bundle: bundle) }
                    .controlSize(.regular)
            }
        }
        .frame(minHeight: WelcomeLayout.accessLineMinHeight)
    }

    @ViewBuilder
    private var welcomeBody: some View {
        appIcon
        VStack(spacing: WelcomeLayout.mottoGap) {
            title
            Text("Your favorite viewer for macOS.", tableName: "Welcome", bundle: bundle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        card {
            accessLine
            note(Text("MacLens needs Full Disk Access. Turn on MacLens in System Settings, then quit and reopen MacLens if macOS asks.", tableName: "Welcome", bundle: bundle))
        }
        engineCard
    }

    private var engineCard: some View {
        card {
            Text("Video Engine", tableName: "VideoEngine", bundle: engine.bundle)
                .font(.callout)
            VideoEngineChoices(model: engine, reopen: reopen, confirm: confirmRemove)
        }
        .controlSize(.regular)
        .opacity(engine.isKnown ? 1 : 0)
        .disabled(!engine.isKnown)
        .accessibilityHidden(!engine.isKnown)
        .task { await engine.follow() }
    }

    @ViewBuilder
    private var supportBody: some View {
        appIcon
        title
        Text("If you would like to support development, you can donate on the Writronic website.", tableName: "Welcome", bundle: bundle)
            .fixedSize(horizontal: false, vertical: true)
        Button { open(WelcomeContent.donate) } label: {
            Label { Text("Donate", tableName: "Welcome", bundle: bundle) } icon: { Image(systemName: "heart.fill") }
        }
        .buttonStyle(.borderedProminent)
        note(Text("Thank you for being here.", tableName: "Welcome", bundle: bundle))
        note(Text("A star on GitHub also helps more people find MacLens, and it means a lot.", tableName: "Welcome", bundle: bundle))
        Button { open(WelcomeContent.repository) } label: {
            Label { Text("Give a Star", tableName: "Welcome", bundle: bundle) } icon: { Image(systemName: "star") }
        }
    }

    @ViewBuilder
    private var allSetBody: some View {
        Image(systemName: "checkmark.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color(nsColor: .systemGreen))
            .font(.system(size: WelcomeLayout.tickSize))
            .accessibilityHidden(true)
        title
        Text("You can change any of this later in Settings.", tableName: "Welcome", bundle: bundle)
            .fixedSize(horizontal: false, vertical: true)
    }
}
