import Foundation

enum CompactNgramModelError: Error, Equatable {
    case bufferTooSmall(remaining: Int)
    case invalidMagic
    case unsupportedVersion(Int32)
    case invalidEntryCount(Int32)
    case truncatedEntry(index: Int, field: String)
    case unsortedOrDuplicateKey(index: Int)
    case invalidUTF8Word(entry: Int, candidate: Int)
    case keyTooLong(Int)
    case wordTooLong(Int)
    case tooManyCandidates(Int)
}

/// Compact quantized 8-bit (`0...255` unsigned byte) bigram/trigram next-word lookup table.
/// Pure Swift with zero UIKit dependencies (Foundation only), safe for keyboard extensions.
///
/// Binary format (`AVIXNGM1`, little-endian):
/// - Header (16 bytes):
///   - `magic`: 8 bytes ASCII `"AVIXNGM1"`
///   - `version`: Int32 = 1
///   - `entryCount`: Int32 (>= 0)
/// - Entries (repeated `entryCount` times, sorted strictly ascending by unsigned UTF-8 bytes of key):
///   - `keyLen`: UInt16 (byte length of UTF-8 normalized context key)
///   - `keyBytes`: UInt8[keyLen]
///   - `candCount`: UInt8 (0...255)
///   - candidates (repeated `candCount` times, sorted by score descending, then word ascending):
///     - `wordLen`: UInt16 (byte length of UTF-8 candidate word)
///     - `wordBytes`: UInt8[wordLen]
///     - `score`: UInt8 (0...255 unsigned)
final class CompactNgramModel {
    static let magicString = "AVIXNGM1"
    private static let magic: [UInt8] = Array("AVIXNGM1".utf8)
    static let formatVersion: Int32 = 1

    private static let headerSize = 16
    private static let maxUInt8 = 0xFF
    private static let maxUInt16 = 0xFFFF

    private let keys: [[UInt8]]
    private let candidateWords: [[String]]
    private let candidateScores: [[Int]]

    /// Total number of context keys stored in the table.
    var entryCount: Int { keys.count }

    /// Alias for `entryCount` (parity with Android `CompactNgramModel.size`).
    var size: Int { keys.count }

    private init(keys: [[UInt8]], candidateWords: [[String]], candidateScores: [[Int]]) {
        self.keys = keys
        self.candidateWords = candidateWords
        self.candidateScores = candidateScores
    }

    // MARK: - Loading

