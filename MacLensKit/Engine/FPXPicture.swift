import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface

enum FPXPicture {
    private static let tileSide = 64
    private static let streamHeader = 28

    private enum Space {
        case gray
        case rgb
        case ycc
    }

    private struct Level {
        let number: Int
        let header: Data
        let data: Int
        let width: Int
        let height: Int
        let channels: Int
        let across: Int
        let table: Int
        let entryLength: Int
    }

    private struct Properties {
        let data: Data
        let values: [UInt32: Int]

        init(_ data: Data) throws {
            self.data = data
            values = try data.withUnsafeBytes { raw in
                let bytes = MetafileBytes(bytes: raw)
                guard try bytes.u16(0) == 0xFFFE, try bytes.u16(2) == 0 else { throw MacLensError.damaged }
                let section = try bytes.int(44)
                let length = try bytes.int(section)
                _ = try bytes.slice(section, length)
                let count = try bytes.int(section + 4)
                _ = try bytes.slice(section + 8, try bytes.product(count, 8))
                var values: [UInt32: Int] = [:]
                for index in 0..<count {
                    let offset = try bytes.int(section + 12 + index * 8)
                    guard offset >= 8, offset <= length - 4 else { throw MacLensError.damaged }
                    values[try bytes.u32(section + 8 + index * 8)] = section + offset
                }
                return values
            }
        }

        func blob(_ id: UInt32) throws -> Data? {
            guard let at = values[id] else { return nil }
            return try data.withUnsafeBytes { raw in
                let bytes = MetafileBytes(bytes: raw)
                guard try bytes.u32(at) == 0x41 else { throw MacLensError.damaged }
                return Data(try bytes.slice(at + 8, try bytes.int(at + 4)))
            }
        }

        func firstInVector(_ id: UInt32) throws -> UInt32? {
            guard let at = values[id] else { return nil }
            return try data.withUnsafeBytes { raw in
                let bytes = MetafileBytes(bytes: raw)
                guard try bytes.u32(at) == 0x1013 else { throw MacLensError.damaged }
                return try bytes.u32(at + 4) > 0 ? try bytes.u32(at + 8) : nil
            }
        }
    }

    static func size(_ data: Data) throws -> CGSize {
        let (_, _, levels) = try open(data)
        guard let largest = levels.last else { throw MacLensError.damaged }
        return CGSize(width: largest.width, height: largest.height)
    }

    static func decode(_ data: Data, fitting: CGSize?) throws -> (image: CGImage, canvas: CGSize) {
        let (file, contents, levels) = try open(data)
        guard let largest = levels.last else { throw MacLensError.damaged }
        let level = fitting.map { box in
            let scale = min(1, box.width / CGFloat(largest.width), box.height / CGFloat(largest.height))
            let needed = ceil(CGFloat(max(largest.width, largest.height)) * scale)
            return levels.first { CGFloat(max($0.width, $0.height)) >= needed } ?? largest
        } ?? largest
        try RasterPicture.checked(width: level.width, height: level.height)
        guard let colour = try contents.blob(0x0200_0002 | UInt32(level.number) << 16) else { throw MacLensError.damaged }
        let (space, alpha) = try model(colour, channels: level.channels)
        let stream = try file.stream(level.data)
        let image = try RasterPicture.sRGB(width: level.width, height: level.height) { out in
            try level.header.withUnsafeBytes { headerRaw in
                try stream.withUnsafeBytes { streamRaw in
                    let header = MetafileBytes(bytes: headerRaw)
                    let tiles = MetafileBytes(bytes: streamRaw)
                    for tileRow in 0..<(level.height + tileSide - 1) / tileSide {
                        for tileColumn in 0..<level.across {
                            try Task.checkCancellation()
                            let entry = streamHeader + level.table + (tileRow * level.across + tileColumn) * level.entryLength
                            let samples = try tile(
                                tiles, offset: try header.int(entry), size: try header.int(entry + 4), type: try header.u32(entry + 8),
                                subtype: try header.u32(entry + 12), channels: level.channels, space: space, contents: contents
                            )
                            let rows = min(tileSide, level.height - tileRow * tileSide)
                            let columns = min(tileSide, level.width - tileColumn * tileSide)
                            for y in 0..<rows {
                                for x in 0..<columns {
                                    let from = (y * tileSide + x) * level.channels
                                    let to = ((tileRow * tileSide + y) * level.width + tileColumn * tileSide + x) * 4
                                    pixel(samples, from, out, to, space: space, alpha: alpha)
                                }
                            }
                        }
                    }
                }
            }
        }
        return (image, CGSize(width: largest.width, height: largest.height))
    }

