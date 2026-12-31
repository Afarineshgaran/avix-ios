import Foundation

struct SuggestionResult: Equatable {
    var suggestions: [String] = []
    var autoCorrectTarget: String? = nil
}

/// Lightweight 100% offline suggestion, auto-correction, and 3-layer next-word engine
/// powered by binary flat prefix tries (`AVIXLEX1`), quantized n-gram seeds (`AVIXNGM1`),
/// spatial key-proximity weighted fuzzy search, and Persian morphology-aware ZWNJ fallbacks.
final class WordSuggestionEngine {
    private let faTrie: CompactTrieLexicon
    private let enTrie: CompactTrieLexicon
    private let ngramModel: CompactNgramModel

    private static let persianZwnjPrefixes = ["نمی", "می"]
    private static let persianZwnjSuffixes = ["هایی", "ترین", "های", "ها", "تر"]

    init(
        faTrie: CompactTrieLexicon,
        enTrie: CompactTrieLexicon,
        ngramModel: CompactNgramModel
    ) {
        self.faTrie = faTrie
        self.enTrie = enTrie
        self.ngramModel = ngramModel
    }

    convenience init(
        faWords: [String],
        enWords: [String],
        nextWordSeeds: [String: [String]] = [:]
    ) {
        self.init(
            faTrie: .fromWords(faWords),
            enTrie: .fromWords(enWords),
            ngramModel: .fromSeedMap(nextWordSeeds)
        )
    }

    static func fromBundle(_ bundle: Bundle = .main) -> WordSuggestionEngine {
        func readLines(resource: String) -> [String] {
            let url = bundle.url(forResource: resource, withExtension: "txt")
                ?? bundle.url(forResource: resource, withExtension: "txt", subdirectory: "Dict")
            guard let url, let content = try? String(contentsOf: url, encoding: .utf8) else {
                return []
            }
            return content.components(separatedBy: .newlines)
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        let faTrie = CompactTrieLexicon.fromBundle(bundle, resource: "fa_lexicon")
            ?? CompactTrieLexicon.fromWords(readLines(resource: "fa_words"))
        let enTrie = CompactTrieLexicon.fromBundle(bundle, resource: "en_lexicon")
            ?? CompactTrieLexicon.fromWords(readLines(resource: "en_words"))

        let ngramModel: CompactNgramModel
        if let binary = CompactNgramModel.fromBundle(bundle, resource: "ngram_base") {
            ngramModel = binary
        } else {
            var seeds: [String: [String]] = [:]
            for raw in readLines(resource: "next_words") {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix("#") { continue }
                guard let sep = line.firstIndex(of: "|") else { continue }
                let key = String(line[..<sep]).trimmingCharacters(in: .whitespaces)
                let values = String(line[line.index(after: sep)...])
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if !key.isEmpty && !values.isEmpty {
                    seeds[key] = values
                }
            }
            ngramModel = .fromSeedMap(seeds)
        }

        return WordSuggestionEngine(faTrie: faTrie, enTrie: enTrie, ngramModel: ngramModel)
    }

    func suggest(
        rawWord: String,
        language: KeyboardLanguage,
        customReplacements: [String: String] = [:],
        learnedWords: [String: Int] = [:],
        limit: Int = 3,
        isSuppressed: ((_ typed: String, _ candidate: String) -> Bool)? = nil
    ) -> SuggestionResult {
        let word = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return SuggestionResult() }
        switch language {
        case .persian:
            return suggestPersian(
                word: word,
                customReplacements: customReplacements,
                learnedWords: learnedWords,
                limit: limit,
                isSuppressed: isSuppressed
            )
        case .english:
            return suggestEnglish(
                word: word,
                customReplacements: customReplacements,
                learnedWords: learnedWords,
                limit: limit,
                isSuppressed: isSuppressed
            )
        }
    }

