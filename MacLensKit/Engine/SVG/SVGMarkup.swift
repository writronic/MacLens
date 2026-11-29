import Foundation
import MacLensInterface

struct SVGMarkup: Sendable {
    enum Child: Sendable, Equatable {
        case element(Int)
        case text(String)
    }

    struct Element: Sendable {
        let name: String
        let isSVG: Bool
        let attributes: [String: String]
        let parent: Int?
        var children: [Child]
    }

    static let svgNamespace = "http://www.w3.org/2000/svg"
    static let xlinkNamespace = "http://www.w3.org/1999/xlink"
    static let cancelCheck = 4096
    static let encodings: Set<String> = ["utf-8", "us-ascii", "ascii", "latin1", "shift_jis", "euc-jp", "euc-kr", "gb2312", "gbk",
                                         "gb18030", "big5"]

    let elements: [Element]

    init(_ data: Data, liftBytes: Int = SVGLimits.liftBytes) throws {
        guard data.count <= SVGLimits.fileBytes else { throw MacLensError.tooLarge }
        let nonce = UUID().uuidString
        let (source, lifted) = try Self.lifted(Self.withoutDocType(Self.utf8(data)), nonce: nonce, liftBytes: liftBytes)
        let reader = Reader(nonce: nonce, lifted: lifted)
        let parser = XMLParser(data: source)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let parsed = parser.parse()
        if let failure = reader.failure { throw failure }
        guard parsed, !reader.lifted.contains(where: { $0 != nil }), let root = reader.elements.first, root.isSVG, root.name == "svg" else { throw MacLensError.damaged }
        elements = reader.elements
    }

    static func utf8(_ data: Data) throws -> Data {
        let head = [UInt8](data.prefix(4))
        let wide: [[UInt8]] = [[0, 0, 0xFE, 0xFF], [0xFF, 0xFE, 0, 0], [0, 0, 0, 0x3C], [0x3C, 0, 0, 0], [0x4C, 0x6F, 0xA7, 0x94]]
        guard !wide.contains(where: { head.starts(with: $0) }) else { throw MacLensError.damaged }
        let encoding: String.Encoding
        var body = data
        if head.starts(with: [0xFE, 0xFF]) {
            encoding = .utf16BigEndian
            body = data.dropFirst(2)
        } else if head.starts(with: [0xFF, 0xFE]) {
            encoding = .utf16LittleEndian
            body = data.dropFirst(2)
        } else if head.count >= 2, head[0] == 0, head[1] != 0 {
            encoding = .utf16BigEndian
        } else if head.count >= 2, head[0] != 0, head[1] == 0 {
            encoding = .utf16LittleEndian
        } else {
            return data
        }
        guard var text = String(data: body, encoding: encoding) else { throw MacLensError.damaged }
        if text.hasPrefix("<?xml"), let end = text.range(of: "?>") { text.removeSubrange(..<end.upperBound) }
        return Data(text.utf8)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var elements: [Element] = []
        var failure: (any Error)?
        private var open: [Int] = []
        private var prefixes: [String: [String]] = [:]
        private var pending = ""
        private let nonce: String
        private(set) var lifted: [String?]

        init(nonce: String, lifted: [String?]) {
            self.nonce = nonce
            self.lifted = lifted
        }

        func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
            prefixes[prefix, default: []].append(namespaceURI)
        }