    private static func open(_ data: Data) throws -> (CompoundFile, Properties, [Level]) {
        let file = try CompoundFile(data)
        let stores = try numbered(file, in: 0, prefix: "Data Object Store ", digits: 6)
        guard !stores.isEmpty else { throw MacLensError.unsupportedFormat }
        let visible = try file.child("\u{5}Global Info", of: 0).flatMap { try Properties(file.stream($0)).firstInVector(0x0001_0100) }
        guard let store = stores.first(where: { UInt32($0.number) == visible }) ?? stores.min(by: { $0.number < $1.number }),
              let contents = try file.child("\u{5}Image Contents", of: store.index) else { throw MacLensError.damaged }
        let levels = try numbered(file, in: store.index, prefix: "Resolution ", digits: 4).map { resolution in
            guard resolution.number <= 255,
                  let header = try file.child("Subimage 0000 Header", of: resolution.index),
                  let data = try file.child("Subimage 0000 Data", of: resolution.index) else { throw MacLensError.damaged }
            return try level(resolution.number, header: try file.stream(header), data: data)
        }
        guard !levels.isEmpty else { throw MacLensError.damaged }
        return (file, try Properties(file.stream(contents)), levels.sorted { $0.number < $1.number })
    }

    private static func numbered(_ file: CompoundFile, in storage: Int, prefix: String, digits: Int) throws -> [(number: Int, index: Int)] {
        try file.children(of: storage).compactMap { index in
            let entry = file.entries[index]
            let name = entry.name.uppercased()
            guard entry.type == CompoundFile.storage, name.hasPrefix(prefix.uppercased()) else { return nil }
            let suffix = name.dropFirst(prefix.count)
            guard suffix.count == digits, suffix.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(suffix) else { return nil }
            return (number, index)
        }
    }