    private func suggestPersian(
        word: String,
        customReplacements: [String: String],
        learnedWords: [String: Int],
        limit: Int,
        isSuppressed: ((String, String) -> Bool)?
    ) -> SuggestionResult {
        let normalized = Self.normalizeFa(word)
        var candidates: [String] = []
        var candidateSet = Set<String>()
        func addCandidate(_ value: String) {
            if candidateSet.insert(value).inserted {
                candidates.append(value)
            }
        }
        var autoCorrect: String?

        func allowAutoCorrect(_ candidate: String) -> Bool {
            candidate != word && !(isSuppressed?(word, candidate) ?? false)
        }

        // 1. Custom dictionary exact match
        if let customHit = customReplacements[word] ?? customReplacements[normalized],
           !customHit.isEmpty, allowAutoCorrect(customHit) {
            autoCorrect = customHit
            addCandidate(customHit)
        }

        // 2. Built-in high-precision Persian ZWNJ / tanwin fixes
        if autoCorrect == nil, let builtInHit = Self.faAutoFixes[normalized], allowAutoCorrect(builtInHit) {
            autoCorrect = builtInHit
            addCandidate(builtInHit)
        }

        // 3. Morphology-aware Persian ZWNJ stem fallback (می/نمی + ها/های/هایی/تر/ترین)
        if autoCorrect == nil, let morphHit = findPersianZwnjMorphologyFix(normalized), allowAutoCorrect(morphHit) {
            autoCorrect = morphHit
            addCandidate(morphHit)
        }

        // 4. Prefix matches (learned words boosted + binary flat trie)
        var prefixPool: [(String, Double)] = []
        for (lw, count) in learnedWords where lw.hasPrefix(normalized) && lw != word && Self.isPersianWord(lw) {
            prefixPool.append((lw, 1000.0 + Double(count) * 120.0 - Double(lw.count) * 2.0))
        }
        for hit in faTrie.prefixMatches(prefix: normalized, limit: limit + 6) where hit.word != word {
            prefixPool.append((hit.word, 500.0 - Double(hit.rank) * 0.45 - Double(hit.word.count) * 1.5))
        }
        for (item, _) in prefixPool.sorted(by: { $0.1 > $1.1 }) {
            if candidates.count >= limit + 2 { break }
            addCandidate(item)
        }

        // 5. Spatial key-proximity weighted fuzzy search for unknown words (>= 3 chars)
        let isKnownExact = faTrie.contains(normalized)
            || learnedWords[normalized] != nil
            || customReplacements.values.contains(normalized)
        if !isKnownExact && normalized.count >= 3 {
            let fuzzyHits = faTrie.fuzzySearch(
                target: normalized,
                maxCost: 1.0,
                substitutionCost: { SpatialKeyProximity.substitutionCostUTF16($0, $1, language: .persian) },
                limit: 5
            )
            if let best = fuzzyHits.first(where: { allowAutoCorrect($0.word) }) {
                if autoCorrect == nil { autoCorrect = best.word }
                candidates.removeAll { $0 == best.word }
                candidates.insert(best.word, at: 0)
            }
        }

        return SuggestionResult(suggestions: Array(candidates.prefix(limit)), autoCorrectTarget: autoCorrect)
    }