        func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
            _ = prefixes[prefix]?.popLast()
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            guard failure == nil else { return }
            if elements.count % SVGMarkup.cancelCheck == 0, Task.isCancelled { return stop(parser, CancellationError()) }
            guard elements.count < SVGLimits.elements, open.count < SVGLimits.depth else { return stop(parser, MacLensError.tooLarge) }
            flush()
            let namespace = namespaceURI ?? ""
            let isSVG = namespace == SVGMarkup.svgNamespace || (namespace.isEmpty && !(qName ?? elementName).contains(":"))
            var attributes: [String: String] = [:]
            for (key, value) in attributeDict {
                let value = lifted.isEmpty ? value : claim(value)
                if let name = attributeName(key) { attributes[name] = value }
            }
            let index = elements.count
            elements.append(Element(name: elementName, isSVG: isSVG, attributes: attributes, parent: open.last, children: []))
            if let parent = open.last { elements[parent].children.append(.element(index)) }
            open.append(index)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            guard failure == nil else { return }
            flush()
            _ = open.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            pending += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            pending += String(decoding: CDATABlock, as: UTF8.self)
        }

        func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
            if failure == nil { stop(parser, MacLensError.damaged) }
        }

        private func flush() {
            if let parent = open.last, !pending.isEmpty { elements[parent].children.append(.text(pending)) }
            pending = ""
        }

        private func claim(_ value: String) -> String {
            guard value.hasPrefix(nonce), let index = Int(value.dropFirst(nonce.count)), lifted.indices.contains(index),
                  let found = lifted[index] else { return value }
            lifted[index] = nil
            return found
        }

        private func attributeName(_ key: String) -> String? {
            guard let colon = key.firstIndex(of: ":") else { return key }
            let prefix = String(key[..<colon])
            let local = key[key.index(after: colon)...]
            if prefix == "xml" { return "xml:" + local }
            let namespace = prefixes[prefix]?.last
            guard namespace == SVGMarkup.xlinkNamespace || (namespace == nil && prefix == "xlink") else { return nil }
            return "xlink:" + local
        }

        private func stop(_ parser: XMLParser, _ error: any Error) {
            failure = error
            parser.abortParsing()
        }
    }
}

extension SVGMarkup {
    static func withoutDocType(_ data: Data) throws -> Data {
        try data.withUnsafeBytes { raw in
            var scan = DocTypeScan(raw: raw)
            try scan.checkEncoding()
            guard let start = scan.docTypeStart() else { return data }
            let end = try scan.docTypeEnd(from: start)
            guard !scan.has("<!DOCTYPE", at: scan.prolog(from: end)) else { throw MacLensError.damaged }
            var output = Data(capacity: raw.count - (end - start))
            scan.copy(0..<start, into: &output)
            if scan.entities.isEmpty {
                scan.copy(end..<raw.count, into: &output)
            } else {
                try scan.expand(from: end, into: &output)
            }
            return output
        }
    }

    fileprivate struct DocTypeScan {
        let raw: UnsafeRawBufferPointer
        var entities: [String: [UInt8]] = [:]

        func copy(_ range: Range<Int>, into output: inout Data) {
            guard !range.isEmpty, let base = raw.baseAddress else { return }
            output.append(base.assumingMemoryBound(to: UInt8.self) + range.lowerBound, count: range.count)
        }

        func at(_ index: Int) -> UInt8? {
            index < raw.count ? raw[index] : nil
        }

        func has(_ text: String, at index: Int) -> Bool {
            var index = index
            for byte in text.utf8 {
                guard at(index) == byte else { return false }
                index += 1
            }
            return true
        }

        func next(_ byte: UInt8, from index: Int) -> Int? {
            guard index < raw.count, let base = raw.baseAddress,
                  let found = memchr(base + index, Int32(byte), raw.count - index) else { return nil }
            return base.distance(to: UnsafeRawPointer(found))
        }

        func find(_ text: String, from index: Int) -> Int? {
            let first = text.utf8.first ?? 0
            var index = index
            while let found = next(first, from: index) {
                if has(text, at: found) { return found }
                index = found + 1
            }
            return nil
        }

        func isSpace(_ index: Int) -> Bool {
            guard let byte = at(index) else { return false }
            return byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
        }

        func spaces(from index: Int) -> Int {
            var index = index
            while isSpace(index) { index += 1 }
            return index
        }

        var start: Int { has("\u{FEFF}", at: 0) ? 3 : 0 }

        func prolog(from index: Int) -> Int {
            var index = index
            while true {
                index = spaces(from: index)
                if has("<?", at: index), let end = find("?>", from: index + 2) {
                    index = end + 2
                } else if has("<!--", at: index), let end = find("-->", from: index + 4) {
                    index = end + 3
                } else {
                    return index
                }
            }
        }

        func docTypeStart() -> Int? {
            let index = prolog(from: start)
            return has("<!DOCTYPE", at: index) ? index : nil
        }

        func checkEncoding() throws {
            guard has("<?xml", at: start), isSpace(start + 5), let end = find("?>", from: start + 5),
                  let key = find("encoding", from: start + 5), key < end else { return }
            let equals = spaces(from: key + 8)
            guard at(equals) == 0x3D else { throw MacLensError.damaged }
            let value = try quoted(from: spaces(from: equals + 1))
            let label = String(decoding: UnsafeRawBufferPointer(rebasing: raw[value]), as: UTF8.self).lowercased()
            guard value.upperBound < end, SVGMarkup.encodings.contains(label) || label.hasPrefix("iso-8859-")
                    || label.hasPrefix("windows-125") else { throw MacLensError.damaged }
        }

        func quoted(from index: Int) throws -> Range<Int> {
            guard let quote = at(index), quote == 0x22 || quote == 0x27,
                  let close = next(quote, from: index + 1) else { throw MacLensError.damaged }
            return index + 1..<close
        }

        func name(from index: Int) -> Int {
            var index = index
            while let byte = at(index), !isSpace(index), byte != 0x5B, byte != 0x3E, byte != 0x3B, byte != 0x26, byte != 0x3C {
                index += 1
            }
            return index
        }
    }
}

