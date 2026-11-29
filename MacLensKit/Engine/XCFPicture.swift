import CoreGraphics
import Foundation
import MacLensInterface
import zlib

enum XCFPicture {
    private static let tileSide = 64
    private static let maxDepth = 32

    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var position: Int
        var wide = false

        func at(_ offset: Int) -> Reader {
            var copy = self
            copy.position = offset
            return copy
        }

        mutating func skip(_ count: Int) throws {
            guard count >= 0, bytes.count - position >= count else { throw MacLensError.damaged }
            position += count
        }

        mutating func byte() throws -> UInt8 {
            guard position < bytes.count else { throw MacLensError.damaged }
            defer { position += 1 }
            return bytes[position]
        }

        mutating func word() throws -> UInt32 {
            guard bytes.count - position >= 4 else { throw MacLensError.damaged }
            defer { position += 4 }
            return bytes[position..<position + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }

        mutating func size() throws -> Int {
            Int(try word())
        }

        mutating func pointer() throws -> Int {
            let high: UInt64 = wide ? UInt64(try word()) << 32 : 0
            guard let offset = Int(exactly: high | UInt64(try word())), offset < bytes.count else { throw MacLensError.damaged }
            return offset
        }

        mutating func properties() throws -> [(type: UInt32, at: Int, length: Int)] {
            var list: [(type: UInt32, at: Int, length: Int)] = []
            while true {
                let type = try word()
                let length = try size()
                if type == 0 { return list }
                list.append((type, position, length))
                if type == 1 {
                    var count = at(position)
                    let colors = try count.size()
                    try skip(4 + 3 * colors)
                } else {
                    try skip(length)
                }
            }
        }
    }

    private struct Precision {
        let bytes: Int
        let float: Bool
        let linear: Bool
    }

    private struct Image {
        let width: Int
        let height: Int
        let base: UInt32
        let precision: Precision
        var compression: UInt8 = 0
        var colormap: [UInt8] = []
        var layers: [Int] = []
    }

    private struct Layer {
        let width: Int
        let height: Int
        let type: UInt32
        var x = 0
        var y = 0
        var opacity: Float = 1
        var visible = true
        var applyMask = true
        var group = false
        var path: [UInt32]?
        var pixels = 0
        var mask = 0
        var mode = Mode()
    }

    private struct Tiles {
        let bytes: UnsafeRawBufferPointer
        let width: Int
        let height: Int
        let bpp: Int
        let pointers: [Int]
    }

