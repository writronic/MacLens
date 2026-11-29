import Foundation

struct RARPPMd {
    struct See {
        var summ: Int
        var shift: Int
        var count: Int
    }

    static let unit = 12
    static let maxFreq = 124
    static let binScale = 1 << 14
    static let indexes = 38
    static let dummySee = 25 * 16
    static let minimumMemory = 1 << 11
    static let maximumMemory = 256 << 20
    static let expEscape = [25, 14, 9, 7, 5, 5, 4, 4, 4, 3, 3, 3, 2, 2, 2, 2]
    static let initBinEsc = [0x3CDD, 0x1F3F, 0x59BF, 0x48F3, 0x64A1, 0x5ABC, 0x6632, 0x6051]

    static let tables: (indexToUnits: [Int], unitsToIndex: [Int], ns2Index: [Int], ns2BSIndex: [Int], hb2Flag: [Int]) = {
        var indexToUnits = [Int](repeating: 0, count: indexes)
        var unitsToIndex = [Int](repeating: 0, count: 128)
        var k = 0
        for i in 0..<indexes {
            for _ in 0..<(i >= 12 ? 4 : (i >> 2) + 1) {
                unitsToIndex[k] = i
                k += 1
            }
            indexToUnits[i] = k
        }
        var ns2Index = [Int](repeating: 0, count: 256)
        var m = 3
        var step = 1
        for i in 0..<256 {
            if i < 3 {
                ns2Index[i] = i
                continue
            }
            ns2Index[i] = m
            step -= 1
            if step == 0 {
                m += 1
                step = m - 2
            }
        }
        let ns2BSIndex = (0..<256).map { $0 == 0 ? 0 : $0 == 1 ? 2 : $0 < 11 ? 4 : 6 }
        let hb2Flag = (0..<256).map { $0 < 0x40 ? 0 : 8 }
        return (indexToUnits, unitsToIndex, ns2Index, ns2BSIndex, hb2Flag)
    }()

    private(set) var isValid = false
    private(set) var restarts = 0
    private(set) var memory: [UInt8] = []
    private(set) var size = 0
    private var alignOffset = 0
    private var minContext = 0
    private var maxContext = 0
    private var foundState = 0
    private var orderFall = 0
    private var initEsc = 0
    private var prevSuccess = 0
    private var maxOrder = 0
    private var hiBitsFlag = 0
    private var runLength: Int32 = 0
    private var initRL: Int32 = 0
    private var glueCount = 0
    private var loUnit = 0
    private var hiUnit = 0
    private(set) var text = 0
    private(set) var unitsStart = 0
    private var freeList = [Int](repeating: 0, count: indexes)
    private var see = [See](repeating: See(summ: 0, shift: 0, count: 0), count: dummySee + 1)
    private var binSumm = [Int](repeating: 0, count: 128 * 64)
    private var masked = [Bool](repeating: false, count: 256)
    private var found = [Int](repeating: 0, count: 256)
    private var chain = [Int](repeating: 0, count: 256)
    private(set) var code: UInt32 = 0
    private(set) var low: UInt32 = 0
    private(set) var range: UInt32 = 0

    private func byte(_ offset: Int) -> Int {
        Int(memory[offset])
    }

    private func u16(_ offset: Int) -> Int {
        Int(memory[offset]) | Int(memory[offset + 1]) << 8
    }

    private func u32(_ offset: Int) -> Int {
        u16(offset) | u16(offset + 2) << 16
    }

    private mutating func set8(_ offset: Int, _ value: Int) {
        memory[offset] = UInt8(truncatingIfNeeded: value)
    }