extension SVGMarkup.DocTypeScan {
    static let predefined: Set<String> = ["lt", "gt", "amp", "apos", "quot"]

    mutating func docTypeEnd(from start: Int) throws -> Int {
        var index = start + 9
        guard isSpace(index) else { throw MacLensError.damaged }
        index = name(from: spaces(from: index))
        index = spaces(from: index)
        if has("SYSTEM", at: index) {
            index = try quoted(from: spaces(from: index + 6)).upperBound + 1
        } else if has("PUBLIC", at: index) {
            index = try quoted(from: spaces(from: index + 6)).upperBound + 1
            index = try quoted(from: spaces(from: index)).upperBound + 1
        }
        index = spaces(from: index)
        if at(index) == 0x5B {
            index = try subset(from: index + 1)
            index = spaces(from: index)
        }
        guard at(index) == 0x3E else { throw MacLensError.damaged }
        return index + 1
    }

    private mutating func subset(from start: Int) throws -> Int {
        var index = start
        var declarations = 0
        while true {
            index = spaces(from: index)
            guard at(index) != 0x5D else { return index + 1 }
            if has("<!--", at: index), let end = find("-->", from: index + 4) {
                index = end + 3
            } else if has("<?", at: index), let end = find("?>", from: index + 2) {
                index = end + 2
            } else if has("<!ENTITY", at: index) {
                index = try entity(from: index + 8)
            } else if has("<!", at: index), !has("<![", at: index) {
                index = try declaration(from: index + 2)
            } else {
                throw MacLensError.damaged
            }
            declarations += 1
            guard declarations <= SVGLimits.declarations else { throw MacLensError.damaged }
        }
    }

    private func declaration(from start: Int) throws -> Int {
        var index = start
        while let byte = at(index) {
            switch byte {
            case 0x3E: return index + 1
            case 0x22, 0x27: index = try quoted(from: index).upperBound + 1
            case 0x25, 0x3C: throw MacLensError.damaged
            default: index += 1
            }
        }
        throw MacLensError.damaged
    }

    private mutating func entity(from start: Int) throws -> Int {
        guard isSpace(start) else { throw MacLensError.damaged }
        let nameStart = spaces(from: start)
        guard at(nameStart) != 0x25 else { throw MacLensError.damaged }
        let nameEnd = name(from: nameStart)
        guard nameEnd > nameStart, isSpace(nameEnd) else { throw MacLensError.damaged }
        let value = try quoted(from: spaces(from: nameEnd))
        guard value.count <= SVGLimits.entityValueBytes,
              !raw[value].contains(where: { $0 == 0x26 || $0 == 0x25 || $0 == 0x3C }) else { throw MacLensError.damaged }
        let end = spaces(from: value.upperBound + 1)
        guard at(end) == 0x3E else { throw MacLensError.damaged }
        let key = String(decoding: UnsafeRawBufferPointer(rebasing: raw[nameStart..<nameEnd]), as: UTF8.self)
        if entities[key] == nil, !Self.predefined.contains(key) {
            var written: [UInt8] = []
            for byte in raw[value] {
                switch byte {
                case 0x22: written += Array("&quot;".utf8)
                case 0x27: written += Array("&apos;".utf8)
                default: written.append(byte)
                }
            }
            entities[key] = written
        }
        return end + 1
    }