    static func size(_ data: Data) throws -> CGSize {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) throws -> CGSize in
            let (_, _, width, height) = try header(bytes)
            return CGSize(width: width, height: height)
        }
    }

    private static func header(_ bytes: UnsafeRawBufferPointer) throws -> (Reader, Int, Int, Int) {
        guard bytes.count >= 14, bytes.starts(with: Array("gimp xcf ".utf8)), bytes[13] == 0 else { throw MacLensError.damaged }
        let tag = String(decoding: bytes[9..<13], as: UTF8.self)
        let version: Int
        if tag == "file" {
            version = 0
        } else if tag.first == "v", let number = Int(tag.dropFirst()), number >= 0 {
            version = number
        } else {
            throw MacLensError.damaged
        }
        var reader = Reader(bytes: bytes, position: 14, wide: version >= 11)
        let width = try reader.size()
        let height = try reader.size()
        guard width > 0, height > 0 else { throw MacLensError.damaged }
        return (reader, version, width, height)
    }

    private static func image(_ bytes: UnsafeRawBufferPointer) throws -> (Image, Reader) {
        let (start, version, width, height) = try header(bytes)
        var reader = start
        let base = try reader.word()
        guard base <= 2 else { throw MacLensError.damaged }
        let precision: Precision
        if version < 4 {
            precision = Precision(bytes: 1, float: false, linear: false)
        } else {
            let code = Int(try reader.word())
            guard version >= 7, code % 50 == 0, let size = [1: 1, 2: 2, 3: 4, 5: 2, 6: 4, 7: 8][code / 100] else {
                throw MacLensError.unsupportedFormat
            }
            precision = Precision(bytes: size, float: code >= 500, linear: code % 100 == 0)
        }
        var image = Image(width: width, height: height, base: base, precision: precision)
        for property in try reader.properties() {
            var payload = reader.at(property.at)
            switch property.type {
            case 1:
                let colors = try payload.size()
                try payload.skip(3 * colors)
                image.colormap = Array(bytes[property.at + 4..<payload.position])
            case 17:
                image.compression = try payload.byte()
            default:
                break
            }
        }
        guard image.compression <= 2 else { throw MacLensError.unsupportedFormat }
        while true {
            let pointer = try reader.pointer()
            if pointer == 0 { break }
            image.layers.append(pointer)
        }
        return (image, reader)
    }

    private static func layer(_ reader: Reader, at offset: Int) throws -> Layer {
        var reader = reader.at(offset)
        let width = try reader.size()
        let height = try reader.size()
        let type = try reader.word()
        guard type <= 5 else { throw MacLensError.damaged }
        let name = try reader.size()
        try reader.skip(name)
        var layer = Layer(width: width, height: height, type: type)
        var code: UInt32 = 0
        var spaces: [UInt32: Int32] = [:]
        for property in try reader.properties() {
            var payload = reader.at(property.at)
            switch property.type {
            case 6: layer.opacity = Float(try payload.word()) / 255
            case 7: code = try payload.word()
            case 8: layer.visible = try payload.word() != 0
            case 11: layer.applyMask = try payload.word() != 0
            case 15:
                layer.x = Int(Int32(bitPattern: try payload.word()))
                layer.y = Int(Int32(bitPattern: try payload.word()))
            case 29: layer.group = true
            case 30: layer.path = try (0..<property.length / 4).map { _ in try payload.word() }
            case 33: layer.opacity = Float(bitPattern: try payload.word())
            case 35, 36, 37: spaces[property.type] = Int32(bitPattern: try payload.word())
            default: break
            }
        }
        layer.mode = try Mode(code: code, combine: spaces[35], composite: spaces[36], blend: spaces[37])
        layer.pixels = try reader.pointer()
        layer.mask = try reader.pointer()
        return layer
    }

    private static func mask(_ reader: Reader, of layer: Layer) throws -> Int {
        var reader = reader.at(layer.mask)
        guard try reader.size() == layer.width, try reader.size() == layer.height else { throw MacLensError.damaged }
        let name = try reader.size()
        try reader.skip(name)
        _ = try reader.properties()
        return try reader.pointer()
    }

    private static func tiles(_ reader: Reader, at offset: Int, width: Int, height: Int, bpp: Int) throws -> Tiles {
        var reader = reader.at(offset)
        guard try reader.size() == width, try reader.size() == height, try reader.size() == bpp else { throw MacLensError.damaged }
        let level = try reader.pointer()
        reader = reader.at(level)
        guard try reader.size() == width, try reader.size() == height else { throw MacLensError.damaged }
        let count = ((width + tileSide - 1) / tileSide) * ((height + tileSide - 1) / tileSide)
        guard count <= (reader.bytes.count - reader.position) / (reader.wide ? 8 : 4) else { throw MacLensError.damaged }
        return Tiles(bytes: reader.bytes, width: width, height: height, bpp: bpp, pointers: try (0..<count).map { _ in try reader.pointer() })
    }

    private static func tile(_ tiles: Tiles, _ index: Int, width: Int, height: Int, compression: UInt8) throws -> [UInt8] {
        let bytes = tiles.bytes
        let start = tiles.pointers[index]
        let next = index + 1 < tiles.pointers.count ? tiles.pointers[index + 1] : 0
        let end = next > start ? next : bytes.count
        let pixels = width * height
        let count = pixels * tiles.bpp
        switch compression {
        case 0:
            guard bytes.count - start >= count else { throw MacLensError.damaged }
            return Array(bytes[start..<start + count])
        case 1:
            return try rle(bytes[start..<end], pixels: pixels, bpp: tiles.bpp)
        default:
            let length = min(end - start, Int(compressBound(uLong(count))))
            let inflated = try VectorPicture.gunzip(Data(bytes[start..<start + length]), windowBits: 15, limit: count)
            guard inflated.count == count else { throw MacLensError.damaged }
            return [UInt8](inflated)
        }
    }

    private static func rle(_ input: Slice<UnsafeRawBufferPointer>, pixels: Int, bpp: Int) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: pixels * bpp)
        var position = input.startIndex
        func next() throws -> Int {
            guard position < input.endIndex else { throw MacLensError.damaged }
            defer { position += 1 }
            return Int(input[position])
        }
        for plane in 0..<bpp {
            var filled = 0
            while filled < pixels {
                let code = try next()
                let length: Int
                if code < 127 {
                    length = code + 1
                } else if code > 128 {
                    length = 256 - code
                } else {
                    length = try next() << 8 | next()
                }
                guard length <= pixels - filled else { throw MacLensError.damaged }
                if code < 128 {
                    let value = UInt8(try next())
                    for offset in filled..<filled + length { output[offset * bpp + plane] = value }
                } else {
                    for offset in filled..<filled + length { output[offset * bpp + plane] = UInt8(try next()) }
                }
                filled += length
            }
        }
        return output
    }

    private static func sample(_ tile: [UInt8], _ offset: Int, _ precision: Precision) -> Float {
        var bits: UInt64 = 0
        for index in offset..<offset + precision.bytes { bits = bits << 8 | UInt64(tile[index]) }
        switch (precision.float, precision.bytes) {
        case (false, _): return Float(bits) / Float((UInt64(1) << (8 * precision.bytes)) - 1)
        case (true, 2): return half(UInt16(bits))
        case (true, 4): return Float(bitPattern: UInt32(bits))
        default: return Float(Double(bitPattern: bits))
        }
    }

    private static func half(_ bits: UInt16) -> Float {
        let sign: Float = bits & 0x8000 == 0 ? 1 : -1
        let exponent = Int(bits >> 10 & 0x1F)
        let fraction = Float(bits & 0x3FF)
        switch exponent {
        case 0: return sign * fraction * 0x1p-24
        case 31: return fraction == 0 ? sign * .infinity : .nan
        default: return sign * (1 + fraction / 1024) * Float(sign: .plus, exponent: exponent - 15, significand: 1)
        }
    }

    private static func unit(_ value: Float) -> Float {
        value > 0 ? min(value, 1) : 0
    }

    private static func perceptual(_ value: Float) -> Float {
        let value = unit(value)
        return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    private static func over(_ target: inout [UInt8], _ at: Int, _ color: (Float, Float, Float, Float), alpha: Float) {
        let below = Float(target[at + 3]) / 255 * (1 - alpha)
        let total = alpha + below
        func mix(_ channel: Int, _ value: Float) {
            target[at + channel] = UInt8(((unit(value) * alpha + Float(target[at + channel]) / 255 * below) / total * 255).rounded())
        }
        mix(0, color.0)
        mix(1, color.1)
        mix(2, color.2)
        target[at + 3] = UInt8((total * 255).rounded())
    }

    static func decode(_ data: Data, fitting: CGSize?) throws -> (image: CGImage, canvas: CGSize) {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) throws -> (image: CGImage, canvas: CGSize) in
            let (image, reader) = try XCFPicture.image(bytes)
            let work = try RasterPicture.workSize(width: image.width, height: image.height, fitting: fitting)
            let layers = try image.layers.map { try layer(reader, at: $0) }
            let stack = try tree(layers)
            let composer = Composer(
                reader: reader, image: image, layers: layers, children: stack.children, width: work.width,
                xs: (0..<work.width).map { (2 * $0 + 1) * image.width / (2 * work.width) },
                ys: (0..<work.height).map { (2 * $0 + 1) * image.height / (2 * work.height) }
            )
            var pixels = [UInt8](repeating: 0, count: work.width * work.height * 4)
            try composer.compose(stack.roots, into: &pixels)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw MacLensError.cannotOpen }
            let picture = try RasterPicture.image(Data(pixels), width: work.width, height: work.height, space: space, alpha: .last)
            return (picture, CGSize(width: image.width, height: image.height))
        }
    }

    private static func tree(_ layers: [Layer]) throws -> (roots: [Int], children: [[Int]]) {
        var top: UInt32 = 0
        var paths: [[UInt32]] = []
        for layer in layers {
            if let path = layer.path {
                paths.append(path)
            } else {
                paths.append([top])
                top &+= 1
            }
        }
        var groups: [[UInt32]: Int] = [:]
        for (index, layer) in layers.enumerated() where layer.group {
            groups[paths[index]] = index
        }
        var roots: [Int] = []
        var children = [[Int]](repeating: [], count: layers.count)
        for (index, path) in paths.enumerated() {
            guard !path.isEmpty, path.count <= maxDepth else { throw MacLensError.damaged }
            if path.count == 1 {
                roots.append(index)
            } else {
                guard let parent = groups[Array(path.dropLast())] else { throw MacLensError.damaged }
                children[parent].append(index)
            }
        }
        return (roots, children)
    }

    private struct Composer {
        let reader: Reader
        let image: Image
        let layers: [Layer]
        let children: [[Int]]
        let width: Int
        let xs: [Int]
        let ys: [Int]

        func compose(_ items: [Int], into target: inout [UInt8], bottom: Bool = true) throws {
            var bottom = bottom
            for index in items.reversed() {
                let layer = layers[index]
                guard layer.visible else { continue }
                let first = bottom
                bottom = false
                guard layer.opacity > 0 else { continue }
                let mode = first && !layer.mode.keepsOnBottom ? Mode() : layer.mode
                var mask: Tiles?
                if layer.mask != 0, layer.applyMask {
                    mask = try tiles(reader, at: XCFPicture.mask(reader, of: layer), width: layer.width, height: layer.height, bpp: image.precision.bytes)
                }
                if layer.group, mode.op == .passThrough, layer.opacity == 1, mask == nil {
                    try compose(children[index], into: &target, bottom: first)
                } else if layer.group {
                    var buffer = [UInt8](repeating: 0, count: target.count)
                    try compose(children[index], into: &buffer)
                    let group = buffer
                    let area = mask == nil
                        ? (x: 0, y: 0, width: image.width, height: image.height)
                        : (x: layer.x, y: layer.y, width: layer.width, height: layer.height)
                    try paint(area, pixels: nil, mask: mask, opacity: layer.opacity, mode: mode, onto: &target) { _, _, output in
                        (Float(group[output]) / 255, Float(group[output + 1]) / 255, Float(group[output + 2]) / 255, Float(group[output + 3]) / 255)
                    }
                } else {
                    let channels = [3, 4, 1, 2, 1, 2][Int(layer.type)]
                    let indexed = layer.type >= 4
                    let pixels = try tiles(
                        reader, at: layer.pixels, width: layer.width, height: layer.height,
                        bpp: channels * (indexed ? 1 : image.precision.bytes)
                    )
                    try paint((layer.x, layer.y, layer.width, layer.height), pixels: pixels, mask: mask, opacity: layer.opacity, mode: mode, onto: &target) { tile, local, _ in
                        color(tile, local, channels: channels, indexed: indexed)
                    }
                }
            }
        }

        private func color(_ tile: [UInt8], _ pixel: Int, channels: Int, indexed: Bool) -> (Float, Float, Float, Float) {
            let start = pixel * channels
            if indexed {
                let entry = Int(tile[start]) * 3
                let alpha: Float = channels == 2 && tile[start + 1] < 128 ? 0 : 1
                guard entry + 2 < image.colormap.count else { return (0, 0, 0, alpha) }
                return (Float(image.colormap[entry]) / 255, Float(image.colormap[entry + 1]) / 255, Float(image.colormap[entry + 2]) / 255, alpha)
            }
            let precision = image.precision
            let value = { (channel: Int) -> Float in
                let sample = XCFPicture.sample(tile, (start + channel) * precision.bytes, precision)
                return precision.linear ? XCFPicture.perceptual(sample) : sample
            }
            let opaque = channels % 2 == 1
            let alpha = opaque ? 1 : XCFPicture.sample(tile, (start + channels - 1) * precision.bytes, precision)
            if channels <= 2 {
                let gray = value(0)
                return (gray, gray, gray, alpha)
            }
            return (value(0), value(1), value(2), alpha)
        }

        private func paint(
            _ area: (x: Int, y: Int, width: Int, height: Int), pixels: Tiles?, mask: Tiles?, opacity: Float, mode: Mode, onto target: inout [UInt8],
            source: (_ tile: [UInt8], _ local: Int, _ output: Int) -> (Float, Float, Float, Float)
        ) throws {
            let precision = image.precision
            for row in 0..<(area.height + tileSide - 1) / tileSide {
                try Task.checkCancellation()
                let top = area.y + row * tileSide
                let tileHeight = min(tileSide, area.height - row * tileSide)
                let rows = first(ys, atLeast: top)..<first(ys, atLeast: top + tileHeight)
                guard !rows.isEmpty else { continue }
                let across = (area.width + tileSide - 1) / tileSide
                for column in 0..<across {
                    let left = area.x + column * tileSide
                    let tileWidth = min(tileSide, area.width - column * tileSide)
                    let columns = first(xs, atLeast: left)..<first(xs, atLeast: left + tileWidth)
                    guard !columns.isEmpty else { continue }
                    let index = row * across + column
                    let data = try pixels.map { try tile($0, index, width: tileWidth, height: tileHeight, compression: image.compression) } ?? []
                    let cover = try mask.map { try tile($0, index, width: tileWidth, height: tileHeight, compression: image.compression) }
                    for outputRow in rows {
                        for outputColumn in columns {
                            let local = (ys[outputRow] - top) * tileWidth + xs[outputColumn] - left
                            let output = (outputRow * width + outputColumn) * 4
                            let coverage = cover.map { opacity * sample($0, local * precision.bytes, precision) } ?? opacity
                            blend(&target, output, source(data, local, output), coverage, mode)
                        }
                    }
                }
            }
        }

        private func first(_ values: [Int], atLeast bound: Int) -> Int {
            var (low, high) = (0, values.count)
            while low < high {
                let middle = (low + high) / 2
                if values[middle] < bound { low = middle + 1 } else { high = middle }
            }
            return low
        }
    }
}

