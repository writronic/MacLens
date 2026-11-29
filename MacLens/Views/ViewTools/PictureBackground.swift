import AppKit
import CoreGraphics
import Foundation
import SwiftUI

nonisolated enum PictureBackground: String, CaseIterable, Sendable {
    case transparent, noise, checkerboard, largeCheckerboard, white, lightGray, gray
    case translucentGray, translucentDarkGray, nearBlack, darkGray, windowColor

    static let squareLight: UInt8 = 230
    static let squareDark: UInt8 = 191
    static let noiseSide = 128

    private static let cycle = allCases.filter { $0 != .windowColor }

    static let noiseTile: CGImage? = {
        var state: UInt64 = 0x4D61_634C_656E_73
        var bytes = [UInt8](repeating: 255, count: noiseSide * noiseSide * 4)
        for pixel in 0..<noiseSide * noiseSide {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            mixed ^= mixed >> 31
            let grey = UInt8(96 + mixed % 65)
            bytes[pixel * 4] = grey
            bytes[pixel * 4 + 1] = grey
            bytes[pixel * 4 + 2] = grey
        }
        return image(bytes, side: noiseSide)
    }()

    @MainActor static func advance(in defaults: UserDefaults) {
        defaults.set(ViewToolsOptions.background.read(defaults).next.rawValue, forKey: ViewToolsOptions.background.key)
    }

    static func checkerTile(square: Int, scale: CGFloat) -> CGImage? {
        let cell = Int((CGFloat(square) * scale).rounded())
        let side = cell * 2
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let grey = (x / cell + y / cell).isMultiple(of: 2) ? squareLight : squareDark
                let offset = (y * side + x) * 4
                bytes[offset] = grey
                bytes[offset + 1] = grey
                bytes[offset + 2] = grey
            }
        }
        return image(bytes, side: side)
    }

    var next: PictureBackground {
        guard let index = Self.cycle.firstIndex(of: self) else { return Self.cycle[0] }
        return Self.cycle[(index + 1) % Self.cycle.count]
    }

    func color(scale: CGFloat) -> NSColor {
        switch self {
        case .transparent: .clear
        case .noise: Self.tiled(Self.noiseTile, scale: scale)
        case .checkerboard: Self.tiled(Self.checkerTile(square: 8, scale: scale), scale: scale)
        case .largeCheckerboard: Self.tiled(Self.checkerTile(square: 16, scale: scale), scale: scale)
        case .white: Self.grey(1)
        case .lightGray: Self.grey(0.8)
        case .gray: Self.grey(0.6)
        case .translucentGray: Self.grey(0.4, alpha: 0.8)
        case .translucentDarkGray: Self.grey(0.2, alpha: 0.8)
        case .nearBlack: Self.grey(0.02)
        case .darkGray: Self.grey(0.2)
        case .windowColor: .windowBackgroundColor
        }
    }

    var title: String {
        switch self {
        case .transparent: String(localized: "Transparent", table: "ViewTools")
        case .noise: String(localized: "Noise", table: "ViewTools")
        case .checkerboard: String(localized: "Checkerboard", table: "ViewTools")
        case .largeCheckerboard: String(localized: "Large Checkerboard", table: "ViewTools")
        case .white: String(localized: "White", table: "ViewTools")
        case .lightGray: String(localized: "Light Gray", table: "ViewTools")
        case .gray: String(localized: "Gray", table: "ViewTools")
        case .translucentGray: String(localized: "Translucent Gray", table: "ViewTools")
        case .translucentDarkGray: String(localized: "Translucent Dark Gray", table: "ViewTools")
        case .nearBlack: String(localized: "Near Black", table: "ViewTools")
        case .darkGray: String(localized: "Dark Gray", table: "ViewTools")
        case .windowColor: String(localized: "Window Color", table: "ViewTools")
        }
    }

    var name: Text { Text(verbatim: title) }

    private static func grey(_ value: CGFloat, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: value, green: value, blue: value, alpha: alpha)
    }

    private static func tiled(_ tile: CGImage?, scale: CGFloat) -> NSColor {
        guard let tile else { return .clear }
        return NSColor(patternImage: NSImage(cgImage: tile, size: NSSize(width: CGFloat(tile.width) / scale, height: CGFloat(tile.height) / scale)))
    }

    private static func image(_ bytes: [UInt8], side: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