    private mutating func set16(_ offset: Int, _ value: Int) {
        memory[offset] = UInt8(truncatingIfNeeded: value)
        memory[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
    }

    private mutating func set32(_ offset: Int, _ value: Int) {
        set16(offset, value)
        set16(offset + 2, value >> 16)
    }

    private func numStats(_ context: Int) -> Int { u16(context) }
    private func summFreq(_ context: Int) -> Int { u16(context + 2) }
    private func stats(_ context: Int) -> Int { u32(context + 4) }
    private func suffix(_ context: Int) -> Int { u32(context + 8) }
    private func symbol(_ state: Int) -> Int { byte(state) }
    private func freq(_ state: Int) -> Int { byte(state + 1) }
    private func successor(_ state: Int) -> Int { u32(state + 2) }
    private mutating func setNumStats(_ context: Int, _ value: Int) { set16(context, value) }
    private mutating func setSummFreq(_ context: Int, _ value: Int) { set16(context + 2, value) }
    private mutating func setStats(_ context: Int, _ value: Int) { set32(context + 4, value) }
    private mutating func setSuffix(_ context: Int, _ value: Int) { set32(context + 8, value) }
    private mutating func setFreq(_ state: Int, _ value: Int) { set8(state + 1, value) }
    private mutating func setSuccessor(_ state: Int, _ value: Int) { set32(state + 2, value) }

    private func indexToUnits(_ index: Int) -> Int { Self.tables.indexToUnits[index] }
    private func unitsToIndex(_ units: Int) -> Int { Self.tables.unitsToIndex[units - 1] }

    private mutating func copyUnits(to target: Int, from origin: Int, units: Int) {
        for offset in 0..<units * Self.unit {
            memory[target + offset] = memory[origin + offset]
        }
    }

    private mutating func copyState(to target: Int, from origin: Int) {
        for offset in 0..<6 {
            memory[target + offset] = memory[origin + offset]
        }
    }

    private func state(_ at: Int) -> [UInt8] {
        Array(memory[at..<at + 6])
    }

    private mutating func setState(_ at: Int, _ bytes: [UInt8]) {
        for offset in 0..<6 {
            memory[at + offset] = bytes[offset]
        }
    }

    private mutating func swapStates(_ first: Int, _ second: Int) {
        for offset in 0..<6 {
            memory.swapAt(first + offset, second + offset)
        }
    }

    mutating func start(memory bytes: Int, order: Int) {
        alignOffset = 4 - (bytes & 3)
        let needed = alignOffset + bytes + Self.unit
        if memory.count < needed {
            memory = [UInt8](repeating: 0, count: memory.isEmpty ? needed : max(needed, 4 + Self.maximumMemory + Self.unit))
        }
        size = bytes
        maxOrder = order
        restartModel()
        see[Self.dummySee] = See(summ: 0, shift: 7, count: 64)
        isValid = true
    }

    mutating func invalidate() {
        isValid = false
    }

    private mutating func insertNode(_ node: Int, _ index: Int) {
        set32(node, freeList[index])
        freeList[index] = node
    }

    private mutating func removeNode(_ index: Int) -> Int {
        let node = freeList[index]
        freeList[index] = u32(node)
        return node
    }

    private mutating func splitBlock(_ block: Int, from oldIndex: Int, to newIndex: Int) {
        let units = indexToUnits(oldIndex) - indexToUnits(newIndex)
        let rest = block + indexToUnits(newIndex) * Self.unit
        var index = unitsToIndex(units)
        if indexToUnits(index) != units {
            index -= 1
            let k = indexToUnits(index)
            insertNode(rest + k * Self.unit, units - k - 1)
        }
        insertNode(rest, index)
    }

    private func stamp(_ node: Int) -> Int { u16(node) }
    private func nodeUnits(_ node: Int) -> Int { u16(node + 2) }
    private func nextNode(_ node: Int) -> Int { u32(node + 4) }
    private func prevNode(_ node: Int) -> Int { u32(node + 8) }

    private mutating func glueFreeBlocks() {
        let head = alignOffset + size
        var n = head
        glueCount = 255
        for index in 0..<Self.indexes {
            let units = indexToUnits(index)
            var next = freeList[index]
            freeList[index] = 0
            while next != 0 {
                let node = next
                set32(node + 4, n)
                set32(n + 8, next)
                n = next
                next = u32(node)
                set16(node, 0)
                set16(node + 2, units)
            }
        }
        set16(head, 1)
        set32(head + 4, n)
        set32(n + 8, head)
        if loUnit != hiUnit { set16(loUnit, 1) }
        while n != head {
            let node = n
            var units = nodeUnits(node)
            while true {
                let other = node + units * Self.unit
                units += nodeUnits(other)
                if stamp(other) != 0 || units >= 0x10000 { break }
                set32(prevNode(other) + 4, nextNode(other))
                set32(nextNode(other) + 8, prevNode(other))
                set16(node + 2, units)
            }
            n = nextNode(node)
        }
        n = nextNode(head)
        while n != head {
            var node = n
            let next = nextNode(node)
            var units = nodeUnits(node)
            while units > 128 {
                insertNode(node, Self.indexes - 1)
                units -= 128
                node += 128 * Self.unit
            }
            var index = unitsToIndex(units)
            if indexToUnits(index) != units {
                index -= 1
                let k = indexToUnits(index)
                insertNode(node + k * Self.unit, units - k - 1)
            }
            insertNode(node, index)
            n = next
        }
    }

    private mutating func allocUnitsRare(_ index: Int) -> Int {
        if glueCount == 0 {
            glueFreeBlocks()
            if freeList[index] != 0 { return removeNode(index) }
        }
        var i = index
        repeat {
            i += 1
            if i == Self.indexes {
                let bytes = indexToUnits(index) * Self.unit
                glueCount -= 1
                guard unitsStart - text > bytes else { return 0 }
                unitsStart -= bytes
                return unitsStart
            }
        } while freeList[i] == 0
        let block = removeNode(i)
        splitBlock(block, from: i, to: index)
        return block
    }

    private mutating func allocUnits(_ index: Int) -> Int {
        if freeList[index] != 0 { return removeNode(index) }
        let bytes = indexToUnits(index) * Self.unit
        if bytes <= hiUnit - loUnit {
            let block = loUnit
            loUnit += bytes
            return block
        }
        return allocUnitsRare(index)
    }

    private mutating func shrinkUnits(_ old: Int, from oldUnits: Int, to newUnits: Int) -> Int {
        let oldIndex = unitsToIndex(oldUnits)
        let newIndex = unitsToIndex(newUnits)
        if oldIndex == newIndex { return old }
        if freeList[newIndex] != 0 {
            let block = removeNode(newIndex)
            copyUnits(to: block, from: old, units: newUnits)
            insertNode(old, oldIndex)
            return block
        }
        splitBlock(old, from: oldIndex, to: newIndex)
        return old
    }

    private mutating func restartModel() {
        freeList = [Int](repeating: 0, count: Self.indexes)
        text = alignOffset
        hiUnit = text + size
        loUnit = hiUnit - size / 8 / Self.unit * 7 * Self.unit
        unitsStart = loUnit
        glueCount = 0
        orderFall = maxOrder
        initRL = -Int32(min(maxOrder, 12)) - 1
        runLength = initRL
        prevSuccess = 0
        hiUnit -= Self.unit
        minContext = hiUnit
        maxContext = hiUnit
        setSuffix(minContext, 0)
        setNumStats(minContext, 256)
        setSummFreq(minContext, 257)
        foundState = loUnit
        setStats(minContext, foundState)
        loUnit += 128 * Self.unit
        for i in 0..<256 {
            let state = foundState + i * 6
            set8(state, i)
            setFreq(state, 1)
            setSuccessor(state, 0)
        }
        for i in 0..<128 {
            for k in 0..<8 {
                let value = Self.binScale - Self.initBinEsc[k] / (i + 2)
                for m in stride(from: 0, to: 64, by: 8) {
                    binSumm[i * 64 + k + m] = value
                }
            }
        }
        for i in 0..<25 {
            for k in 0..<16 {
                see[i * 16 + k] = See(summ: (5 * i + 10) << 3, shift: 3, count: 4)
            }
        }
        restarts += 1
    }

    private func find(_ symbol: Int, in context: Int) throws -> Int {
        var state = stats(context)
        for _ in 0..<numStats(context) {
            if self.symbol(state) == symbol { return state }
            state += 6
        }
        throw ArchiveFailure.damaged
    }

    private mutating func createSuccessors(skip: Bool) throws -> Int {
        var context = minContext
        let upBranch = successor(foundState)
        var count = 0
        if !skip {
            chain[0] = foundState
            count = 1
        }
        while suffix(context) != 0 {
            context = suffix(context)
            let state = numStats(context) != 1 ? try find(symbol(foundState), in: context) : context + 2
            let next = successor(state)
            if next != upBranch {
                context = next
                if count == 0 { return context }
                break
            }
            guard count < chain.count else { throw ArchiveFailure.damaged }
            chain[count] = state
            count += 1
        }
        let upSymbol = byte(upBranch)
        let upFreq: Int
        if numStats(context) == 1 {
            upFreq = freq(context + 2)
        } else {
            let state = try find(upSymbol, in: context)
            let cf = freq(state) - 1
            let s0 = summFreq(context) - numStats(context) - cf
            guard s0 > 0 else { throw ArchiveFailure.damaged }
            upFreq = 1 + (2 * cf <= s0 ? (5 * cf > s0 ? 1 : 0) : (2 * cf + 3 * s0 - 1) / (2 * s0))
        }
        while count != 0 {
            let child: Int
            if hiUnit != loUnit {
                hiUnit -= Self.unit
                child = hiUnit
            } else if freeList[0] != 0 {
                child = removeNode(0)
            } else {
                child = allocUnitsRare(0)
                if child == 0 { return 0 }
            }
            setNumStats(child, 1)
            set8(child + 2, upSymbol)
            setFreq(child + 2, upFreq)
            setSuccessor(child + 2, upBranch + 1)
            setSuffix(child, context)
            count -= 1
            setSuccessor(chain[count], child)
            context = child
        }
        return context
    }

    private mutating func updateModel() throws {
        var fSuccessor = successor(foundState)
        let foundSymbol = symbol(foundState)
        let foundFreq = freq(foundState)
        if foundFreq < Self.maxFreq / 4, suffix(minContext) != 0 {
            let context = suffix(minContext)
            if numStats(context) == 1 {
                let state = context + 2
                if freq(state) < 32 { setFreq(state, freq(state) + 1) }
            } else {
                var state = stats(context)
                if symbol(state) != foundSymbol {
                    state = try find(foundSymbol, in: context)
                    if freq(state) >= freq(state - 6) {
                        swapStates(state, state - 6)
                        state -= 6
                    }
                }
                if freq(state) < Self.maxFreq - 9 {
                    setFreq(state, freq(state) + 2)
                    setSummFreq(context, summFreq(context) + 2)
                }
            }
        }
        if orderFall == 0 {
            minContext = try createSuccessors(skip: true)
            maxContext = minContext
            if minContext == 0 {
                restartModel()
                return
            }
            setSuccessor(foundState, minContext)
            return
        }
        set8(text, foundSymbol)
        text += 1
        var successor = text
        if text >= unitsStart {
            restartModel()
            return
        }
        if fSuccessor != 0 {
            if fSuccessor <= successor {
                let created = try createSuccessors(skip: false)
                if created == 0 {
                    restartModel()
                    return
                }
                fSuccessor = created
            }
            orderFall -= 1
            if orderFall == 0 {
                successor = fSuccessor
                if maxContext != minContext { text -= 1 }
            }
        } else {
            setSuccessor(foundState, successor)
            fSuccessor = minContext
        }
        let ns = numStats(minContext)
        let s0 = summFreq(minContext) - ns - (foundFreq - 1)
        var context = maxContext
        while context != minContext {
            let ns1 = numStats(context)
            guard ns1 < 256 else { throw ArchiveFailure.damaged }
            if ns1 != 1 {
                if ns1 & 1 == 0 {
                    let oldUnits = ns1 >> 1
                    let index = unitsToIndex(oldUnits)
                    if index != unitsToIndex(oldUnits + 1) {
                        let block = allocUnits(index + 1)
                        if block == 0 {
                            restartModel()
                            return
                        }
                        let old = stats(context)
                        copyUnits(to: block, from: old, units: oldUnits)
                        insertNode(old, index)
                        setStats(context, block)
                    }
                }
                let summ = summFreq(context)
                setSummFreq(context, summ + (2 * ns1 < ns ? 1 : 0) + 2 * (4 * ns1 <= ns && summ <= 8 * ns1 ? 1 : 0))
            } else {
                let state = allocUnits(0)
                if state == 0 {
                    restartModel()
                    return
                }
                copyState(to: state, from: context + 2)
                setStats(context, state)
                setFreq(state, freq(state) < Self.maxFreq / 4 - 1 ? freq(state) << 1 : Self.maxFreq - 4)
                setSummFreq(context, freq(state) + initEsc + (ns > 3 ? 1 : 0))
            }
            var cf = 2 * foundFreq * (summFreq(context) + 6)
            let sf = s0 + summFreq(context)
            if cf < 6 * sf {
                cf = 1 + (cf > sf ? 1 : 0) + (cf >= 4 * sf ? 1 : 0)
                setSummFreq(context, summFreq(context) + 3)
            } else {
                cf = 4 + (cf >= 9 * sf ? 1 : 0) + (cf >= 12 * sf ? 1 : 0) + (cf >= 15 * sf ? 1 : 0)
                setSummFreq(context, summFreq(context) + cf)
            }
            let state = stats(context) + ns1 * 6
            setSuccessor(state, successor)
            set8(state, foundSymbol)
            setFreq(state, cf)
            setNumStats(context, ns1 + 1)
            context = suffix(context)
        }
        maxContext = fSuccessor
        minContext = fSuccessor
    }

    private mutating func rescale() throws {
        let first = stats(minContext)
        let count = numStats(minContext)
        guard count >= 2 else { throw ArchiveFailure.damaged }
        var state = foundState
        let moved = self.state(state)
        while state != first {
            copyState(to: state, from: state - 6)
            state -= 6
        }
        setState(state, moved)
        var escFreq = summFreq(minContext) - freq(state)
        let adder = orderFall != 0 ? 1 : 0
        setFreq(state, (freq(state) + 4 + adder) >> 1)
        var sumFreq = freq(state)
        for _ in 1..<count {
            state += 6
            escFreq -= freq(state)
            setFreq(state, (freq(state) + adder) >> 1)
            sumFreq += freq(state)
            if freq(state) > freq(state - 6) {
                var slot = state
                let held = self.state(slot)
                repeat {
                    copyState(to: slot, from: slot - 6)
                    slot -= 6
                } while slot != first && Int(held[1]) > freq(slot - 6)
                setState(slot, held)
            }
        }
        if freq(state) == 0 {
            var removed = 0
            repeat {
                removed += 1
                state -= 6
            } while freq(state) == 0
            escFreq += removed
            let left = count - removed
            setNumStats(minContext, left)
            if left == 1 {
                var held = self.state(first)
                var lastFreq = Int(held[1])
                repeat {
                    lastFreq -= lastFreq >> 1
                    escFreq >>= 1
                } while escFreq > 1
                held[1] = UInt8(truncatingIfNeeded: lastFreq)
                insertNode(first, unitsToIndex((count + 1) >> 1))
                foundState = minContext + 2
                setState(foundState, held)
                return
            }
            let oldUnits = (count + 1) >> 1
            let newUnits = (left + 1) >> 1
            if oldUnits != newUnits { setStats(minContext, shrinkUnits(first, from: oldUnits, to: newUnits)) }
        }
        setSummFreq(minContext, sumFreq + escFreq - (escFreq >> 1))
        foundState = stats(minContext)
    }

    private mutating func escapeFrequency(masked numMasked: Int) -> (see: Int, frequency: Int) {
        let count = numStats(minContext)
        let nonMasked = count - numMasked
        guard count != 256 else { return (Self.dummySee, 1) }
        let wider = UInt32(truncatingIfNeeded: numStats(suffix(minContext))) &- UInt32(truncatingIfNeeded: count)
        let index = Self.tables.ns2Index[nonMasked - 1] * 16
            + (UInt32(nonMasked) < wider ? 1 : 0)
            + 2 * (summFreq(minContext) < 11 * count ? 1 : 0)
            + 4 * (numMasked > nonMasked ? 1 : 0)
            + hiBitsFlag
        let r = see[index].summ >> see[index].shift
        see[index].summ = (see[index].summ - r) & 0xFFFF
        return (index, r + (r == 0 ? 1 : 0))
    }

    private mutating func updateSee(_ index: Int) {
        guard see[index].shift < 7 else { return }
        see[index].count = (see[index].count - 1) & 0xFF
        guard see[index].count == 0 else { return }
        see[index].summ = (see[index].summ << 1) & 0xFFFF
        see[index].count = 3 << see[index].shift
        see[index].shift += 1
    }

    private mutating func nextContext() throws {
        let context = successor(foundState)
        if orderFall == 0, context > text {
            minContext = context
            maxContext = context
        } else {
            try updateModel()
        }
    }

    private mutating func update1() throws {
        var state = foundState
        setFreq(state, freq(state) + 4)
        setSummFreq(minContext, summFreq(minContext) + 4)
        if freq(state) > freq(state - 6) {
            swapStates(state, state - 6)
            state -= 6
            foundState = state
            if freq(state) > Self.maxFreq { try rescale() }
        }
        try nextContext()
    }

    private mutating func update1First() throws {
        prevSuccess = 2 * freq(foundState) > summFreq(minContext) ? 1 : 0
        runLength &+= Int32(prevSuccess)
        setSummFreq(minContext, summFreq(minContext) + 4)
        setFreq(foundState, freq(foundState) + 4)
        if freq(foundState) > Self.maxFreq { try rescale() }
        try nextContext()
    }

    private mutating func updateBinary() throws {
        setFreq(foundState, freq(foundState) + (freq(foundState) < 128 ? 1 : 0))
        prevSuccess = 1
        runLength &+= 1
        try nextContext()
    }

    private mutating func update2() throws {
        setSummFreq(minContext, summFreq(minContext) + 4)
        setFreq(foundState, freq(foundState) + 4)
        if freq(foundState) > Self.maxFreq { try rescale() }
        runLength = initRL
        try updateModel()
    }

    mutating func startRange(_ bits: inout RARBits) throws {
        low = 0
        range = 0xFFFF_FFFF
        for _ in 0..<4 {
            code = code << 8 | UInt32(try bits.byte())
        }
    }

    mutating func threshold(_ total: Int) throws -> Int {
        guard total > 0 else { throw ArchiveFailure.damaged }
        range /= UInt32(truncatingIfNeeded: total)
        guard range > 0 else { throw ArchiveFailure.damaged }
        return Int((code &- low) / range)
    }

    mutating func narrow(_ start: Int, _ size: Int, _ bits: inout RARBits) throws {
        low = low &+ UInt32(truncatingIfNeeded: start) &* range
        range = range &* UInt32(truncatingIfNeeded: size)
        while true {
            if low ^ (low &+ range) >= 1 << 24 {
                if range >= 0x8000 { return }
                range = (0 &- low) & 0x7FFF
            }
            code = code << 8 | UInt32(try bits.byte())
            range <<= 8
            low <<= 8
        }
    }

    private mutating func bit(_ size0: Int, _ bits: inout RARBits) throws -> Bool {
        if try threshold(Self.binScale) < size0 {
            try narrow(0, size0, &bits)
            return false
        }
        try narrow(size0, Self.binScale - size0, &bits)
        return true
    }

    private mutating func mask(_ context: Int) {
        for index in 0..<256 { masked[index] = false }
        var state = numStats(context) == 1 ? context + 2 : stats(context)
        for _ in 0..<numStats(context) {
            masked[symbol(state)] = true
            state += 6
        }
    }

    mutating func decode(_ bits: inout RARBits) throws -> UInt8 {
        guard isValid else { throw ArchiveFailure.damaged }
        let count = numStats(minContext)
        if count != 1 {
            guard count > 1 else { throw ArchiveFailure.damaged }
            var state = stats(minContext)
            let total = summFreq(minContext)
            let target = try threshold(total)
            var high = freq(state)
            if target < high {
                try narrow(0, high, &bits)
                foundState = state
                let symbol = self.symbol(state)
                try update1First()
                return UInt8(symbol)
            }
            prevSuccess = 0
            for _ in 1..<count {
                state += 6
                high += freq(state)
                if high > target {
                    try narrow(high - freq(state), freq(state), &bits)
                    foundState = state
                    let symbol = self.symbol(state)
                    try update1()
                    return UInt8(symbol)
                }
            }
            guard target < total else { throw ArchiveFailure.damaged }
            hiBitsFlag = Self.tables.hb2Flag[symbol(foundState)]
            try narrow(high, total - high, &bits)
            mask(minContext)
        } else {
            let one = minContext + 2
            let row = freq(one) - 1
            let wider = numStats(suffix(minContext)) - 1
            guard (0..<128).contains(row), (0..<256).contains(wider) else { throw ArchiveFailure.damaged }
            hiBitsFlag = Self.tables.hb2Flag[symbol(foundState)]
            let column = prevSuccess + Self.tables.ns2BSIndex[wider] + hiBitsFlag + 2 * Self.tables.hb2Flag[symbol(one)] + Int((runLength >> 26) & 0x20)
            let index = row * 64 + column
            let probability = binSumm[index]
            if try !bit(probability, &bits) {
                binSumm[index] = probability + 128 - ((probability + 32) >> 7)
                foundState = one
                let symbol = self.symbol(one)
                try updateBinary()
                return UInt8(symbol)
            }
            binSumm[index] = probability - ((probability + 32) >> 7)
            initEsc = Self.expEscape[binSumm[index] >> 10]
            mask(minContext)
            prevSuccess = 0
        }
        while true {
            let numMasked = numStats(minContext)
            repeat {
                orderFall += 1
                guard suffix(minContext) != 0 else { throw ArchiveFailure.damaged }
                minContext = suffix(minContext)
            } while numStats(minContext) == numMasked
            let count = numStats(minContext)
            guard count > numMasked else { throw ArchiveFailure.damaged }
            let wanted = count - numMasked
            var high = 0
            var state = stats(minContext)
            var taken = 0
            for _ in 0..<count where taken < wanted {
                if !masked[symbol(state)] {
                    high += freq(state)
                    found[taken] = state
                    taken += 1
                }
                state += 6
            }
            guard taken == wanted else { throw ArchiveFailure.damaged }
            let (see, escape) = escapeFrequency(masked: numMasked)
            let total = escape + high
            let target = try threshold(total)
            if target < high {
                var sum = 0
                var pick = 0
                while true {
                    sum += freq(found[pick])
                    if sum > target { break }
                    pick += 1
                }
                let chosen = found[pick]
                try narrow(sum - freq(chosen), freq(chosen), &bits)
                updateSee(see)
                foundState = chosen
                let symbol = self.symbol(chosen)
                try update2()
                return UInt8(symbol)
            }
            guard target < total else { throw ArchiveFailure.damaged }
            try narrow(high, total - high, &bits)
            self.see[see].summ = (self.see[see].summ + total) & 0xFFFF
            for pick in 0..<wanted { masked[symbol(found[pick])] = true }
        }
    }
}