extension XCFPicture {
    fileprivate enum Space { case perceptual, linear, lab }

    fileprivate enum Combine { case union, clipToBackdrop, clipToLayer, intersection }

    fileprivate enum Op {
        case normal, dissolve, behind, multiply, screen, overlay, softLight, difference, addition, subtract
        case darken, lighten, hueHSV, saturationHSV, colorHSL, valueHSV, divide, dodge, burn, hardLight
        case grainExtract, grainMerge, vividLight, pinLight, linearLight, hardMix, exclusion, linearBurn
        case lumaDarken, lumaLighten, luminance, colorErase, erase, merge, split, passThrough
        case lchHue, lchChroma, lchColor, lchLightness
    }

    fileprivate static let ops: [Op] = [
        .normal, .dissolve, .behind, .multiply, .screen, .softLight, .difference, .addition, .subtract, .darken,
        .lighten, .hueHSV, .saturationHSV, .colorHSL, .valueHSV, .divide, .dodge, .burn, .hardLight, .softLight,
        .grainExtract, .grainMerge, .colorErase, .overlay, .lchHue, .lchChroma, .lchColor, .lchLightness,
        .normal, .behind, .multiply, .screen, .difference, .addition, .subtract, .darken, .lighten, .hueHSV,
        .saturationHSV, .colorHSL, .valueHSV, .divide, .dodge, .burn, .hardLight, .softLight, .grainExtract,
        .grainMerge, .vividLight, .pinLight, .linearLight, .hardMix, .exclusion, .linearBurn, .lumaDarken,
        .lumaLighten, .luminance, .colorErase, .erase, .merge, .split, .passThrough,
    ]