    private func suggestEnglish(
        word: String,
        customReplacements: [String: String],
        learnedWords: [String: Int],
        limit: Int,
        isSuppressed: ((String, String) -> Bool)?
    ) -> SuggestionResult {
        let lower = word.lowercased()
        let chars = Array(word)
        let isCapitalized = chars.count > 1 && chars[0].isUppercase && chars[1].isLowercase
        let isAllCaps = chars.count > 1 && chars.allSatisfy { $0.isUppercase || !$0.isLetter }

        func matchCase(_ candidate: String) -> String {
            if isAllCaps && !candidate.contains("'") { return candidate.uppercased() }
            if isCapitalized, let first = candidate.first, first.isLowercase {
                return first.uppercased() + candidate.dropFirst()
            }
            return candidate
        }

        func allowAutoCorrect(_ candidate: String) -> Bool {
            candidate != word && !(isSuppressed?(word, candidate) ?? false)
        }

        var candidates: [String] = []
        var candidateSet = Set<String>()
        func addCandidate(_ value: String) {
            if candidateSet.insert(value).inserted {
                candidates.append(value)
            }
        }
        var autoCorrect: String?

        // 1. Custom dictionary exact match
        if let customHit = customReplacements[word] ?? customReplacements[lower],
           !customHit.isEmpty, allowAutoCorrect(customHit) {
            autoCorrect = customHit
            addCandidate(customHit)
        }

        // 2. Built-in high-precision English fixes
        if autoCorrect == nil, let builtInHit = Self.enAutoFixes[lower] {
            let cased = (builtInHit == "I" || builtInHit.hasPrefix("I'")) ? builtInHit : matchCase(builtInHit)
            if allowAutoCorrect(cased) {
                autoCorrect = cased
                addCandidate(cased)
            }
        }

        // 3. Prefix matches (learned words + binary flat trie)
        var prefixPool: [(String, Double)] = []
        for (lw, count) in learnedWords where lw.lowercased().hasPrefix(lower) && lw != word && Self.isEnglishWord(lw) {
            prefixPool.append((matchCase(lw), 1000.0 + Double(count) * 120.0 - Double(lw.count) * 2.0))
        }
        for hit in enTrie.prefixMatches(prefix: lower, limit: limit + 6) where hit.word.lowercased() != lower {
            prefixPool.append((matchCase(hit.word), 500.0 - Double(hit.rank) * 0.45 - Double(hit.word.count) * 1.5))
        }
        for (item, _) in prefixPool.sorted(by: { $0.1 > $1.1 }) {
            if candidates.count >= limit + 2 { break }
            addCandidate(item)
        }

        // 4. Spatial key-proximity weighted fuzzy search for unknown words (>= 3 chars)
        let isKnownExact = enTrie.contains(lower)
            || learnedWords.keys.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
        if !isKnownExact && lower.count >= 3 {
            let fuzzyHits = enTrie.fuzzySearch(
                target: lower,
                maxCost: 1.0,
                substitutionCost: { SpatialKeyProximity.substitutionCostUTF16($0, $1, language: .english) },
                limit: 5
            )
            if let best = fuzzyHits.first(where: { allowAutoCorrect(matchCase($0.word)) }) {
                let cased = matchCase(best.word)
                if autoCorrect == nil { autoCorrect = cased }
                candidates.removeAll { $0 == cased }
                candidates.insert(cased, at: 0)
            }
        }

        return SuggestionResult(suggestions: Array(candidates.prefix(limit)), autoCorrectTarget: autoCorrect)
    }

    /// Detects unspaced Persian ZWNJ prefix/suffix forms (e.g. `میخورم` -> `می‌خورم`, `کتابها` -> `کتاب‌ها`, `سریعتر` -> `سریع‌تر`)
    /// when the stem exists in the Persian lexicon trie (or is a plausible Persian stem >= 2 chars).
    func findPersianZwnjMorphologyFix(_ normalized: String) -> String? {
        guard !normalized.contains("\u{200C}"), !faTrie.contains(normalized) else { return nil }

        for prefix in Self.persianZwnjPrefixes where normalized.hasPrefix(prefix) && normalized.count >= prefix.count + 2 {
            let stem = String(normalized.dropFirst(prefix.count))
            if faTrie.contains(stem) {
                return "\(prefix)\u{200C}\(stem)"
            }
        }

        for suffix in Self.persianZwnjSuffixes where normalized.hasSuffix(suffix) && normalized.count >= suffix.count + 2 {
            let stem = String(normalized.dropLast(suffix.count))
            if faTrie.contains(stem) {
                return "\(stem)\u{200C}\(suffix)"
            }
        }

        return nil
    }

