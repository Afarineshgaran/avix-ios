import Foundation
import SQLite3

/// Extension-safe, thread-safe native SQLite3 store for Avix's personalized language model.
/// Uses WAL mode for safe cross-process sharing between `AvixApp` and `AvixKeyboard`,
/// a write-behind dirty buffer to avoid blocking keystrokes, periodic pruning, and
/// one-time migration from legacy `AvixLearnedMemory` in App Group `UserDefaults`.
final class PersonalLmDatabase {
    static let databaseFileName = "avix_personal_lm.sqlite"
    static let defaultMaxWords = 3000
    static let defaultMaxBigramKeys = 2000
    static let defaultMaxTrigramKeys = 3000
    private static let pruneWriteInterval = 250
    private static let metaLegacyImported = "legacy_imported"
    private static let snapshotScaleFactor: Double = 10.0
    private static let snapshotMinCombinedScore: Double = 0.05
    private static let singleCharLearnable: Set<String> = ["و", "I", "a", "A"]
    private static let tokenTrimChars = CharacterSet.whitespacesAndNewlines.union(
        CharacterSet(charactersIn: ".،؛؟!,;:«»()[]{}\"'")
    )
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    struct ScoredEntry: Equatable {
        let score: Double
        let lastUpdatedMs: Int64
    }

    private struct WordKey: Hashable {
        let word: String
        let bucket: ContextBucket
    }

    private struct NgramKey: Hashable {
        let ctx: String
        let nextWord: String
        let bucket: ContextBucket
    }

    private struct NegativeKey: Hashable {
        let typed: String
        let rejected: String
    }

    private struct NegativeValue: Equatable {
        let count: Int
        let lastUpdatedMs: Int64
    }

    static let shared: PersonalLmDatabase = {
        let url = defaultDatabaseURL()
        return PersonalLmDatabase(url: url, legacyDefaults: SharedConstants.sharedDefaults)
    }()