    fileprivate struct Mode {
        var op = Op.normal
        var legacy = false
        var blend = Space.perceptual
        var composite = Space.perceptual
        var combine = Combine.union

        var keepsOnBottom: Bool {
            op == .normal || op == .dissolve || op == .passThrough
        }

        init() {}

        init(code: UInt32, combine: Int32?, composite: Int32?, blend: Int32?) throws {
            guard code < XCFPicture.ops.count else { throw MacLensError.unsupportedFormat }
            op = XCFPicture.ops[Int(code)]
            legacy = code <= 22
            let fallback: Space = legacy ? .perceptual : .linear
            self.blend = try Self.space(blend, fallback)
            self.composite = try Self.space(composite, fallback)
            switch op {
            case .lchHue, .lchChroma, .lchColor, .lchLightness: self.blend = .lab
            default: if self.blend == .lab { self.blend = .linear }
            }
            guard let combine else { return }
            switch combine.magnitude {
            case 0, 1: self.combine = .union
            case 2: self.combine = .clipToBackdrop
            case 3: self.combine = .clipToLayer
            case 4: self.combine = .intersection
            default: throw MacLensError.unsupportedFormat
            }
        }

        private static func space(_ value: Int32?, _ fallback: Space) throws -> Space {
            guard let value else { return fallback }
            switch value.magnitude {
            case 0: return fallback
            case 1: return .linear
            case 2, 4: return .perceptual
            case 3: return .lab
            default: throw MacLensError.unsupportedFormat
            }
        }
    }
}

