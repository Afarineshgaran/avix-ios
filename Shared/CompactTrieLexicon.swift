import Foundation

enum CompactTrieLexiconError: Error, Equatable {
    case bufferTooSmall(remaining: Int)
    case invalidMagic
    case unsupportedVersion(Int32)
    case invalidCounts(nodeCount: Int32, wordCount: Int32, edgeCount: Int32)
    case truncatedPayload(remaining: Int, expected: Int64)
    case invalidEdgeSlice(node: Int, start: Int32, count: Int32, totalEdges: Int)
    case invalidEdgeChild(edge: Int, child: Int32, nodeCount: Int)
    case unsortedOrDuplicateEdge(node: Int, edge: Int)
}

/// Compact flat Prefix Trie lexicon mapping word -> frequency rank (0 = most frequent).
/// Pure Swift with zero UIKit dependencies (Foundation only), safe for keyboard extensions.
///
/// Binary format (`AVIXLEX1`, little-endian):
/// - Header (24 bytes):
///   - `magic`: 8 bytes ASCII `"AVIXLEX1"`
///   - `version`: Int32 = 1
///   - `nodeCount`: Int32 (>= 1; node 0 is root)
///   - `wordCount`: Int32 (>= 0)
///   - `edgeCount`: Int32 (>= 0)
/// - Node table (columnar, `nodeCount` entries each):
///   - `edgeStart`: Int32[nodeCount]
///   - `edgeCount`: Int32[nodeCount]
///   - `rank`: Int32[nodeCount] (-1 for non-terminal nodes)
/// - Edge table (columnar, `edgeCount` entries each, sorted strictly ascending by UTF-16 code unit per node):
///   - `edgeChar`: UInt16[edgeCount]
///   - `edgeChild`: Int32[edgeCount]
final class CompactTrieLexicon {
    static let magicString = "AVIXLEX1"
    private static let magic: [UInt8] = Array("AVIXLEX1".utf8)
    static let formatVersion: Int32 = 1

    private static let headerSize = 24
    private static let nodeBytes = 12 // 3 * Int32
    private static let edgeBytes = 6  // UInt16 + Int32

    static let indelCost: Double = 0.85
    static let transpositionCost: Double = 0.4
    private static let eps: Double = 1e-9

    private let edgeStart: [Int32]
    private let edgeCount: [Int32]
    private let nodeRank: [Int32]
    private let edgeChar: [UInt16]
    private let edgeChild: [Int32]

    /// Total number of distinct words stored in the trie.
    let wordCount: Int

    /// Alias for `wordCount` (parity with Android `CompactTrieLexicon.size`).
    var size: Int { wordCount }

    private init(
        edgeStart: [Int32],
        edgeCount: [Int32],
        nodeRank: [Int32],
        edgeChar: [UInt16],
        edgeChild: [Int32],
        wordCount: Int
    ) {
        self.edgeStart = edgeStart
        self.edgeCount = edgeCount
        self.nodeRank = nodeRank
        self.edgeChar = edgeChar
        self.edgeChild = edgeChild
        self.wordCount = wordCount
    }

    // MARK: - Loading