    private static func level(_ number: Int, header: Data, data: Int) throws -> Level {
        try header.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            let at = streamHeader
            let width = try bytes.int(at + 4)
            let height = try bytes.int(at + 8)
            let channels = try bytes.int(at + 24)
            let table = try bytes.int(at + 28)
            let entryLength = try bytes.int(at + 32)
            guard try bytes.int(at + 16) == tileSide, try bytes.int(at + 20) == tileSide,
                  width > 0, height > 0, (1...4).contains(channels), entryLength >= 16 else { throw MacLensError.damaged }
            let across = (width + tileSide - 1) / tileSide
            let (count, overflow) = across.multipliedReportingOverflow(by: (height + tileSide - 1) / tileSide)
            guard !overflow, count == (try bytes.int(at + 12)) else { throw MacLensError.damaged }
            _ = try bytes.slice(at + table, try bytes.product(count, entryLength))
            return Level(
                number: number, header: header, data: data, width: width, height: height,
                channels: channels, across: across, table: table, entryLength: entryLength
            )
        }
    }

    private static func model(_ colour: Data, channels: Int) throws -> (Space, Bool) {
        let codes = try colour.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            guard try bytes.int(0) >= 1, try bytes.int(4) == channels else { throw MacLensError.damaged }
            return try (0..<channels).map { try bytes.u32(8 + $0 * 4) }
        }
        let spaces = Set(codes.map { $0 >> 16 & 0x7FFF })
        let colours = codes.map { $0 & 0x7FFF }
        let alpha = colours.last == 0x7FFE
        guard spaces.count == 1, let space = spaces.first, Array(colours.dropLast(alpha ? 1 : 0)) == (space == 1 ? [0] : [0, 1, 2]) else {
            throw MacLensError.unsupportedFormat
        }
        switch space {
        case 1: return (.gray, alpha)
        case 2: return (.ycc, alpha)
        case 3: return (.rgb, alpha)
        default: throw MacLensError.unsupportedFormat
        }
    }

    private static func tile(
        _ tiles: MetafileBytes, offset: Int, size: Int, type: UInt32, subtype: UInt32, channels: Int, space: Space, contents: Properties
    ) throws -> [UInt8] {
        let count = tileSide * tileSide * channels
        switch type {
        case 0:
            guard size >= count else { throw MacLensError.damaged }
            return Array(try tiles.slice(streamHeader + offset, count))
        case 1:
            let value = (0..<channels).map { UInt8(truncatingIfNeeded: subtype >> (8 * $0)) }
            return Array(repeating: value, count: tileSide * tileSide).flatMap { $0 }
        case 2:
            return try jpeg(try tiles.slice(streamHeader + offset, size), subtype: subtype, channels: channels, space: space, contents: contents)
        case 0xFFFF_FFFF:
            throw MacLensError.damaged
        default:
            throw MacLensError.unsupportedFormat
        }
    }

    private static func jpeg(_ tile: UnsafeRawBufferPointer, subtype: UInt32, channels: Int, space: Space, contents: Properties) throws -> [UInt8] {
        let conversion = UInt8(truncatingIfNeeded: subtype >> 16)
        let selector = subtype >> 24
        guard channels == 1 || channels == 3, space != .ycc || conversion == 0 else { throw MacLensError.unsupportedFormat }
        guard conversion <= 1, tile.starts(with: [0xFF, 0xD8]) else { throw MacLensError.damaged }
        var stream: [UInt8] = [0xFF, 0xD8]
        if channels == 3 {
            stream += [0xFF, 0xEE, 0x00, 0x0E] + Array("Adobe".utf8) + [0x00, 0x64, 0x00, 0x00, 0x00, 0x00, conversion]
        }
        if selector != 0 {
            guard let tables = try contents.blob(0x0300_0001 | selector << 16), tables.count >= 4,
                  tables.starts(with: [0xFF, 0xD8]), tables.suffix(2).elementsEqual([0xFF, 0xD9]) else { throw MacLensError.damaged }
            stream += tables.dropFirst(2).dropLast(2)
        }
        stream += tile.dropFirst(2)
        guard let source = CGImageSourceCreateWithData(Data(stream) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == tileSide, image.height == tileSide,
              let imageSpace = image.colorSpace, imageSpace.numberOfComponents == channels else { throw MacLensError.damaged }
        let rowBytes = tileSide * (channels == 1 ? 1 : 4)
        var drawn = [UInt8](repeating: 0, count: rowBytes * tileSide)
        let painted = drawn.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress, width: tileSide, height: tileSide, bitsPerComponent: 8, bytesPerRow: rowBytes, space: imageSpace,
                bitmapInfo: (channels == 1 ? CGImageAlphaInfo.none : .noneSkipLast).rawValue
            ) else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: tileSide, height: tileSide))
            return true
        }
        guard painted else { throw MacLensError.damaged }
        return channels == 1 ? drawn : drawn.enumerated().compactMap { $0.offset % 4 == 3 ? nil : $0.element }
    }

    private static func pixel(_ samples: [UInt8], _ from: Int, _ out: UnsafeMutableRawBufferPointer, _ to: Int, space: Space, alpha: Bool) {
        let colours = space == .gray ? 1 : 3
        let opacity = alpha ? samples[from + colours] : 255
        switch space {
        case .gray:
            let value = min(samples[from], opacity)
            out[to] = value
            out[to + 1] = value
            out[to + 2] = value
        case .rgb:
            for channel in 0..<3 { out[to + channel] = min(samples[from + channel], opacity) }
        case .ycc:
            guard opacity > 0 else { return }
            let plain = { (channel: Int) in Double(min(255, Int(samples[from + channel]) * 255 / Int(opacity))) }
            let luma = plain(0) * 1.402 / 255
            let red = luma + (plain(2) - 137) / 135.64
            let blue = luma + (plain(1) - 156) / 111.40
            let green = (luma - 0.299 * red - 0.114 * blue) / 0.587
            out[to] = encoded(red, opacity)
            out[to + 1] = encoded(green, opacity)
            out[to + 2] = encoded(blue, opacity)
        }
        out[to + 3] = opacity
    }

    private static func encoded(_ value: Double, _ opacity: UInt8) -> UInt8 {
        let index = min(max(Int(((value + 1) * 1024).rounded()), 0), photoYCC.count - 1)
        return UInt8((Int(photoYCC[index]) * Int(opacity) + 127) / 255)
    }

    private static let photoYCC: [UInt8] = (0..<3072).map { index in
        let value = Double(index) / 1024 - 1
        let linear = min(max(value < 0.081 ? value / 4.5 : pow((value + 0.099) / 1.099, 1 / 0.45), 0), 1)
        let encoded = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
        return UInt8((encoded * 255).rounded())
    }
}