extension XCFPicture {
    fileprivate typealias Color = SIMD3<Float>

    private static func linear(_ value: Float) -> Float {
        let value = unit(value)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static let white = Color(0.96422, 1, 0.82521)

    private static func lab(_ ratio: Float) -> Float {
        ratio > 216.0 / 24389 ? cbrt(ratio) : (24389.0 / 27 * ratio + 16) / 116
    }

    private static func unlab(_ value: Float) -> Float {
        let cube = value * value * value
        return cube > 216.0 / 24389 ? cube : (116 * value - 16) / (24389.0 / 27)
    }

    private static func into(_ color: Color, _ space: Space) -> Color {
        guard space != .perceptual else { return color }
        let rgb = Color(linear(color.x), linear(color.y), linear(color.z))
        guard space == .lab else { return rgb }
        let xyz = Color(
            0.4360747 * rgb.x + 0.3850649 * rgb.y + 0.1430804 * rgb.z,
            0.2225045 * rgb.x + 0.7168786 * rgb.y + 0.0606169 * rgb.z,
            0.0139322 * rgb.x + 0.0971045 * rgb.y + 0.7141733 * rgb.z
        ) / white
        let (x, y, z) = (lab(xyz.x), lab(xyz.y), lab(xyz.z))
        return Color(116 * y - 16, 500 * (x - y), 200 * (y - z))
    }

    private static func outOf(_ color: Color, _ space: Space) -> Color {
        var rgb = color
        if space == .lab {
            let y = (color.x + 16) / 116
            let xyz = Color(unlab(y + color.y / 500), unlab(y), unlab(y - color.z / 200)) * white
            rgb = Color(
                3.1338561 * xyz.x - 1.6168667 * xyz.y - 0.4906146 * xyz.z,
                -0.9787684 * xyz.x + 1.9161415 * xyz.y + 0.0334540 * xyz.z,
                0.0719453 * xyz.x - 0.2289914 * xyz.y + 1.4052427 * xyz.z
            )
        }
        guard space != .perceptual else { return Color(unit(rgb.x), unit(rgb.y), unit(rgb.z)) }
        return Color(perceptual(rgb.x), perceptual(rgb.y), perceptual(rgb.z))
    }

    private static func luma(_ color: Color) -> Float {
        0.2126 * color.x + 0.7152 * color.y + 0.0722 * color.z
    }

    private static func hue(_ color: Color) -> Float {
        let delta = color.max() - color.min()
        guard delta > 0 else { return 0 }
        let sector: Float
        switch color.max() {
        case color.x: sector = (color.y - color.z) / delta
        case color.y: sector = 2 + (color.z - color.x) / delta
        default: sector = 4 + (color.x - color.y) / delta
        }
        return (sector < 0 ? sector + 6 : sector) / 6
    }

    private static func hsv(_ color: Color) -> Color {
        let high = color.max()
        return Color(hue(color), high > 0 ? (high - color.min()) / high : 0, high)
    }

    private static func hsl(_ color: Color) -> Color {
        let (high, low) = (color.max(), color.min())
        let light = (high + low) / 2
        let spread = 1 - abs(2 * light - 1)
        return Color(hue(color), spread > 0 ? (high - low) / spread : 0, light)
    }

    private static func fromHSV(_ color: Color) -> Color {
        func part(_ n: Float) -> Float {
            let k = (n + color.x * 6).truncatingRemainder(dividingBy: 6)
            return color.z - color.z * color.y * max(0, min(k, 4 - k, 1))
        }
        return Color(part(5), part(3), part(1))
    }

    private static func fromHSL(_ color: Color) -> Color {
        let reach = color.y * min(color.z, 1 - color.z)
        func part(_ n: Float) -> Float {
            let k = (n + color.x * 12).truncatingRemainder(dividingBy: 12)
            return color.z - reach * max(-1, min(k - 3, 9 - k, 1))
        }
        return Color(part(0), part(8), part(4))
    }

    private static func lch(_ lab: Color) -> Color {
        Color(lab.x, hypot(lab.y, lab.z), atan2(lab.z, lab.y))
    }

    private static func fromLCH(_ lch: Color) -> Color {
        Color(lch.x, lch.y * cos(lch.z), lch.y * sin(lch.z))
    }

    private static func channel(_ op: Op, _ legacy: Bool, _ b: Float, _ s: Float) -> Float {
        let half: Float = legacy ? 128.0 / 255 : 0.5
        switch op {
        case .behind: return b
        case .multiply: return b * s
        case .screen: return 1 - (1 - b) * (1 - s)
        case .overlay: return b < 0.5 ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s)
        case .softLight: return (1 - b) * s * b + b * (1 - (1 - b) * (1 - s))
        case .difference: return abs(b - s)
        case .addition: return b + s
        case .subtract: return b - s
        case .darken: return min(b, s)
        case .lighten: return max(b, s)
        case .divide: return legacy ? 256 * b / (255 * s + 1) : b / max(s, 1e-6)
        case .dodge: return legacy ? 256 * b / max(255 * (1 - s), 1) : b / max(1 - s, 1e-6)
        case .burn: return 1 - (legacy ? 256 * (1 - b) / (255 * s + 1) : (1 - b) / max(s, 1e-6))
        case .hardLight: return s > 0.5 ? 1 - 2 * (1 - b) * (1 - s) : 2 * b * s
        case .grainExtract: return b - s + half
        case .grainMerge: return b + s - half
        case .vividLight: return s <= 0.5 ? 1 - (1 - b) / max(2 * s, 1e-6) : b / max(2 * (1 - s), 1e-6)
        case .pinLight: return s > 0.5 ? max(b, 2 * (s - 0.5)) : min(b, 2 * s)
        case .linearLight: return b + 2 * s - 1
        case .hardMix: return b + s >= 1 ? 1 : 0
        case .exclusion: return b + s - 2 * b * s
        case .linearBurn: return b + s - 1
        default: return s
        }
    }