    /// 3-layer Samsung/Gboard-style next-word and short-phrase predictor:
    /// 1. Personal Trigrams ("prevPrev prev" -> w3, plus chained "w3 w4" phrase)
    /// 2. Personal Bigrams ("prev" -> w2, plus chained phrase)
    /// 3. Quantized binary n-gram seed continuations (`AVIXNGM1`)
    func suggestNextWord(
        prevPrevWord: String?,
        previousWord: String,
        language: KeyboardLanguage,
        learnedBigrams: [String: [String: Int]],
        learnedTrigrams: [String: [String: Int]] = [:],
        limit: Int = 3
    ) -> [String] {
        let prevKey = language == .persian
            ? Self.normalizeFa(previousWord.trimmingCharacters(in: .whitespaces))
            : previousWord.trimmingCharacters(in: .whitespaces)
        guard !prevKey.isEmpty else { return [] }

        let prevPrevKey = prevPrevWord?.trimmingCharacters(in: .whitespaces).nonEmpty.map {
            language == .persian ? Self.normalizeFa($0) : $0
        }

        var scored: [String: Double] = [:]
        func addScore(_ candidate: String, _ score: Double) {
            let cleaned = candidate.trimmingCharacters(in: .whitespaces)
            guard !cleaned.isEmpty else { return }
            let scriptMatch = language == .persian ? Self.isPersianWord(cleaned) : Self.isEnglishWord(cleaned)
            guard scriptMatch else { return }
            if let existing = scored[cleaned], existing >= score { return }
            scored[cleaned] = score
        }

        func lookupFollowers(_ map: [String: [String: Int]], key: String) -> [String: Int]? {
            if let hit = map[key] { return hit }
            if language == .english {
                return map.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
            }
            return nil
        }

        // Layer 1: Personal Trigrams
        if let prevPrevKey {
            let triKey = "\(prevPrevKey) \(prevKey)"
            if let followers = lookupFollowers(learnedTrigrams, key: triKey) {
                for (w3, count) in followers.sorted(by: { $0.value > $1.value }) {
                    let base = 3000.0 + Double(min(count, 180)) * 5.0
                    addScore(w3, base)

                    if let nextHop = lookupFollowers(learnedTrigrams, key: "\(prevKey) \(w3)")?.max(by: { $0.value < $1.value }),
                       nextHop.key != w3, nextHop.key != prevKey {
                        let phraseScore = 3000.0 + Double(min(min(count, nextHop.value), 180)) * 5.0 - 2.0
                        addScore("\(w3) \(nextHop.key)", phraseScore)
                    }
                }
            }
        }

        // Layer 2: Personal Bigrams + chained trigram phrase
        if let followers = lookupFollowers(learnedBigrams, key: prevKey) {
            for (w2, count) in followers.sorted(by: { $0.value > $1.value }) {
                let base = 1500.0 + Double(min(count, 180)) * 5.0
                addScore(w2, base)

                if let hop1 = lookupFollowers(learnedTrigrams, key: "\(prevKey) \(w2)")?.max(by: { $0.value < $1.value }),
                   hop1.key != w2, hop1.key != prevKey {
                    let w3 = hop1.key
                    if let hop2 = lookupFollowers(learnedTrigrams, key: "\(w2) \(w3)")?.max(by: { $0.value < $1.value }),
                       hop2.key != w3, hop2.key != w2, (w2 == "و" || hop2.value >= 1) {
                        let phraseScore = 1500.0 + Double(min(min(count, min(hop1.value, hop2.value)), 180)) * 5.0 - 1.0
                        addScore("\(w2) \(w3) \(hop2.key)", phraseScore)
                    } else {
                        let phraseScore = 1500.0 + Double(min(min(count, hop1.value), 180)) * 5.0 - 2.0
                        addScore("\(w2) \(w3)", phraseScore)
                    }
                }
            }
        }

        // Layer 3: Quantized binary n-gram seed continuations
        let seedHits = ngramModel.continuations(after: prevKey, preceding: prevPrevKey, limit: limit + 3)
        for (idx, hit) in seedHits.enumerated() {
            addScore(hit.word, Double(hit.score) - Double(idx) * 2.0)
        }

        return scored.sorted { $0.value > $1.value }.prefix(limit).map(\.key)
    }

    func checkTwoWordZwnjMerge(previousWord: String, currentWord: String) -> String? {
        let prev = Self.normalizeFa(previousWord.trimmingCharacters(in: .whitespaces))
        let curr = Self.normalizeFa(currentWord.trimmingCharacters(in: .whitespaces))
        if (prev == "می" || prev == "نمی") && !curr.isEmpty && Self.isPersianWord(curr) {
            return "\(prev)\u{200C}\(curr)"
        }
        return nil
    }