    /// Loads an `AVIXLEX1` binary lexicon resource from `bundle` (checks root first, then `Dict/` subdirectory).
    static func fromBundle(_ bundle: Bundle = .main, resource: String) -> CompactTrieLexicon? {
        let (name, ext) = splitResource(resource, defaultExtension: "bin")
        let url = bundle.url(forResource: name, withExtension: ext)
            ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "Dict")
        guard let url,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        return try? fromData(data)
    }

    /// Deserializes an `AVIXLEX1` little-endian binary trie from `data`.
    static func fromData(_ data: Data) throws -> CompactTrieLexicon {
        try data.withUnsafeBytes { raw in
            guard raw.count >= headerSize else {
                throw CompactTrieLexiconError.bufferTooSmall(remaining: raw.count)
            }

            for i in 0..<magic.count where raw[i] != magic[i] {
                throw CompactTrieLexiconError.invalidMagic
            }

            let version = readInt32LE(raw, offset: 8)
            guard version == formatVersion else {
                throw CompactTrieLexiconError.unsupportedVersion(version)
            }

            let nodeCount32 = readInt32LE(raw, offset: 12)
            let wordCount32 = readInt32LE(raw, offset: 16)
            let totalEdges32 = readInt32LE(raw, offset: 20)
            guard nodeCount32 >= 1, wordCount32 >= 0, totalEdges32 >= 0 else {
                throw CompactTrieLexiconError.invalidCounts(
                    nodeCount: nodeCount32,
                    wordCount: wordCount32,
                    edgeCount: totalEdges32
                )
            }

            let nodeCount = Int(nodeCount32)
            let wordCount = Int(wordCount32)
            let totalEdges = Int(totalEdges32)

            let expectedPayload = Int64(nodeCount) * Int64(nodeBytes) + Int64(totalEdges) * Int64(edgeBytes)
            let remaining = raw.count - headerSize
            guard Int64(remaining) >= expectedPayload else {
                throw CompactTrieLexiconError.truncatedPayload(remaining: remaining, expected: expectedPayload)
            }

            var cursor = headerSize

            var edgeStart = [Int32](repeating: 0, count: nodeCount)
            for i in 0..<nodeCount {
                edgeStart[i] = readInt32LE(raw, offset: cursor)
                cursor += 4
            }

            var edgeCount = [Int32](repeating: 0, count: nodeCount)
            for i in 0..<nodeCount {
                edgeCount[i] = readInt32LE(raw, offset: cursor)
                cursor += 4
            }

            var nodeRank = [Int32](repeating: 0, count: nodeCount)
            for i in 0..<nodeCount {
                nodeRank[i] = readInt32LE(raw, offset: cursor)
                cursor += 4
            }

            var edgeChar = [UInt16](repeating: 0, count: totalEdges)
            for i in 0..<totalEdges {
                edgeChar[i] = readUInt16LE(raw, offset: cursor)
                cursor += 2
            }

            var edgeChild = [Int32](repeating: 0, count: totalEdges)
            for i in 0..<totalEdges {
                edgeChild[i] = readInt32LE(raw, offset: cursor)
                cursor += 4
            }

            for n in 0..<nodeCount {
                let start32 = edgeStart[n]
                let count32 = edgeCount[n]
                guard start32 >= 0,
                      count32 >= 0,
                      Int64(start32) + Int64(count32) <= Int64(totalEdges) else {
                    throw CompactTrieLexiconError.invalidEdgeSlice(
                        node: n,
                        start: start32,
                        count: count32,
                        totalEdges: totalEdges
                    )
                }

                let start = Int(start32)
                let end = start + Int(count32)
                for e in start..<end {
                    let child = edgeChild[e]
                    guard child >= 0, Int(child) < nodeCount else {
                        throw CompactTrieLexiconError.invalidEdgeChild(
                            edge: e,
                            child: child,
                            nodeCount: nodeCount
                        )
                    }
                    if e > start && edgeChar[e] <= edgeChar[e - 1] {
                        throw CompactTrieLexiconError.unsortedOrDuplicateEdge(node: n, edge: e)
                    }
                }
            }

            return CompactTrieLexicon(
                edgeStart: edgeStart,
                edgeCount: edgeCount,
                nodeRank: nodeRank,
                edgeChar: edgeChar,
                edgeChild: edgeChild,
                wordCount: wordCount
            )
        }
    }

    /// Builds a `CompactTrieLexicon` from `words`, trimming whitespace, skipping blanks,
    /// and assigning rank = 0-based index of first occurrence (distinct).
    static func fromWords(_ words: [String]) -> CompactTrieLexicon {
        let root = BuilderNode()
        var nextRank: Int32 = 0

        for raw in words {
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { continue }
            var node = root
            for unit in word.utf16 {
                if let existing = node.children[unit] {
                    node = existing
                } else {
                    let created = BuilderNode()
                    node.children[unit] = created
                    node = created
                }
            }
            if node.rank < 0 {
                node.rank = nextRank
                nextRank += 1
            }
        }

        // BFS node ordering matches Android/Python compiler layout for cache-friendly sibling traversal.
        var nodes: [BuilderNode] = [root]
        var cursor = 0
        var totalEdges = 0
        while cursor < nodes.count {
            let current = nodes[cursor]
            cursor += 1
            let sortedEdges = current.children.sorted { $0.key < $1.key }
            current.sortedEdges = sortedEdges
            totalEdges += sortedEdges.count
            for (_, child) in sortedEdges {
                child.id = Int32(nodes.count)
                nodes.append(child)
            }
        }

        let nodeCount = nodes.count
        var edgeStart = [Int32](repeating: 0, count: nodeCount)
        var edgeCount = [Int32](repeating: 0, count: nodeCount)
        var nodeRank = [Int32](repeating: -1, count: nodeCount)
        var edgeChar = [UInt16]()
        var edgeChild = [Int32]()
        edgeChar.reserveCapacity(totalEdges)
        edgeChild.reserveCapacity(totalEdges)

        var edgeIdx: Int32 = 0
        for n in 0..<nodeCount {
            let bn = nodes[n]
            edgeStart[n] = edgeIdx
            edgeCount[n] = Int32(bn.sortedEdges.count)
            nodeRank[n] = bn.rank
            for (unit, child) in bn.sortedEdges {
                edgeChar.append(unit)
                edgeChild.append(child.id)
                edgeIdx += 1
            }
        }

        return CompactTrieLexicon(
            edgeStart: edgeStart,
            edgeCount: edgeCount,
            nodeRank: nodeRank,
            edgeChar: edgeChar,
            edgeChild: edgeChild,
            wordCount: Int(nextRank)
        )
    }

    /// Serializes this lexicon into the little-endian `AVIXLEX1` binary format.
    func toData() -> Data {
        let nodeCount = edgeStart.count
        let totalEdges = edgeChar.count
        let totalBytes = Self.headerSize + nodeCount * Self.nodeBytes + totalEdges * Self.edgeBytes
        var data = Data(capacity: totalBytes)

        data.append(contentsOf: Self.magic)
        Self.appendInt32LE(&data, Self.formatVersion)
        Self.appendInt32LE(&data, Int32(nodeCount))
        Self.appendInt32LE(&data, Int32(wordCount))
        Self.appendInt32LE(&data, Int32(totalEdges))

        for v in edgeStart { Self.appendInt32LE(&data, v) }
        for v in edgeCount { Self.appendInt32LE(&data, v) }
        for v in nodeRank { Self.appendInt32LE(&data, v) }
        for v in edgeChar { Self.appendUInt16LE(&data, v) }
        for v in edgeChild { Self.appendInt32LE(&data, v) }

        return data
    }

    // MARK: - Queries

    func contains(_ word: String) -> Bool {
        rank(of: word) != nil
    }

    /// Returns the 0-based frequency rank for `word`, or `nil` if not present.
    func rank(of word: String) -> Int? {
        guard !word.isEmpty else { return nil }
        let node = findNode(word)
        guard node >= 0 else { return nil }
        let r = nodeRank[node]
        return r >= 0 ? Int(r) : nil
    }

    /// Returns up to `limit` `(word, rank)` entries starting with `prefix`, sorted by rank ascending
    /// (ties broken lexicographically by UTF-16 code units).
    ///
    /// Note: If `prefix` itself is stored in the trie, it **is included** in the results.
    func prefixMatches(prefix: String, limit: Int) -> [(word: String, rank: Int)] {
        guard limit > 0 else { return [] }
        let startNode = prefix.isEmpty ? 0 : findNode(prefix)
        guard startNode >= 0 else { return [] }

        var heap = MaxHeap<PrefixCandidate>(capacity: min(limit, 64)) { a, b in
            // Returns true when `a` is strictly worse than `b` (so worst sits at heap root).
            if a.rank != b.rank { return a.rank > b.rank }
            return Self.utf16GreaterThan(a.units, b.units)
        }
        var buffer = Array(prefix.utf16)

        func dfs(_ node: Int) {
            let r = nodeRank[node]
            if r >= 0 {
                let rank = Int(r)
                if heap.count < limit {
                    heap.push(PrefixCandidate(units: buffer, rank: rank))
                } else if let worst = heap.peek,
                          rank < worst.rank || (rank == worst.rank && Self.utf16LessThan(buffer, worst.units)) {
                    heap.replaceRoot(PrefixCandidate(units: buffer, rank: rank))
                }
            }

            let start = Int(edgeStart[node])
            let end = start + Int(edgeCount[node])
            for i in start..<end {
                buffer.append(edgeChar[i])
                dfs(Int(edgeChild[i]))
                buffer.removeLast()
            }
        }

        dfs(startNode)

        guard !heap.isEmpty else { return [] }
        return heap.elements
            .sorted { a, b in
                if a.rank != b.rank { return a.rank < b.rank }
                return Self.utf16LessThan(a.units, b.units)
            }
            .map { (word: String(utf16CodeUnits: $0.units, count: $0.units.count), rank: $0.rank) }
    }

    /// Trie-pruned fuzzy search using Optimal String Alignment (restricted Damerau-Levenshtein) distance with:
    /// - exact UTF-16 code unit match cost: `0.0`
    /// - substitution cost: `max(0.0, substitutionCost(candidateUnit, targetUnit))`
    /// - insertion / deletion cost: `0.85`
    /// - adjacent transposition cost: `0.4`
    ///
    /// Returns up to `limit` `(word, cost)` pairs with `cost <= maxCost`, sorted by `cost` ascending
    /// (ties broken by word rank ascending, then UTF-16 word order ascending).
    ///
    /// Note: Exact matches (cost `0.0`) **are included** when present in the trie. Pruning accounts
    /// for adjacent transpositions so valid matches with `cost <= maxCost` are never falsely pruned
    /// even when `maxCost < 0.85`.
    func fuzzySearch(
        target: String,
        maxCost: Double,
        substitutionCost: (UInt16, UInt16) -> Double,
        limit: Int = 5
    ) -> [(word: String, cost: Double)] {
        guard limit > 0, maxCost >= 0.0, !target.isEmpty else { return [] }

        let targetUnits = Array(target.utf16)
        let m = targetUnits.count
        let bound = maxCost + Self.eps
        var rowPool: [[Double]] = []
        rowPool.reserveCapacity(m + 4)

        func ensureRow(_ depth: Int) {
            while rowPool.count <= depth {
                rowPool.append([Double](repeating: 0.0, count: m + 1))
            }
        }

        ensureRow(0)
        for j in 0...m {
            rowPool[0][j] = Double(j) * Self.indelCost
        }

        var heap = MaxHeap<FuzzyCandidate>(capacity: min(limit, 64)) { a, b in
            if a.cost != b.cost { return a.cost > b.cost }
            if a.rank != b.rank { return a.rank > b.rank }
            return Self.utf16GreaterThan(a.units, b.units)
        }

        var buffer: [UInt16] = []
        buffer.reserveCapacity(m + 2)

        func offerMatch(cost: Double, rank: Int) {
            if heap.count < limit {
                heap.push(FuzzyCandidate(units: buffer, cost: cost, rank: rank))
            } else if let worst = heap.peek {
                let better = cost < worst.cost
                    || (cost == worst.cost && (rank < worst.rank || (rank == worst.rank && Self.utf16LessThan(buffer, worst.units))))
                if better {
                    heap.replaceRoot(FuzzyCandidate(units: buffer, cost: cost, rank: rank))
                }
            }
        }

        func dfs(node: Int, depth: Int, prevChar: UInt16) {
            ensureRow(depth)
            let prevRow = rowPool[depth - 1]
            let hasGrandPrev = depth >= 2
            let grandPrevRow = hasGrandPrev ? rowPool[depth - 2] : prevRow
            var currRow = rowPool[depth]

            let start = Int(edgeStart[node])
            let end = start + Int(edgeCount[node])

            for i in start..<end {
                let ch = edgeChar[i]
                let child = Int(edgeChild[i])

                currRow[0] = prevRow[0] + Self.indelCost
                var rowMin = currRow[0]
                var transpositionReachable = false

                for j in 1...m {
                    let targetChar = targetUnits[j - 1]
                    let delCost = prevRow[j] + Self.indelCost
                    let insCost = currRow[j - 1] + Self.indelCost
                    let subDelta = ch == targetChar ? 0.0 : max(0.0, substitutionCost(ch, targetChar))
                    let subCost = prevRow[j - 1] + subDelta

                    var best = delCost
                    if insCost < best { best = insCost }
                    if subCost < best { best = subCost }

                    if hasGrandPrev && j >= 2 && ch == targetUnits[j - 2] && prevChar == targetChar {
                        let transCost = grandPrevRow[j - 2] + Self.transpositionCost
                        if transCost < best { best = transCost }
                    }

                    currRow[j] = best
                    if best < rowMin { rowMin = best }

                    if !transpositionReachable && j >= 2 && ch == targetChar &&
                        prevRow[j - 2] + Self.transpositionCost <= bound {
                        transpositionReachable = true
                    }
                }

                // Store computed row back so recursive children see it without copying arrays unnecessarily.
                rowPool[depth] = currRow

                let rank = nodeRank[child]
                let wordCost = currRow[m]
                if rank >= 0 && wordCost <= bound {
                    buffer.append(ch)
                    offerMatch(cost: wordCost, rank: Int(rank))
                    buffer.removeLast()
                }

                if edgeCount[child] > 0 && (rowMin <= bound || transpositionReachable) {
                    buffer.append(ch)
                    dfs(node: child, depth: depth + 1, prevChar: ch)
                    buffer.removeLast()
                }
            }
        }

        dfs(node: 0, depth: 1, prevChar: 0)

        guard !heap.isEmpty else { return [] }
        return heap.elements
            .sorted { a, b in
                if a.cost != b.cost { return a.cost < b.cost }
                if a.rank != b.rank { return a.rank < b.rank }
                return Self.utf16LessThan(a.units, b.units)
            }
            .map { (word: String(utf16CodeUnits: $0.units, count: $0.units.count), cost: $0.cost) }
    }

    // MARK: - Private Trie Helpers

    private func findNode(_ word: String) -> Int {
        var node = 0
        for unit in word.utf16 {
            let child = findChild(node: node, unit: unit)
            guard child >= 0 else { return -1 }
            node = child
        }
        return node
    }

    private func findChild(node: Int, unit: UInt16) -> Int {
        var lo = Int(edgeStart[node])
        var hi = lo + Int(edgeCount[node]) - 1
        while lo <= hi {
            let mid = lo + ((hi - lo) >> 1)
            let midChar = edgeChar[mid]
            if midChar < unit {
                lo = mid + 1
            } else if midChar > unit {
                hi = mid - 1
            } else {
                return Int(edgeChild[mid])
            }
        }
        return -1
    }

    private static func utf16LessThan(_ a: [UInt16], _ b: [UInt16]) -> Bool {
        let count = min(a.count, b.count)
        for i in 0..<count {
            if a[i] != b[i] { return a[i] < b[i] }
        }
        return a.count < b.count
    }

    private static func utf16GreaterThan(_ a: [UInt16], _ b: [UInt16]) -> Bool {
        let count = min(a.count, b.count)
        for i in 0..<count {
            if a[i] != b[i] { return a[i] > b[i] }
        }
        return a.count > b.count
    }

    // MARK: - Binary Helpers

    @inline(__always)
    private static func readUInt16LE(_ raw: UnsafeRawBufferPointer, offset: Int) -> UInt16 {
        UInt16(raw[offset]) | (UInt16(raw[offset + 1]) << 8)
    }

    @inline(__always)
    private static func readInt32LE(_ raw: UnsafeRawBufferPointer, offset: Int) -> Int32 {
        let bits = UInt32(raw[offset])
            | (UInt32(raw[offset + 1]) << 8)
            | (UInt32(raw[offset + 2]) << 16)
            | (UInt32(raw[offset + 3]) << 24)
        return Int32(bitPattern: bits)
    }

    @inline(__always)
    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
    }

    @inline(__always)
    private static func appendInt32LE(_ data: inout Data, _ value: Int32) {
        let bits = UInt32(bitPattern: value)
        data.append(UInt8(truncatingIfNeeded: bits))
        data.append(UInt8(truncatingIfNeeded: bits >> 8))
        data.append(UInt8(truncatingIfNeeded: bits >> 16))
        data.append(UInt8(truncatingIfNeeded: bits >> 24))
    }

    private static func splitResource(_ resource: String, defaultExtension: String) -> (String, String) {
        let suffix = ".\(defaultExtension)"
        if resource.hasSuffix(suffix) {
            return (String(resource.dropLast(suffix.count)), defaultExtension)
        }
        return (resource, defaultExtension)
    }

    // MARK: - Internal Types

    private final class BuilderNode {
        var id: Int32 = 0
        var rank: Int32 = -1
        var children: [UInt16: BuilderNode] = [:]
        var sortedEdges: [(UInt16, BuilderNode)] = []
    }

    private struct PrefixCandidate {
        let units: [UInt16]
        let rank: Int
    }

    private struct FuzzyCandidate {
        let units: [UInt16]
        let cost: Double
        let rank: Int
    }

    /// Minimal binary heap where the element satisfying `isWorse(a, b)` stays at index 0.
    private struct MaxHeap<Element> {
        private(set) var elements: [Element] = []
        private let isWorse: (Element, Element) -> Bool

        var count: Int { elements.count }
        var isEmpty: Bool { elements.isEmpty }
        var peek: Element? { elements.first }

        init(capacity: Int, isWorse: @escaping (Element, Element) -> Bool) {
            self.isWorse = isWorse
            self.elements.reserveCapacity(capacity)
        }

        mutating func push(_ value: Element) {
            elements.append(value)
            siftUp(from: elements.count - 1)
        }

        mutating func replaceRoot(_ value: Element) {
            guard !elements.isEmpty else {
                elements.append(value)
                return
            }
            elements[0] = value
            siftDown(from: 0)
        }

        private mutating func siftUp(from index: Int) {
            var child = index
            while child > 0 {
                let parent = (child - 1) >> 1
                guard isWorse(elements[child], elements[parent]) else { break }
                elements.swapAt(child, parent)
                child = parent
            }
        }

        private mutating func siftDown(from index: Int) {
            var parent = index
            let count = elements.count
            while true {
                let left = (parent << 1) + 1
                let right = left + 1
                var worst = parent
                if left < count && isWorse(elements[left], elements[worst]) {
                    worst = left
                }
                if right < count && isWorse(elements[right], elements[worst]) {
                    worst = right
                }
                if worst == parent { break }
                elements.swapAt(parent, worst)
                parent = worst
            }
        }
    }
}