    /// Loads an `AVIXNGM1` binary n-gram table resource from `bundle` (checks root first, then `Dict/` subdirectory).
    static func fromBundle(_ bundle: Bundle = .main, resource: String = "ngram_base") -> CompactNgramModel? {
        let (name, ext) = splitResource(resource, defaultExtension: "bin")
        let url = bundle.url(forResource: name, withExtension: ext)
            ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "Dict")
        guard let url,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        return try? fromData(data)
    }

    /// Deserializes an `AVIXNGM1` little-endian binary n-gram model from `data`.
    static func fromData(_ data: Data) throws -> CompactNgramModel {
        try data.withUnsafeBytes { raw in
            guard raw.count >= headerSize else {
                throw CompactNgramModelError.bufferTooSmall(remaining: raw.count)
            }

            for i in 0..<magic.count where raw[i] != magic[i] {
                throw CompactNgramModelError.invalidMagic
            }

            let version = readInt32LE(raw, offset: 8)
            guard version == formatVersion else {
                throw CompactNgramModelError.unsupportedVersion(version)
            }

            let entryCount32 = readInt32LE(raw, offset: 12)
            guard entryCount32 >= 0 else {
                throw CompactNgramModelError.invalidEntryCount(entryCount32)
            }

            let entryCount = Int(entryCount32)
            var keys: [[UInt8]] = []
            var candidateWords: [[String]] = []
            var candidateScores: [[Int]] = []
            keys.reserveCapacity(entryCount)
            candidateWords.reserveCapacity(entryCount)
            candidateScores.reserveCapacity(entryCount)

            var cursor = headerSize
            for i in 0..<entryCount {
                guard raw.count - cursor >= 2 else {
                    throw CompactNgramModelError.truncatedEntry(index: i, field: "keyLen")
                }
                let keyLen = Int(readUInt16LE(raw, offset: cursor))
                cursor += 2

                guard raw.count - cursor >= keyLen + 1 else {
                    throw CompactNgramModelError.truncatedEntry(index: i, field: "keyBytes/candCount")
                }
                let keyBytes = Array(raw[cursor..<(cursor + keyLen)])
                cursor += keyLen

                if i > 0 && compareUnsignedBytes(keys[i - 1], keyBytes) >= 0 {
                    throw CompactNgramModelError.unsortedOrDuplicateKey(index: i)
                }

                let candCount = Int(raw[cursor])
                cursor += 1

                var words: [String] = []
                var scores: [Int] = []
                words.reserveCapacity(candCount)
                scores.reserveCapacity(candCount)

                for j in 0..<candCount {
                    guard raw.count - cursor >= 2 else {
                        throw CompactNgramModelError.truncatedEntry(index: i, field: "wordLen[\(j)]")
                    }
                    let wordLen = Int(readUInt16LE(raw, offset: cursor))
                    cursor += 2

                    guard raw.count - cursor >= wordLen + 1 else {
                        throw CompactNgramModelError.truncatedEntry(index: i, field: "wordBytes/score[\(j)]")
                    }
                    let wordSlice = UnsafeRawBufferPointer(rebasing: raw[cursor..<(cursor + wordLen)])
                    guard let word = String(bytes: wordSlice, encoding: .utf8) else {
                        throw CompactNgramModelError.invalidUTF8Word(entry: i, candidate: j)
                    }
                    cursor += wordLen

                    let score = Int(raw[cursor])
                    cursor += 1

                    words.append(word)
                    scores.append(score)
                }

                keys.append(keyBytes)
                candidateWords.append(words)
                candidateScores.append(scores)
            }

            return CompactNgramModel(
                keys: keys,
                candidateWords: candidateWords,
                candidateScores: candidateScores
            )
        }
    }

    /// Builds a `CompactNgramModel` from a seed map `context -> ordered next words`.
    /// Keys are normalized (`ي->ی, ك->ک, ة->ه`, whitespace collapsed, lowercased).
    /// Values are normalized (`ي->ی, ك->ک, ة->ه`, trimmed) and deduplicated preserving order.
    /// Assigned scores decay deterministically: `max(1, min(255, 255 - idx * 20))`.
    static func fromSeedMap(_ seeds: [String: [String]]) -> CompactNgramModel {
        var merged: [String: [String]] = [:]
        var seenPerKey: [String: Set<String>] = [:]

        for (rawKey, rawValues) in seeds {
            let key = normalizeKey(rawKey)
            guard !key.isEmpty else { continue }
            var dest = merged[key] ?? []
            var seen = seenPerKey[key] ?? Set<String>()
            for rawValue in rawValues {
                let value = normalizeValue(rawValue)
                if !value.isEmpty && dest.count < maxUInt8 && seen.insert(value).inserted {
                    dest.append(value)
                }
            }
            if !dest.isEmpty {
                merged[key] = dest
                seenPerKey[key] = seen
            }
        }

        let sortedEntries = merged
            .map { (keyBytes: Array($0.key.utf8), words: $0.value) }
            .sorted { compareUnsignedBytes($0.keyBytes, $1.keyBytes) < 0 }

        var keys: [[UInt8]] = []
        var candidateWords: [[String]] = []
        var candidateScores: [[Int]] = []
        keys.reserveCapacity(sortedEntries.count)
        candidateWords.reserveCapacity(sortedEntries.count)
        candidateScores.reserveCapacity(sortedEntries.count)

        for entry in sortedEntries {
            keys.append(entry.keyBytes)
            candidateWords.append(entry.words)
            candidateScores.append(entry.words.indices.map { idx in
                max(1, min(maxUInt8, 255 - idx * 20))
            })
        }

        return CompactNgramModel(
            keys: keys,
            candidateWords: candidateWords,
            candidateScores: candidateScores
        )
    }

    /// Serializes this model into the little-endian `AVIXNGM1` binary format.
    func toData() throws -> Data {
        var totalBytes = Self.headerSize
        var encodedWords: [[[UInt8]]] = []
        encodedWords.reserveCapacity(keys.count)

        for i in keys.indices {
            let keyLen = keys[i].count
            guard keyLen <= Self.maxUInt16 else {
                throw CompactNgramModelError.keyTooLong(keyLen)
            }
            let words = candidateWords[i]
            guard words.count <= Self.maxUInt8 else {
                throw CompactNgramModelError.tooManyCandidates(words.count)
            }

            totalBytes += 2 + keyLen + 1
            var encodedRow: [[UInt8]] = []
            encodedRow.reserveCapacity(words.count)
            for word in words {
                let wb = Array(word.utf8)
                guard wb.count <= Self.maxUInt16 else {
                    throw CompactNgramModelError.wordTooLong(wb.count)
                }
                encodedRow.append(wb)
                totalBytes += 2 + wb.count + 1
            }
            encodedWords.append(encodedRow)
        }

        var data = Data(capacity: totalBytes)
        data.append(contentsOf: Self.magic)
        Self.appendInt32LE(&data, Self.formatVersion)
        Self.appendInt32LE(&data, Int32(keys.count))

        for i in keys.indices {
            let keyBytes = keys[i]
            Self.appendUInt16LE(&data, UInt16(keyBytes.count))
            data.append(contentsOf: keyBytes)

            let words = encodedWords[i]
            let scores = candidateScores[i]
            data.append(UInt8(words.count))
            for j in words.indices {
                let wb = words[j]
                Self.appendUInt16LE(&data, UInt16(wb.count))
                data.append(contentsOf: wb)
                data.append(UInt8(max(0, min(Self.maxUInt8, scores[j]))))
            }
        }

        return data
    }

    // MARK: - Queries

    /// Looks up up to `limit` `(word, score)` pairs for an exact normalized `context` key
    /// (1-word bigram key or 2-word trigram key `"w1 w2"`), sorted by score descending.
    func lookup(context: String, limit: Int = 5) -> [(word: String, score: Int)] {
        guard limit > 0, !keys.isEmpty else { return [] }
        let norm = Self.normalizeKey(context)
        guard !norm.isEmpty else { return [] }

        let target = Array(norm.utf8)
        let idx = binarySearchKeys(target)
        guard idx >= 0 else { return [] }

        let words = candidateWords[idx]
        let scores = candidateScores[idx]
        let count = min(limit, words.count)
        guard count > 0 else { return [] }

        return (0..<count).map { (word: words[$0], score: scores[$0]) }
    }

    /// Queries next-word continuations checking the 2-word trigram context (`"\(prevTwoWord) \(prevWord)"`)
    /// first, then backfilling remaining slots from the 1-word bigram context (`prevWord`).
    /// Deduplicates candidates while preserving higher-order context priority.
    func continuations(
        after prevWord: String,
        preceding prevTwoWord: String? = nil,
        limit: Int = 5
    ) -> [(word: String, score: Int)] {
        guard limit > 0, !keys.isEmpty else { return [] }

        var results: [(word: String, score: Int)] = []
        results.reserveCapacity(limit)
        var seen = Set<String>()

        if let prevTwoWord {
            let p2 = Self.normalizeKey(prevTwoWord)
            let p1 = Self.normalizeKey(prevWord)
            if !p2.isEmpty && !p1.isEmpty {
                for item in lookup(context: "\(p2) \(p1)", limit: limit) {
                    if seen.insert(item.word).inserted {
                        results.append(item)
                        if results.count >= limit { return results }
                    }
                }
            }
        }

        for item in lookup(context: prevWord, limit: limit) {
            if seen.insert(item.word).inserted {
                results.append(item)
                if results.count >= limit { return results }
            }
        }

        return results
    }

    // MARK: - Normalization

    /// Normalizes a context lookup key: `ي->ی`, `ك->ک`, `ة->ه`, trims, collapses whitespace, lowercases.
    static func normalizeKey(_ raw: String) -> String {
        let mapped = normalizePersianChars(raw)
        var collapsed = ""
        collapsed.reserveCapacity(mapped.count)
        var inWhitespace = false
        for scalar in mapped.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !collapsed.isEmpty {
                    inWhitespace = true
                }
            } else {
                if inWhitespace {
                    collapsed.append(" ")
                    inWhitespace = false
                }
                collapsed.unicodeScalars.append(scalar)
            }
        }
        return collapsed.lowercased()
    }

    /// Normalizes a candidate word value: `ي->ی`, `ك->ک`, `ة->ه`, trims boundary whitespace.
    static func normalizeValue(_ raw: String) -> String {
        normalizePersianChars(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizePersianChars(_ input: String) -> String {
        input
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "ة", with: "ه")
    }

    // MARK: - Search & Binary Helpers

    private func binarySearchKeys(_ target: [UInt8]) -> Int {
        var lo = 0
        var hi = keys.count - 1
        while lo <= hi {
            let mid = lo + ((hi - lo) >> 1)
            let cmp = Self.compareUnsignedBytes(keys[mid], target)
            if cmp < 0 {
                lo = mid + 1
            } else if cmp > 0 {
                hi = mid - 1
            } else {
                return mid
            }
        }
        return -1
    }

    private static func compareUnsignedBytes(_ a: [UInt8], _ b: [UInt8]) -> Int {
        let minLen = min(a.count, b.count)
        for i in 0..<minLen {
            if a[i] != b[i] {
                return a[i] < b[i] ? -1 : 1
            }
        }
        if a.count == b.count { return 0 }
        return a.count < b.count ? -1 : 1
    }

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
}
