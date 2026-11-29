import AppKit
import Foundation
import SwiftUI

struct AboutPane: View {
    let open: (URL) -> Void

    static let website = URL(string: "https://writronic.com/maclens")!

    enum Metrics {
        static let top: CGFloat = 20
        static let iconSize: CGFloat = 96
        static let iconCorner: CGFloat = 20
        static let iconToName: CGFloat = 14
        static let nameSize: CGFloat = 24
        static let nameToVersion: CGFloat = 14
        static let versionToTagline: CGFloat = 6
        static let taglineToMadeWith: CGFloat = 38
        static let madeWithToCopyright: CGFloat = 6
        static let copyrightToButtons: CGFloat = 14
        static let buttonsToLicence: CGFloat = 33
        static let buttonSpacing: CGFloat = 10
        static let stackedButtonSpacing: CGFloat = 8
        static let versionSize: CGFloat = 13
        static let taglineSize: CGFloat = 12
        static let madeWithSize: CGFloat = 14
        static let copyrightSize: CGFloat = 12
        static let buttonSize: CGFloat = 12
        static let licenceSize: CGFloat = 12
    }

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private var copyright: String { Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: Metrics.iconSize, height: Metrics.iconSize)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.iconCorner))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                .accessibilityHidden(true)
            Text(verbatim: "MacLens")
                .font(.system(size: Metrics.nameSize, weight: .bold, design: .rounded))
                .padding(.top, Metrics.iconToName)
            Text("Version \(version)", tableName: "Settings")
                .font(.system(size: Metrics.versionSize)).foregroundStyle(.secondary)
                .padding(.top, Metrics.nameToVersion)
            Text("Your favorite viewer for macOS.", tableName: "Welcome")
                .font(.system(size: Metrics.taglineSize)).foregroundStyle(.secondary)
                .padding(.top, Metrics.versionToTagline)
            Text("Made with ❤️", tableName: "Settings")
                .font(.system(size: Metrics.madeWithSize, weight: .semibold))
                .padding(.top, Metrics.taglineToMadeWith)
            Text(verbatim: copyright)
                .font(.system(size: Metrics.copyrightSize)).foregroundStyle(.secondary)
                .padding(.top, Metrics.madeWithToCopyright)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.buttonSpacing) { buttons }
                VStack(spacing: Metrics.stackedButtonSpacing) { buttons }
            }
            .font(.system(size: Metrics.buttonSize))
            .padding(.top, Metrics.copyrightToButtons)
            Text(verbatim: "GPL-3.0-or-later")
                .font(.system(size: Metrics.licenceSize)).foregroundStyle(.tertiary)
                .padding(.top, Metrics.buttonsToLicence)
        }
        .multilineTextAlignment(.center)
        .padding(.top, Metrics.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var buttons: some View {
        Button { open(Self.website) } label: { Text("Visit Website", tableName: "Settings") }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("about-website")
        Button {
            open(WelcomeContent.donate)
        } label: {
            Label { Text("Donate", tableName: "Welcome") } icon: { Image(systemName: "heart.fill") }
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("about-donate")
    }
}