    private static func defaultDatabaseURL() -> URL {
        if let containerURL = SharedConstants.sharedContainerURL {
            return containerURL.appendingPathComponent(databaseFileName)
        }
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            return appSupport.appendingPathComponent(databaseFileName)
        }
        return URL(fileURLWithPath: ":memory:")
    }

    private static func sqlitePath(for url: URL) -> String {
        if url.absoluteString == ":memory:" || url.path == ":memory:" || url.lastPathComponent == ":memory:" {
            return ":memory:"
        }
        return url.path
    }

    let databaseURL: URL
    private let isInMemory: Bool
    private var db: OpaquePointer?

    /// Lock ordering rule: always acquire `dbLock` before `bufferLock` when both are needed.
    private let dbLock = NSLock()
    private let bufferLock = NSLock()

    private var dirtyWords: [WordKey: ScoredEntry] = [:]
    private var dirtyBigrams: [NgramKey: ScoredEntry] = [:]
    private var dirtyTrigrams: [NgramKey: ScoredEntry] = [:]
    private var dirtyNegatives: [NegativeKey: NegativeValue] = [:]
    private var writesSincePrune = 0

    convenience init(url: URL) {
        self.init(url: url, legacyDefaults: nil)
    }

    init(url: URL, legacyDefaults: UserDefaults?) {
        self.databaseURL = url
        let path = Self.sqlitePath(for: url)
        self.isInMemory = (path == ":memory:")

        if !isInMemory {
            let parentDir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let status = sqlite3_open_v2(path, &handle, flags, nil)
        if status == SQLITE_OK, let handle {
            self.db = handle
            configureDatabase(handle)
            createSchema(handle)
            if let legacyDefaults {
                migrateLegacyIfNeeded(from: legacyDefaults, nowMs: PersonalLmScorer.currentTimeMs())
            }
        } else {
            if let handle {
                sqlite3_close_v2(handle)
            }
            self.db = nil
        }
    }

    deinit {
        flush()
        dbLock.lock()
        if let handle = db {
            sqlite3_close_v2(handle)
            db = nil
        }
        dbLock.unlock()
    }

    // MARK: - Public Recording API

    func recordTransition(
        prevPrevWord: String? = nil,
        previousWord: String?,
        currentWord: String,
        bucket: ContextBucket = .default,
        nowMs: Int64 = PersonalLmScorer.currentTimeMs()
    ) {
        let cleaned = Self.normalizeToken(currentWord)
        guard Self.isLearnable(cleaned) else { return }

        let prev = previousWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }
        let prevPrev = prevPrevWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }

        dbLock.lock()
        defer { dbLock.unlock() }

        observeWord(cleaned, bucket: .default, nowMs: nowMs)
        if bucket != .default {
            observeWord(cleaned, bucket: bucket, nowMs: nowMs)
        }

        if let prev, prev != cleaned {
            observeNgram(table: "learned_bigrams", ctx: prev, nextWord: cleaned, bucket: .default, nowMs: nowMs)
            if bucket != .default {
                observeNgram(table: "learned_bigrams", ctx: prev, nextWord: cleaned, bucket: bucket, nowMs: nowMs)
            }
        }

        if let prevPrev, let prev {
            let triKey = "\(prevPrev) \(prev)"
            observeNgram(table: "learned_trigrams", ctx: triKey, nextWord: cleaned, bucket: .default, nowMs: nowMs)
            if bucket != .default {
                observeNgram(table: "learned_trigrams", ctx: triKey, nextWord: cleaned, bucket: bucket, nowMs: nowMs)
            }
        }
    }

    func recordMultiWord(
        prevPrevWord: String? = nil,
        previousWord: String? = nil,
        phrase: String,
        bucket: ContextBucket = .default,
        nowMs: Int64 = PersonalLmScorer.currentTimeMs()
    ) {
        let tokens = phrase
            .components(separatedBy: .whitespacesAndNewlines)
            .map(Self.normalizeToken)
            .filter(Self.isLearnable)
        guard !tokens.isEmpty else { return }

        var pp = prevPrevWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }
        var p = previousWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }

        dbLock.lock()
        defer { dbLock.unlock() }

        for token in tokens {
            observeWord(token, bucket: .default, nowMs: nowMs)
            if bucket != .default {
                observeWord(token, bucket: bucket, nowMs: nowMs)
            }
            if let currentPrev = p, currentPrev != token {
                observeNgram(table: "learned_bigrams", ctx: currentPrev, nextWord: token, bucket: .default, nowMs: nowMs)
                if bucket != .default {
                    observeNgram(table: "learned_bigrams", ctx: currentPrev, nextWord: token, bucket: bucket, nowMs: nowMs)
                }
            }
            if let currentPrevPrev = pp, let currentPrev = p {
                let triKey = "\(currentPrevPrev) \(currentPrev)"
                observeNgram(table: "learned_trigrams", ctx: triKey, nextWord: token, bucket: .default, nowMs: nowMs)
                if bucket != .default {
                    observeNgram(table: "learned_trigrams", ctx: triKey, nextWord: token, bucket: bucket, nowMs: nowMs)
                }
            }
            pp = p
            p = token
        }
    }

    func recordRevert(
        original: String,
        corrected: String,
        bucket: ContextBucket = .default,
        nowMs: Int64 = PersonalLmScorer.currentTimeMs()
    ) {
        _ = bucket
        let normOriginal = Self.normalizeText(original)
        let normCorrected = Self.normalizeText(corrected)
        guard !normOriginal.isEmpty, !normCorrected.isEmpty, normOriginal != normCorrected else { return }

        dbLock.lock()
        defer { dbLock.unlock() }

        let key = NegativeKey(typed: normOriginal, rejected: normCorrected)
        let currentCount = readNegativeCountLocked(key: key)
        bufferLock.lock()
        dirtyNegatives[key] = NegativeValue(count: currentCount + 1, lastUpdatedMs: nowMs)
        bufferLock.unlock()
    }

    // MARK: - Public Query API

    func isSuppressed(original: String, corrected: String) -> Bool {
        let normOriginal = Self.normalizeText(original)
        let normCorrected = Self.normalizeText(corrected)
        guard !normOriginal.isEmpty, !normCorrected.isEmpty else { return false }

        dbLock.lock()
        defer { dbLock.unlock() }

        let key = NegativeKey(typed: normOriginal, rejected: normCorrected)
        return PersonalLmScorer.isSuppressed(revertCount: readNegativeCountLocked(key: key))
    }

    /// Builds a decayed, context-boosted `AvixLearnedMemory` snapshot for the given bucket.
    /// Combined scores are scaled by `10` and rounded so 30-day decay and the `1.35x` active-bucket
    /// boost stay distinct inside `Int` counts while remaining below `WordSuggestionEngine`'s caps.
    func snapshotMemory(
        bucket: ContextBucket = .default,
        nowMs: Int64 = PersonalLmScorer.currentTimeMs()
    ) -> AvixLearnedMemory {
        dbLock.lock()
        defer { dbLock.unlock() }

        let wordEntries = loadWordsLocked()
        let bigramEntries = loadNgramsLocked(table: "learned_bigrams")
        let trigramEntries = loadNgramsLocked(table: "learned_trigrams")

        var snapshot = AvixLearnedMemory()

        for (word, byBucket) in wordEntries {
            let score = combinedScore(byBucket: byBucket, activeBucket: bucket, nowMs: nowMs)
            if let quantized = Self.quantizeScore(score) {
                snapshot.words[word] = quantized
            }
        }

        for (ctx, followers) in bigramEntries {
            var outFollowers: [String: Int] = [:]
            for (nextWord, byBucket) in followers {
                let score = combinedScore(byBucket: byBucket, activeBucket: bucket, nowMs: nowMs)
                if let quantized = Self.quantizeScore(score) {
                    outFollowers[nextWord] = quantized
                }
            }
            if !outFollowers.isEmpty {
                snapshot.bigrams[ctx] = outFollowers
            }
        }

        for (ctx, followers) in trigramEntries {
            var outFollowers: [String: Int] = [:]
            for (nextWord, byBucket) in followers {
                let score = combinedScore(byBucket: byBucket, activeBucket: bucket, nowMs: nowMs)
                if let quantized = Self.quantizeScore(score) {
                    outFollowers[nextWord] = quantized
                }
            }
            if !outFollowers.isEmpty {
                snapshot.trigrams[ctx] = outFollowers
            }
        }

        return snapshot
    }

    func wordCount() -> Int {
        dbLock.lock()
        defer { dbLock.unlock() }

        bufferLock.lock()
        let pendingWords = Set(dirtyWords.keys.map(\.word))
        bufferLock.unlock()

        guard let handle = db else {
            return pendingWords.count
        }

        if pendingWords.isEmpty {
            return Int(querySingleInt64(handle, sql: "SELECT COUNT(DISTINCT word) FROM learned_words"))
        }

        var distinctWords = pendingWords
        let sql = "SELECT DISTINCT word FROM learned_words"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    distinctWords.insert(String(cString: cStr))
                }
            }
        }
        return distinctWords.count
    }

    // MARK: - Maintenance & Lifecycle API

    func flush(nowMs: Int64 = PersonalLmScorer.currentTimeMs()) {
        dbLock.lock()
        defer { dbLock.unlock() }

        guard let handle = db else { return }

        let wordsBatch: [WordKey: ScoredEntry]
        let bigramsBatch: [NgramKey: ScoredEntry]
        let trigramsBatch: [NgramKey: ScoredEntry]
        let negativesBatch: [NegativeKey: NegativeValue]

        bufferLock.lock()
        if dirtyWords.isEmpty && dirtyBigrams.isEmpty && dirtyTrigrams.isEmpty && dirtyNegatives.isEmpty {
            bufferLock.unlock()
            return
        }
        wordsBatch = dirtyWords
        bigramsBatch = dirtyBigrams
        trigramsBatch = dirtyTrigrams
        negativesBatch = dirtyNegatives
        dirtyWords.removeAll(keepingCapacity: true)
        dirtyBigrams.removeAll(keepingCapacity: true)
        dirtyTrigrams.removeAll(keepingCapacity: true)
        dirtyNegatives.removeAll(keepingCapacity: true)
        bufferLock.unlock()

        var succeeded = false
        if beginTransaction(handle) {
            succeeded = flushWords(handle, batch: wordsBatch)
                && flushNgrams(handle, table: "learned_bigrams", batch: bigramsBatch)
                && flushNgrams(handle, table: "learned_trigrams", batch: trigramsBatch)
                && flushNegatives(handle, batch: negativesBatch)

            if succeeded {
                succeeded = commitTransaction(handle)
            } else {
                rollbackTransaction(handle)
            }
        }

        if !succeeded {
            bufferLock.lock()
            for (key, value) in wordsBatch where dirtyWords[key] == nil {
                dirtyWords[key] = value
            }
            for (key, value) in bigramsBatch where dirtyBigrams[key] == nil {
                dirtyBigrams[key] = value
            }
            for (key, value) in trigramsBatch where dirtyTrigrams[key] == nil {
                dirtyTrigrams[key] = value
            }
            for (key, value) in negativesBatch where dirtyNegatives[key] == nil {
                dirtyNegatives[key] = value
            }
            bufferLock.unlock()
            return
        }

        let flushedCount = wordsBatch.count + bigramsBatch.count + trigramsBatch.count
        let shouldPrune: Bool
        bufferLock.lock()
        writesSincePrune += flushedCount
        if writesSincePrune >= Self.pruneWriteInterval {
            writesSincePrune = 0
            shouldPrune = true
        } else {
            shouldPrune = false
        }
        bufferLock.unlock()

        if shouldPrune {
            pruneLocked(
                handle,
                maxWords: Self.defaultMaxWords,
                maxBigramKeys: Self.defaultMaxBigramKeys,
                maxTrigramKeys: Self.defaultMaxTrigramKeys,
                nowMs: nowMs
            )
        }
    }

    func prune(
        maxWords: Int = defaultMaxWords,
        maxBigramKeys: Int = defaultMaxBigramKeys,
        maxTrigramKeys: Int = defaultMaxTrigramKeys,
        nowMs: Int64 = PersonalLmScorer.currentTimeMs()
    ) {
        dbLock.lock()
        defer { dbLock.unlock() }
        guard let handle = db else { return }
        pruneLocked(
            handle,
            maxWords: maxWords,
            maxBigramKeys: maxBigramKeys,
            maxTrigramKeys: maxTrigramKeys,
            nowMs: nowMs
        )
    }

    func clearAll() {
        dbLock.lock()
        defer { dbLock.unlock() }

        bufferLock.lock()
        dirtyWords.removeAll(keepingCapacity: false)
        dirtyBigrams.removeAll(keepingCapacity: false)
        dirtyTrigrams.removeAll(keepingCapacity: false)
        dirtyNegatives.removeAll(keepingCapacity: false)
        writesSincePrune = 0
        bufferLock.unlock()

        guard let handle = db else { return }
        guard beginTransaction(handle) else { return }
        let ok = execute(handle, sql: "DELETE FROM learned_words")
            && execute(handle, sql: "DELETE FROM learned_bigrams")
            && execute(handle, sql: "DELETE FROM learned_trigrams")
            && execute(handle, sql: "DELETE FROM negative_feedback")
        if ok {
            _ = commitTransaction(handle)
        } else {
            rollbackTransaction(handle)
        }
    }

    func migrateLegacyIfNeeded(
        from defaults: UserDefaults? = SharedConstants.sharedDefaults,
        nowMs: Int64 = PersonalLmScorer.currentTimeMs()
    ) {
        guard let defaults else { return }

        dbLock.lock()
        defer { dbLock.unlock() }

        guard let handle = db else { return }
        if isLegacyImportedLocked(handle) {
            return
        }

        let legacy = AvixLearnedMemory.load(from: defaults)
        let defaultBucket = ContextBucket.default.rawValue

        guard beginTransaction(handle) else { return }
        var ok = true

        if !legacy.words.isEmpty {
            let sql = "INSERT OR IGNORE INTO learned_words (word, bucket, score, last_updated) VALUES (?, ?, ?, ?)"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                for (word, count) in legacy.words where !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && count > 0 {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, word, -1, Self.sqliteTransient)
                    sqlite3_bind_text(stmt, 2, defaultBucket, -1, Self.sqliteTransient)
                    sqlite3_bind_double(stmt, 3, Double(count))
                    sqlite3_bind_int64(stmt, 4, nowMs)
                    if sqlite3_step(stmt) != SQLITE_DONE {
                        ok = false
                        break
                    }
                }
            } else {
                ok = false
            }
        }

        if ok && !legacy.bigrams.isEmpty {
            ok = importLegacyNgrams(handle, table: "learned_bigrams", map: legacy.bigrams, bucket: defaultBucket, nowMs: nowMs)
        }

        if ok && !legacy.trigrams.isEmpty {
            ok = importLegacyNgrams(handle, table: "learned_trigrams", map: legacy.trigrams, bucket: defaultBucket, nowMs: nowMs)
        }

        if ok {
            let metaSQL = "INSERT OR REPLACE INTO meta (k, v) VALUES (?, ?)"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, metaSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, Self.metaLegacyImported, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, "1", -1, Self.sqliteTransient)
                if sqlite3_step(stmt) != SQLITE_DONE {
                    ok = false
                }
            } else {
                ok = false
            }
        }

        if ok {
            _ = commitTransaction(handle)
        } else {
            rollbackTransaction(handle)
        }
    }

    // MARK: - Private Setup & Schema

    private func configureDatabase(_ handle: OpaquePointer) {
        _ = execute(handle, sql: "PRAGMA busy_timeout = 3000;")
        if !isInMemory {
            _ = execute(handle, sql: "PRAGMA journal_mode = WAL;")
            _ = execute(handle, sql: "PRAGMA synchronous = NORMAL;")
        }
    }

    private func createSchema(_ handle: OpaquePointer) {
        let statements = [
            """
            CREATE TABLE IF NOT EXISTS learned_words (
                word TEXT NOT NULL,
                bucket TEXT NOT NULL,
                score REAL NOT NULL,
                last_updated INTEGER NOT NULL,
                PRIMARY KEY(word, bucket)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS learned_bigrams (
                ctx TEXT NOT NULL,
                next_word TEXT NOT NULL,
                bucket TEXT NOT NULL,
                score REAL NOT NULL,
                last_updated INTEGER NOT NULL,
                PRIMARY KEY(ctx, next_word, bucket)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS learned_trigrams (
                ctx TEXT NOT NULL,
                next_word TEXT NOT NULL,
                bucket TEXT NOT NULL,
                score REAL NOT NULL,
                last_updated INTEGER NOT NULL,
                PRIMARY KEY(ctx, next_word, bucket)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS negative_feedback (
                typed TEXT NOT NULL,
                rejected TEXT NOT NULL,
                count INTEGER NOT NULL,
                last_updated INTEGER NOT NULL,
                PRIMARY KEY(typed, rejected)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS meta (
                k TEXT PRIMARY KEY,
                v TEXT NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS idx_learned_words_bucket ON learned_words(bucket)",
            "CREATE INDEX IF NOT EXISTS idx_learned_bigrams_ctx ON learned_bigrams(ctx, bucket)",
            "CREATE INDEX IF NOT EXISTS idx_learned_trigrams_ctx ON learned_trigrams(ctx, bucket)",
            "CREATE INDEX IF NOT EXISTS idx_negative_feedback_typed ON negative_feedback(typed)"
        ]
        for sql in statements {
            _ = execute(handle, sql: sql)
        }
    }

    // MARK: - Private Observation Helpers (caller holds dbLock)

    private func observeWord(_ word: String, bucket: ContextBucket, nowMs: Int64) {
        let key = WordKey(word: word, bucket: bucket)
        let existing = readWordEntryLocked(key: key)
        let updatedScore = PersonalLmScorer.applyObservation(
            oldScore: existing?.score ?? 0.0,
            lastUpdatedMs: existing?.lastUpdatedMs ?? nowMs,
            nowMs: nowMs,
            delta: 1.0
        )
        bufferLock.lock()
        dirtyWords[key] = ScoredEntry(score: updatedScore, lastUpdatedMs: nowMs)
        bufferLock.unlock()
    }

    private func observeNgram(table: String, ctx: String, nextWord: String, bucket: ContextBucket, nowMs: Int64) {
        let key = NgramKey(ctx: ctx, nextWord: nextWord, bucket: bucket)
        let existing = readNgramEntryLocked(table: table, key: key)
        let updatedScore = PersonalLmScorer.applyObservation(
            oldScore: existing?.score ?? 0.0,
            lastUpdatedMs: existing?.lastUpdatedMs ?? nowMs,
            nowMs: nowMs,
            delta: 1.0
        )
        bufferLock.lock()
        if table == "learned_bigrams" {
            dirtyBigrams[key] = ScoredEntry(score: updatedScore, lastUpdatedMs: nowMs)
        } else {
            dirtyTrigrams[key] = ScoredEntry(score: updatedScore, lastUpdatedMs: nowMs)
        }
        bufferLock.unlock()
    }

    private func readWordEntryLocked(key: WordKey) -> ScoredEntry? {
        bufferLock.lock()
        if let pending = dirtyWords[key] {
            bufferLock.unlock()
            return pending
        }
        bufferLock.unlock()

        guard let handle = db else { return nil }
        let sql = "SELECT score, last_updated FROM learned_words WHERE word = ? AND bucket = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, key.word, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 2, key.bucket.rawValue, -1, Self.sqliteTransient)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return ScoredEntry(score: sqlite3_column_double(stmt, 0), lastUpdatedMs: sqlite3_column_int64(stmt, 1))
        }
        return nil
    }

    private func readNgramEntryLocked(table: String, key: NgramKey) -> ScoredEntry? {
        bufferLock.lock()
        let pending = (table == "learned_bigrams") ? dirtyBigrams[key] : dirtyTrigrams[key]
        bufferLock.unlock()
        if let pending {
            return pending
        }

        guard let handle = db else { return nil }
        let sql = "SELECT score, last_updated FROM \(table) WHERE ctx = ? AND next_word = ? AND bucket = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, key.ctx, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 2, key.nextWord, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 3, key.bucket.rawValue, -1, Self.sqliteTransient)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return ScoredEntry(score: sqlite3_column_double(stmt, 0), lastUpdatedMs: sqlite3_column_int64(stmt, 1))
        }
        return nil
    }

    private func readNegativeCountLocked(key: NegativeKey) -> Int {
        bufferLock.lock()
        if let pending = dirtyNegatives[key] {
            bufferLock.unlock()
            return pending.count
        }
        bufferLock.unlock()

        guard let handle = db else { return 0 }
        let sql = "SELECT count FROM negative_feedback WHERE typed = ? AND rejected = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, key.typed, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 2, key.rejected, -1, Self.sqliteTransient)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    // MARK: - Private Read Helpers (caller holds dbLock)

    private func loadWordsLocked() -> [String: [ContextBucket: ScoredEntry]] {
        var result: [String: [ContextBucket: ScoredEntry]] = [:]
        if let handle = db {
            let sql = "SELECT word, bucket, score, last_updated FROM learned_words"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let wordCStr = sqlite3_column_text(stmt, 0),
                          let bucketCStr = sqlite3_column_text(stmt, 1) else { continue }
                    let word = String(cString: wordCStr)
                    let bucket = ContextBucket.parse(String(cString: bucketCStr))
                    let entry = ScoredEntry(score: sqlite3_column_double(stmt, 2), lastUpdatedMs: sqlite3_column_int64(stmt, 3))
                    result[word, default: [:]][bucket] = entry
                }
            }
        }
        bufferLock.lock()
        for (key, entry) in dirtyWords {
            result[key.word, default: [:]][key.bucket] = entry
        }
        bufferLock.unlock()
        return result
    }

    private func loadNgramsLocked(table: String) -> [String: [String: [ContextBucket: ScoredEntry]]] {
        var result: [String: [String: [ContextBucket: ScoredEntry]]] = [:]
        if let handle = db {
            let sql = "SELECT ctx, next_word, bucket, score, last_updated FROM \(table)"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let ctxCStr = sqlite3_column_text(stmt, 0),
                          let nextCStr = sqlite3_column_text(stmt, 1),
                          let bucketCStr = sqlite3_column_text(stmt, 2) else { continue }
                    let ctx = String(cString: ctxCStr)
                    let nextWord = String(cString: nextCStr)
                    let bucket = ContextBucket.parse(String(cString: bucketCStr))
                    let entry = ScoredEntry(score: sqlite3_column_double(stmt, 3), lastUpdatedMs: sqlite3_column_int64(stmt, 4))
                    result[ctx, default: [:]][nextWord, default: [:]][bucket] = entry
                }
            }
        }
        bufferLock.lock()
        let pending = (table == "learned_bigrams") ? dirtyBigrams : dirtyTrigrams
        for (key, entry) in pending {
            result[key.ctx, default: [:]][key.nextWord, default: [:]][key.bucket] = entry
        }
        bufferLock.unlock()
        return result
    }

    private func isLegacyImportedLocked(_ handle: OpaquePointer) -> Bool {
        let sql = "SELECT v FROM meta WHERE k = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, Self.metaLegacyImported, -1, Self.sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW, let valCStr = sqlite3_column_text(stmt, 0) else {
            return false
        }
        return String(cString: valCStr) == "1"
    }

    private func combinedScore(
        byBucket: [ContextBucket: ScoredEntry],
        activeBucket: ContextBucket,
        nowMs: Int64
    ) -> Double {
        let defaultEntry = byBucket[.default]
        let bucketEntry = (activeBucket == .default) ? nil : byBucket[activeBucket]
        return PersonalLmScorer.combinedContextScore(
            defaultScore: defaultEntry?.score ?? 0.0,
            defaultUpdatedMs: defaultEntry?.lastUpdatedMs ?? nowMs,
            bucketScore: bucketEntry?.score ?? 0.0,
            bucketUpdatedMs: bucketEntry?.lastUpdatedMs ?? nowMs,
            activeBucket: activeBucket,
            nowMs: nowMs
        )
    }

    // MARK: - Private Write & Prune Helpers (caller holds dbLock)

    private func flushWords(_ handle: OpaquePointer, batch: [WordKey: ScoredEntry]) -> Bool {
        guard !batch.isEmpty else { return true }
        let sql = "INSERT OR REPLACE INTO learned_words (word, bucket, score, last_updated) VALUES (?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }

        for (key, value) in batch {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            sqlite3_bind_text(stmt, 1, key.word, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, key.bucket.rawValue, -1, Self.sqliteTransient)
            sqlite3_bind_double(stmt, 3, value.score)
            sqlite3_bind_int64(stmt, 4, value.lastUpdatedMs)
            if sqlite3_step(stmt) != SQLITE_DONE {
                return false
            }
        }
        return true
    }

    private func flushNgrams(_ handle: OpaquePointer, table: String, batch: [NgramKey: ScoredEntry]) -> Bool {
        guard !batch.isEmpty else { return true }
        let sql = "INSERT OR REPLACE INTO \(table) (ctx, next_word, bucket, score, last_updated) VALUES (?, ?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }

        for (key, value) in batch {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            sqlite3_bind_text(stmt, 1, key.ctx, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, key.nextWord, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 3, key.bucket.rawValue, -1, Self.sqliteTransient)
            sqlite3_bind_double(stmt, 4, value.score)
            sqlite3_bind_int64(stmt, 5, value.lastUpdatedMs)
            if sqlite3_step(stmt) != SQLITE_DONE {
                return false
            }
        }
        return true
    }

    private func flushNegatives(_ handle: OpaquePointer, batch: [NegativeKey: NegativeValue]) -> Bool {
        guard !batch.isEmpty else { return true }
        let sql = "INSERT OR REPLACE INTO negative_feedback (typed, rejected, count, last_updated) VALUES (?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }

        for (key, value) in batch {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            sqlite3_bind_text(stmt, 1, key.typed, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, key.rejected, -1, Self.sqliteTransient)
            sqlite3_bind_int64(stmt, 3, Int64(value.count))
            sqlite3_bind_int64(stmt, 4, value.lastUpdatedMs)
            if sqlite3_step(stmt) != SQLITE_DONE {
                return false
            }
        }
        return true
    }

    private func importLegacyNgrams(
        _ handle: OpaquePointer,
        table: String,
        map: [String: [String: Int]],
        bucket: String,
        nowMs: Int64
    ) -> Bool {
        let sql = "INSERT OR IGNORE INTO \(table) (ctx, next_word, bucket, score, last_updated) VALUES (?, ?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }

        for (ctx, nextMap) in map where !ctx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for (nextWord, count) in nextMap where !nextWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && count > 0 {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_text(stmt, 1, ctx, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, nextWord, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, bucket, -1, Self.sqliteTransient)
                sqlite3_bind_double(stmt, 4, Double(count))
                sqlite3_bind_int64(stmt, 5, nowMs)
                if sqlite3_step(stmt) != SQLITE_DONE {
                    return false
                }
            }
        }
        return true
    }

    private func pruneLocked(
        _ handle: OpaquePointer,
        maxWords: Int,
        maxBigramKeys: Int,
        maxTrigramKeys: Int,
        nowMs: Int64
    ) {
        let wordCap = max(0, maxWords)
        let bigramCap = max(0, maxBigramKeys)
        let trigramCap = max(0, maxTrigramKeys)

        guard beginTransaction(handle) else { return }
        let ok = pruneWords(handle, maxWords: wordCap, nowMs: nowMs)
            && pruneNgramKeys(handle, table: "learned_bigrams", maxKeys: bigramCap, nowMs: nowMs)
            && pruneNgramKeys(handle, table: "learned_trigrams", maxKeys: trigramCap, nowMs: nowMs)
        if ok {
            _ = commitTransaction(handle)
        } else {
            rollbackTransaction(handle)
        }
    }

    private func pruneWords(_ handle: OpaquePointer, maxWords: Int, nowMs: Int64) -> Bool {
        let count = Int(querySingleInt64(handle, sql: "SELECT COUNT(*) FROM learned_words"))
        guard count > maxWords else { return true }

        var entries: [(word: String, bucket: String, decayed: Double)] = []
        entries.reserveCapacity(count)

        let selectSQL = "SELECT word, bucket, score, last_updated FROM learned_words"
        var selectStmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, selectSQL, -1, &selectStmt, nil) == SQLITE_OK, let selectStmt else {
            return false
        }
        defer { sqlite3_finalize(selectStmt) }

        while sqlite3_step(selectStmt) == SQLITE_ROW {
            guard let wordCStr = sqlite3_column_text(selectStmt, 0),
                  let bucketCStr = sqlite3_column_text(selectStmt, 1) else { continue }
            let word = String(cString: wordCStr)
            let bucket = String(cString: bucketCStr)
            let decayed = PersonalLmScorer.decayedScore(
                score: sqlite3_column_double(selectStmt, 2),
                lastUpdatedMs: sqlite3_column_int64(selectStmt, 3),
                nowMs: nowMs
            )
            entries.append((word, bucket, decayed))
        }

        let removeCount = entries.count - maxWords
        guard removeCount > 0 else { return true }

        entries.sort { $0.decayed < $1.decayed }

        let deleteSQL = "DELETE FROM learned_words WHERE word = ? AND bucket = ?"
        var deleteStmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, deleteSQL, -1, &deleteStmt, nil) == SQLITE_OK, let deleteStmt else {
            return false
        }
        defer { sqlite3_finalize(deleteStmt) }

        for i in 0..<removeCount {
            sqlite3_reset(deleteStmt)
            sqlite3_clear_bindings(deleteStmt)
            sqlite3_bind_text(deleteStmt, 1, entries[i].word, -1, Self.sqliteTransient)
            sqlite3_bind_text(deleteStmt, 2, entries[i].bucket, -1, Self.sqliteTransient)
            if sqlite3_step(deleteStmt) != SQLITE_DONE {
                return false
            }
        }
        return true
    }

    private func pruneNgramKeys(_ handle: OpaquePointer, table: String, maxKeys: Int, nowMs: Int64) -> Bool {
        let distinctCount = Int(querySingleInt64(handle, sql: "SELECT COUNT(DISTINCT ctx) FROM \(table)"))
        guard distinctCount > maxKeys else { return true }

        var ctxScores: [String: Double] = [:]
        ctxScores.reserveCapacity(distinctCount)

        let selectSQL = "SELECT ctx, score, last_updated FROM \(table)"
        var selectStmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, selectSQL, -1, &selectStmt, nil) == SQLITE_OK, let selectStmt else {
            return false
        }
        defer { sqlite3_finalize(selectStmt) }

        while sqlite3_step(selectStmt) == SQLITE_ROW {
            guard let ctxCStr = sqlite3_column_text(selectStmt, 0) else { continue }
            let ctx = String(cString: ctxCStr)
            let decayed = PersonalLmScorer.decayedScore(
                score: sqlite3_column_double(selectStmt, 1),
                lastUpdatedMs: sqlite3_column_int64(selectStmt, 2),
                nowMs: nowMs
            )
            ctxScores[ctx, default: 0.0] += decayed
        }

        let removeCount = ctxScores.count - maxKeys
        guard removeCount > 0 else { return true }

        let toRemove = ctxScores.sorted { $0.value < $1.value }.prefix(removeCount)

        let deleteSQL = "DELETE FROM \(table) WHERE ctx = ?"
        var deleteStmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, deleteSQL, -1, &deleteStmt, nil) == SQLITE_OK, let deleteStmt else {
            return false
        }
        defer { sqlite3_finalize(deleteStmt) }

        for entry in toRemove {
            sqlite3_reset(deleteStmt)
            sqlite3_clear_bindings(deleteStmt)
            sqlite3_bind_text(deleteStmt, 1, entry.key, -1, Self.sqliteTransient)
            if sqlite3_step(deleteStmt) != SQLITE_DONE {
                return false
            }
        }
        return true
    }

    // MARK: - Private SQLite Primitives

    private func beginTransaction(_ handle: OpaquePointer) -> Bool {
        execute(handle, sql: "BEGIN IMMEDIATE TRANSACTION")
    }

    private func commitTransaction(_ handle: OpaquePointer) -> Bool {
        execute(handle, sql: "COMMIT")
    }

    private func rollbackTransaction(_ handle: OpaquePointer) {
        _ = execute(handle, sql: "ROLLBACK")
    }

    private func execute(_ handle: OpaquePointer, sql: String) -> Bool {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if let errorMessage {
            sqlite3_free(errorMessage)
        }
        return status == SQLITE_OK
    }

    private func querySingleInt64(_ handle: OpaquePointer, sql: String) -> Int64 {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int64(stmt, 0) : 0
    }

    // MARK: - Token Normalization

    private static func isLearnable(_ token: String) -> Bool {
        (token.count >= 2 && token.count <= 32) || singleCharLearnable.contains(token)
    }

    private static func normalizeToken(_ raw: String) -> String {
        normalizeText(raw.trimmingCharacters(in: tokenTrimChars))
    }

    private static func normalizeText(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "ة", with: "ه")
    }

    private static func quantizeScore(_ score: Double) -> Int? {
        guard score >= snapshotMinCombinedScore, !score.isNaN, score.isFinite else { return nil }
        return max(1, Int((score * snapshotScaleFactor).rounded()))
    }
}
