import CoreGraphics
import Foundation
import MacLensInterface
import os
import zlib

enum VectorPicture {
    static let maxInflated = 256 << 20
    static let memo = Memo()

    static func isSVG(_ data: Data) -> Bool {
        var head = data.prefix(4096).drop { $0 <= 0x20 || $0 == 0xEF || $0 == 0xBB || $0 == 0xBF }
        while head.starts(with: Array("<!--".utf8)) {
            guard let end = head.range(of: Data("-->".utf8)) else { return false }
            head = head[end.upperBound...].drop { $0 <= 0x20 }
        }
        return ["<svg", "<?xml", "<!DOCTYPE svg"].contains { head.starts(with: Array($0.utf8)) }
    }

    static func size(_ data: Data, memo: Memo = VectorPicture.memo) throws -> CGSize {
        try memo.document(data).size
    }

    static func render(_ data: Data, width: Int, height: Int, into space: CGColorSpace, memo: Memo = VectorPicture.memo) throws -> CGImage {
        try RasterPicture.checked(width: width, height: height)
        let document = try memo.document(data)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: ImageRoute.alphaInfo.rawValue
        ) else { throw MacLensError.cannotOpen }
        try document.draw(in: context, width: width, height: height)
        guard let rendered = context.makeImage() else { throw MacLensError.damaged }
        return rendered
    }

    static func gunzip(_ data: Data, windowBits: Int32 = 31, limit: Int = maxInflated) throws -> Data {
        guard data.count <= maxInflated else { throw MacLensError.damaged }
        var stream = z_stream()
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw MacLensError.cannotOpen }
        defer { inflateEnd(&stream) }
        var output = Data()
        var chunk = [UInt8](repeating: 0, count: 1 << 16)
        var input = [UInt8](data)
        let status: Int32 = input.withUnsafeMutableBufferPointer { source in
            stream.next_in = source.baseAddress
            stream.avail_in = uInt(source.count)
            var result = Z_OK
            while result == Z_OK {
                let produced: Int = chunk.withUnsafeMutableBufferPointer { sink in
                    stream.next_out = sink.baseAddress
                    stream.avail_out = uInt(sink.count)
                    result = inflate(&stream, Z_NO_FLUSH)
                    return sink.count - Int(stream.avail_out)
                }
                output.append(chunk, count: produced)
                if output.count > limit { return Z_MEM_ERROR }
            }
            return result
        }
        guard status == Z_STREAM_END, !output.isEmpty else { throw MacLensError.damaged }
        return output
    }

    final class Memo: Sendable {
        struct Key: Hashable {
            var count: Int
            var hash: Int

            init(_ data: Data) {
                var hasher = Hasher()
                data.withUnsafeBytes { hasher.combine(bytes: $0) }
                count = data.count
                hash = hasher.finalize()
            }
        }

        private struct Entry {
            var key: Key
            var document: SVGDocument
            var bytes: Int
        }

        private struct State {
            var entries: [Entry] = []
            var parses = 0
        }

        let capacity: Int
        let byteLimit: Int
        private let state = OSAllocatedUnfairLock(initialState: State())

        init(capacity: Int = 4, byteLimit: Int = 512 << 20) {
            self.capacity = capacity
            self.byteLimit = byteLimit
        }

        func document(_ data: Data) throws -> SVGDocument {
            let key = Key(data)
            let kept: SVGDocument? = state.withLock { state in
                guard let at = state.entries.firstIndex(where: { $0.key == key }) else { return nil }
                let entry = state.entries.remove(at: at)
                state.entries.insert(entry, at: 0)
                return entry.document
            }
            if let kept { return kept }
            let document = try SVGDocument(data)
            let size = Self.bytes(document)
            state.withLock { state in
                state.parses += 1
                state.entries.removeAll { $0.key == key }
                state.entries.insert(Entry(key: key, document: document, bytes: size), at: 0)
                var total = 0
                var held = 0
                for entry in state.entries {
                    guard held < capacity, held == 0 || total + entry.bytes <= byteLimit else { break }
                    total += entry.bytes
                    held += 1
                }
                state.entries.removeLast(state.entries.count - held)
            }
            return document
        }

        var parses: Int { state.withLock { $0.parses } }

        var count: Int { state.withLock { $0.entries.count } }

        static func bytes(_ document: SVGDocument) -> Int {
            var total = document.nodes.count * MemoryLayout<SVGDocument.Node>.stride
            total += document.outlines.reduce(0) { $0 + $1.count } * MemoryLayout<SVGSegment>.stride
            for node in document.nodes {
                switch node.kind {
                case .shape(let shape):
                    total += shape.segments.count * MemoryLayout<SVGSegment>.stride + shape.glyphs.count * MemoryLayout<SVGGlyph>.stride
                        + shape.emoji.count * MemoryLayout<SVGEmoji>.stride
                case .image(let image):
                    total += image.source.data?.count ?? 0
                    total += image.source.document.map(bytes) ?? 0
                case .group:
                    break
                }
            }
            return total
        }
    }
}