    func expand(from start: Int, into output: inout Data) throws {
        var index = start
        var copied = start
        var added = 0
        var ampersand = next(0x26, from: index)
        var opening = next(0x3C, from: index)
        while let reference = ampersand {
            if let tag = opening, tag < reference {
                if has("<!--", at: tag) {
                    index = find("-->", from: tag + 4).map { $0 + 3 } ?? raw.count
                } else if has("<![CDATA[", at: tag) {
                    index = find("]]>", from: tag + 9).map { $0 + 3 } ?? raw.count
                } else if has("<?", at: tag) {
                    index = find("?>", from: tag + 2).map { $0 + 2 } ?? raw.count
                } else {
                    index = tag + 1
                }
            } else {
                let end = name(from: reference + 1)
                if at(end) == 0x3B,
                   let value = entities[String(decoding: UnsafeRawBufferPointer(rebasing: raw[reference + 1..<end]), as: UTF8.self)] {
                    added += value.count
                    guard added <= SVGLimits.expansionBytes else { throw MacLensError.tooLarge }
                    copy(copied..<reference, into: &output)
                    output.append(contentsOf: value)
                    copied = end + 1
                }
                index = reference + 1
            }
            if ampersand.map({ $0 < index }) ?? false { ampersand = next(0x26, from: index) }
            if opening.map({ $0 < index }) ?? false { opening = next(0x3C, from: index) }
        }
        copy(copied..<raw.count, into: &output)
    }
}

extension SVGMarkup {
    static func lifted(_ data: Data, nonce: String, liftBytes: Int) throws -> (Data, [String?]) {
        guard data.count >= liftBytes else { return (data, []) }
        return try data.withUnsafeBytes { raw in
            var lift = Lift(scan: DocTypeScan(raw: raw), nonce: nonce, liftBytes: liftBytes)
            return try lift.run() ? (lift.output, lift.values) : (data, [])
        }
    }