    static func isWordChar(_ ch: Character, language: KeyboardLanguage) -> Bool {
        switch language {
        case .persian:
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
            return (scalar.value >= 0x0600 && scalar.value <= 0x06FF) || scalar.value == 0x200C
        case .english:
            return (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || ch == "'"
        }
    }

    private static func normalizeFa(_ input: String) -> String {
        input.replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "ة", with: "ه")
    }

    private static func isPersianWord(_ word: String) -> Bool {
        word.unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF }
    }

    private static func isEnglishWord(_ word: String) -> Bool {
        word.contains { ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z") }
    }

    private static let faAutoFixes: [String: String] = [
        "میخوام": "می‌خوام", "میخواهم": "می‌خواهم", "میخوای": "می‌خوای", "میخواهی": "می‌خواهی",
        "میخواد": "می‌خواد", "میخواهد": "می‌خواهد", "میخوایم": "می‌خوایم", "میخواهیم": "می‌خواهیم",
        "نمیخوام": "نمی‌خوام", "نمیخواهم": "نمی‌خواهم", "نمیتونم": "نمی‌تونم", "نمیتوانم": "نمی‌توانم",
        "میتونم": "می‌تونم", "میتوانم": "می‌توانم", "میتونی": "می‌تونی", "میتواند": "می‌تواند",
        "میتونه": "می‌تونه", "میکنم": "می‌کنم", "میکنی": "می‌کنی", "میکنه": "می‌کنه",
        "میکند": "می‌کند", "میکنیم": "می‌کنیم", "میکنید": "می‌کنید", "میکنند": "می‌کنند",
        "نمیکنم": "نمی‌کنم", "نمیکنه": "نمی‌کنه", "میشه": "می‌شه", "میشود": "می‌شود",
        "نمیشه": "نمی‌شه", "نمیشود": "نمی‌شود", "میشن": "می‌شن", "میدونم": "می‌دونم",
        "میدانم": "می‌دانم", "میدونی": "می‌دونی", "میدونه": "می‌دونه", "نمیدونم": "نمی‌دونم",
        "نمیدانم": "نمی‌دانم", "میگم": "می‌گم", "میگویم": "می‌گویم", "میگه": "می‌گه",
        "میگوید": "می‌گوید", "میرم": "می‌رم", "میروم": "می‌روم", "میره": "می‌ره",
        "میاد": "می‌آد", "میاید": "می‌آید", "میدم": "می‌دم", "میگیرم": "می‌گیرم",
        "میفرستم": "می‌فرستم", "میبینم": "می‌بینم", "میخوانم": "می‌خوانم", "مینویسم": "می‌نویسم",
        "لطفا": "لطفاً", "حتما": "حتماً", "واقعا": "واقعاً", "اصلا": "اصلاً",
        "فعلا": "فعلاً", "مثلا": "مثلاً", "کاملا": "کاملاً", "دقیقا": "دقیقاً",
        "تقریبا": "تقریباً", "معمولا": "معمولاً", "احتمالا": "احتمالاً", "مجددا": "مجدداً",
        "خصوصا": "خصوصاً", "نسبتا": "نسبتاً", "ظاهرا": "ظاهراً", "انها": "آن‌ها",
        "آنها": "آن‌ها", "سوال": "سؤال", "تایید": "تأیید", "انشالله": "انشاءالله",
        "اویکس": "آویکس"
    ]

    private static let enAutoFixes: [String: String] = [
        "teh": "the", "adn": "and", "taht": "that", "wiht": "with", "thier": "their",
        "recieve": "receive", "becuase": "because", "dont": "don't", "cant": "can't",
        "wont": "won't", "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't",
        "arent": "aren't", "wasnt": "wasn't", "werent": "weren't", "havent": "haven't",
        "hasnt": "hasn't", "hadnt": "hadn't", "wouldnt": "wouldn't", "couldnt": "couldn't",
        "shouldnt": "shouldn't", "im": "I'm", "i": "I", "ive": "I've", "youre": "you're",
        "thats": "that's", "whats": "what's", "whos": "who's", "lets": "let's",
        "hes": "he's", "shes": "she's"
    ]
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