    private static func joint(_ op: Op, _ legacy: Bool, _ b: Color, _ s: Color) -> Color {
        switch op {
        case .hueHSV:
            let top = hsv(s), under = hsv(b)
            return top.y == 0 ? b : fromHSV(Color(top.x, under.y, under.z))
        case .saturationHSV:
            let top = hsv(s), under = hsv(b)
            return fromHSV(Color(under.x, top.y, under.z))
        case .valueHSV:
            let top = hsv(s), under = hsv(b)
            return fromHSV(Color(under.x, under.y, top.z))
        case .colorHSL: return fromHSL(Color(hsl(s).x, hsl(s).y, hsl(b).z))
        case .lumaDarken: return luma(s) < luma(b) ? s : b
        case .lumaLighten: return luma(s) > luma(b) ? s : b
        case .luminance: return luma(b) > 0 ? b * (luma(s) / luma(b)) : b
        case .lchHue: return fromLCH(Color(lch(b).x, lch(b).y, lch(s).z))
        case .lchChroma: return fromLCH(Color(lch(b).x, lch(s).y, lch(b).z))
        case .lchColor: return fromLCH(Color(lch(b).x, lch(s).y, lch(s).z))
        case .lchLightness: return fromLCH(Color(lch(s).x, lch(b).y, lch(b).z))
        default: return Color(channel(op, legacy, b.x, s.x), channel(op, legacy, b.y, s.y), channel(op, legacy, b.z, s.z))
        }
    }

