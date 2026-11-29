import Foundation
import MacLensInterface

protocol FLIFSample {
    init(wrapping value: Int)
    var int: Int { get }
}

extension Int16: FLIFSample {
    init(wrapping value: Int) { self.init(truncatingIfNeeded: value) }
    var int: Int { Int(self) }
}

extension Int32: FLIFSample {
    init(wrapping value: Int) { self.init(truncatingIfNeeded: value) }
    var int: Int { Int(self) }
}

final class FLIFFrame<Sample: FLIFSample> {
    let width: Int
    var planes: [[Sample]] = []
    var seenBefore = -1
    var columnBegin: [Int] = []
    var columnEnd: [Int] = []

    init(width: Int) {
        self.width = width
    }

    func span(_ row: Int) -> (begin: Int, end: Int) {
        columnBegin.isEmpty ? (0, width) : (columnBegin[row], columnEnd[row])
    }

    func value(_ plane: Int, _ row: Int, _ column: Int) -> Int {
        planes[plane][row * width + column].int
    }

    func set(_ plane: Int, _ row: Int, _ column: Int, _ value: Int) {
        planes[plane][row * width + column] = Sample(wrapping: value)
    }
}

struct FLIFNode {
    var property: Int32 = -1
    var count: Int32 = 0
    var split: Int32 = 0
    var child: Int32 = 0
    var leaf: Int32 = 0
}

struct FLIFTree {
    var nodes = [FLIFNode()]

    static func read(_ ranges: [(min: Int, max: Int)], limit: Int, _ decoder: inout FLIFRangeDecoder) throws -> FLIFTree {
        var tree = FLIFTree()
        var chances = Array(repeating: FLIFChances.initial, count: 3)
        let table = FLIFChanceTable.standard
        var pending = [(node: 0, ranges: ranges)]
        while let item = pending.popLast() {
            let node = item.node
            let current = item.ranges
            let property = try decoder.shifted(0, ranges.count, &chances[0], table) - 1
            tree.nodes[node].property = Int32(property)
            guard property >= 0 else { continue }
            let range = current[property]
            guard range.min < range.max, tree.nodes.count + 2 <= limit else { throw MacLensError.damaged }
            tree.nodes[node].count = Int32(try decoder.shifted(1, 512, &chances[1], table))
            let split = try decoder.shifted(range.min, range.max - 1, &chances[2], table)
            tree.nodes[node].split = Int32(split)
            tree.nodes[node].child = Int32(tree.nodes.count)
            tree.nodes += [FLIFNode(), FLIFNode()]
            var high = current
            high[property].min = split + 1
            var low = current
            low[property].max = split
            pending.append((tree.nodes.count - 1, low))
            pending.append((tree.nodes.count - 2, high))
        }
        return tree
    }
}

struct FLIFPixelCoder {
    var tree: FLIFTree
    var leaves = [FLIFChances.initial]
    let table: FLIFChanceTable

    mutating func read(_ properties: [Int], _ min: Int, _ max: Int, _ decoder: inout FLIFRangeDecoder) throws -> Int {
        if min == max { return min }
        let leaf = leaf(properties)
        return try decoder.symbol(min, max, &leaves[leaf], table)
    }

    private mutating func leaf(_ properties: [Int]) -> Int {
        var position = 0
        while tree.nodes[position].property >= 0 {
            let node = tree.nodes[position]
            let above = properties[Int(node.property)] > Int(node.split)
            let child = Int(node.child)
            if node.count < 0 {
                position = above ? child : child + 1
            } else if node.count > 0 {
                tree.nodes[position].count -= 1
                return Int(node.leaf)
            } else {
                tree.nodes[position].count = -1
                let added = leaves.count
                leaves.append(leaves[Int(node.leaf)])
                tree.nodes[child].leaf = node.leaf
                tree.nodes[child + 1].leaf = Int32(added)
                return above ? Int(node.leaf) : added
            }
        }
        return Int(tree.nodes[position].leaf)
    }
}