    static func texts(_ data: Data) throws -> [String] {
        let reader = Texts()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), !reader.failed else { throw MacLensError.damaged }
        return reader.strings
    }

    private final class Texts: NSObject, XMLParserDelegate {
        var strings: [String] = []
        var failed = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            if elementName == "v" { strings.append("") }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if !strings.isEmpty { strings[strings.count - 1] += string }
        }

        func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
            failed = true
            parser.abortParsing()
        }
    }

    fileprivate struct Lift {
        static let cut = Array("]]><![CDATA[".utf8)

        let scan: DocTypeScan
        let nonce: String
        let liftBytes: Int
        var output = Data()
        var values: [String?] = []
        var copied = 0
        var side: [UInt8] = []
        var lifts = 0

        init(scan: DocTypeScan, nonce: String, liftBytes: Int) {
            self.scan = scan
            self.nonce = nonce
            self.liftBytes = liftBytes
        }

        mutating func run() throws -> Bool {
            let start = scan.start
            let declared = scan.has("<?xml", at: start) && scan.isSpace(start + 5)
            guard let head = declared ? scan.find("?>", from: start + 5).map({ $0 + 2 }) : start else { return false }
            side.append(contentsOf: UnsafeRawBufferPointer(rebasing: scan.raw[0..<head]))
            side.append(contentsOf: "<l>".utf8)
            var index = head
            while let tag = scan.next(0x3C, from: index), let end = try step(at: tag) {
                index = end
            }
            guard copied > 0 else { return false }
            scan.copy(copied..<scan.raw.count, into: &output)
            guard lifts > 0 else { return true }
            side.append(contentsOf: "</l>".utf8)
            values = try SVGMarkup.texts(Data(side))
            guard values.count == lifts else { throw MacLensError.damaged }
            return true
        }

        private mutating func step(at tag: Int) throws -> Int? {
            if scan.has("<!--", at: tag) {
                guard let end = scan.find("-->", from: tag + 4) else { return nil }
                if end + 3 - tag >= liftBytes {
                    guard scan.find("--", from: tag + 4) == end else { throw MacLensError.damaged }
                    drop(tag..<end + 3)
                }
                return end + 3
            }
            if scan.has("<![CDATA[", at: tag) {
                guard let end = scan.find("]]>", from: tag + 9) else { return nil }
                split(tag + 9..<end)
                return end + 3
            }
            if scan.has("<?", at: tag) {
                guard let end = scan.find("?>", from: tag + 2) else { return nil }
                if end + 2 - tag >= liftBytes { drop(tag..<end + 2) }
                return end + 2
            }
            if scan.has("<!", at: tag) || scan.has("</", at: tag) { return tag + 2 }
            return try startTag(at: tag)
        }

        private mutating func drop(_ range: Range<Int>) {
            scan.copy(copied..<range.lowerBound, into: &output)
            copied = range.upperBound
        }

        private mutating func split(_ content: Range<Int>) {
            var piece = content.lowerBound
            while content.upperBound - piece > liftBytes {
                var cut = piece + liftBytes
                while cut < content.upperBound, scan.raw[cut] > 0x2F || (scan.raw[cut] == 0x0A && scan.raw[cut - 1] == 0x0D) {
                    cut += 1
                }
                guard cut < content.upperBound else { return }
                scan.copy(copied..<cut, into: &output)
                output.append(contentsOf: Self.cut)
                copied = cut
                piece = cut
            }
        }

        private mutating func startTag(at tag: Int) throws -> Int? {
            guard let end = try attributes(of: tag, lifting: false) else { return nil }
            return end - tag >= liftBytes ? try attributes(of: tag, lifting: true) : end
        }

        private mutating func attributes(of tag: Int, lifting: Bool) throws -> Int? {
            var index = scan.name(from: tag + 1)
            guard index > tag + 1 else { return nil }
            var count = 0
            while true {
                index = scan.spaces(from: index)
                if scan.at(index) == 0x3E { return index + 1 }
                if scan.has("/>", at: index) { return index + 2 }
                let name = index
                index = attributeEnd(from: index)
                let equals = scan.spaces(from: index)
                guard index > name, scan.at(equals) == 0x3D,
                      let value = try? scan.quoted(from: scan.spaces(from: equals + 1)) else { return nil }
                count += 1
                guard count <= SVGLimits.attributes else { throw MacLensError.tooLarge }
                if lifting, value.count > nonce.utf8.count + 16, !isNamespace(name..<index) {
                    try append(value)
                    scan.copy(copied..<value.lowerBound, into: &output)
                    output.append(contentsOf: (nonce + String(lifts)).utf8)
                    lifts += 1
                    copied = value.upperBound
                }
                index = value.upperBound + 1
            }
        }

        private func attributeEnd(from index: Int) -> Int {
            var index = index
            while let byte = scan.at(index), !scan.isSpace(index) {
                switch byte {
                case 0x3D, 0x3E, 0x2F, 0x3C, 0x22, 0x27: return index
                default: index += 1
                }
            }
            return index
        }

        private func isNamespace(_ name: Range<Int>) -> Bool {
            scan.has("xmlns", at: name.lowerBound) && (name.count == 5 || scan.at(name.lowerBound + 5) == 0x3A)
        }

        private mutating func append(_ value: Range<Int>) throws {
            side.append(contentsOf: "<v>".utf8)
            var run = value.lowerBound
            var index = value.lowerBound
            while index < value.upperBound {
                var swap: String?
                var width = 1
                switch scan.raw[index] {
                case 0x3C: throw MacLensError.damaged
                case 0x0D where index + 1 < value.upperBound && scan.raw[index + 1] == 0x0A:
                    swap = " "
                    width = 2
                case 0x09, 0x0A, 0x0D: swap = " "
                case 0x3E where index - value.lowerBound >= 2 && scan.raw[index - 1] == 0x5D && scan.raw[index - 2] == 0x5D: swap = "&gt;"
                default: break
                }
                if let swap {
                    side.append(contentsOf: UnsafeRawBufferPointer(rebasing: scan.raw[run..<index]))
                    side.append(contentsOf: swap.utf8)
                    run = index + width
                }
                index += width
            }
            side.append(contentsOf: UnsafeRawBufferPointer(rebasing: scan.raw[run..<value.upperBound]))
            side.append(contentsOf: "</v>".utf8)
        }
    }
}