    private static func dither(_ at: Int) -> Float {
        var seed = UInt32(truncatingIfNeeded: at / 4) &* 2654435761
        seed ^= seed >> 15
        seed = seed &* 2246822519
        seed ^= seed >> 13
        return Float(seed) / Float(UInt32.max)
    }

    fileprivate static func blend(_ target: inout [UInt8], _ at: Int, _ color: (Float, Float, Float, Float), _ coverage: Float, _ mode: Mode) {
        var alpha = unit(color.3) * unit(coverage)
        guard alpha > 0 else { return }
        if mode.op == .dissolve {
            guard alpha >= dither(at) else { return }
            alpha = 1
        }
        let below = Float(target[at + 3]) / 255
        let left: Float? = switch mode.op {
        case .erase: below * (1 - alpha)
        case .split: max(below - alpha, 0)
        case .colorErase: below * (1 - alpha * (1 - max(color.0, color.1, color.2)))
        default: nil
        }
        if let left {
            target[at + 3] = UInt8((unit(left) * 255).rounded())
            return
        }
        let op = [.dissolve, .passThrough, .merge].contains(mode.op) ? Op.normal : mode.op
        if op == .normal, mode.combine == .union, mode.composite == .perceptual || alpha >= 1 || below == 0 {
            over(&target, at, color, alpha: alpha)
            return
        }
        let top = Color(unit(color.0), unit(color.1), unit(color.2))
        let under = Color(Float(target[at]), Float(target[at + 1]), Float(target[at + 2])) / 255
        let source = into(top, mode.composite)
        let backdrop = into(under, mode.composite)
        var mixed = source
        if op != .normal {
            mixed = into(outOf(joint(op, mode.legacy, into(under, mode.blend), into(top, mode.blend)), mode.blend), mode.composite)
        }
        let area: Float
        let result: Color
        switch mode.combine {
        case .union:
            area = alpha + below - alpha * below
            result = (backdrop * ((1 - alpha) * below) + source * ((1 - below) * alpha) + mixed * (alpha * below)) / area
        case .clipToBackdrop:
            area = below
            result = backdrop * (1 - alpha) + mixed * alpha
        case .clipToLayer:
            area = alpha
            result = source * (1 - below) + mixed * below
        case .intersection:
            area = alpha * below
            result = mixed
        }
        guard area > 0 else {
            target[at + 3] = 0
            return
        }
        let encoded = outOf(result, mode.composite)
        target[at] = UInt8((encoded.x * 255).rounded())
        target[at + 1] = UInt8((encoded.y * 255).rounded())
        target[at + 2] = UInt8((encoded.z * 255).rounded())
        target[at + 3] = UInt8((unit(area) * 255).rounded())
    }
}
