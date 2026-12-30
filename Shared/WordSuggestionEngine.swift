import Foundation

struct SuggestionResult: Equatable {
    var suggestions: [String] = []
    var autoCorrectTarget: String? = nil
}

/// Lightweight 100% offline suggestion, auto-correction, and 3-layer next-word engine
/// for Persian and English (~27 KB total lexicon files).
final class WordSuggestionEngine {
    private let faList: [String]
    private let enList: [String]
    private let faRank: [String: Int]
    private let enLowerRank: [String: Int]
    private let normalizedSeeds: [String: [String]]

    private static let maxCorrectionScan = 1000

    init(faWords: [String], enWords: [String], nextWordSeeds: [String: [String]] = [:]) {
        var faSeen = Set<String>()
        var faClean: [String] = []
        var faRanks: [String: Int] = [:]
        for raw in faWords {
            let w = Self.normalizeFa(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !w.isEmpty, faSeen.insert(w).inserted else { continue }
            faRanks[w] = faClean.count
            faClean.append(w)
        }
        self.faList = faClean
        self.faRank = faRanks

        var enSeen = Set<String>()
        var enClean: [String] = []
        var enRanks: [String: Int] = [:]
        for raw in enWords {
            let w = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.isEmpty, enSeen.insert(w).inserted else { continue }
            let lower = w.lowercased()
            if enRanks[lower] == nil {
                enRanks[lower] = enClean.count
            }
            enClean.append(w)
        }
        self.enList = enClean
        self.enLowerRank = enRanks

        var seeds: [String: [String]] = [:]
        for (k, values) in nextWordSeeds {
            let normKey = Self.normalizeKey(k)
            var seen = Set<String>()
            var cleanValues: [String] = []
            for v in values {
                let cv = Self.normalizeFa(v.trimmingCharacters(in: .whitespacesAndNewlines))
                if !cv.isEmpty && seen.insert(cv).inserted {
                    cleanValues.append(cv)
                }
            }
            if !normKey.isEmpty && !cleanValues.isEmpty {
                seeds[normKey] = cleanValues
            }
        }
        self.normalizedSeeds = seeds
    }

    static func fromBundle(_ bundle: Bundle = .main) -> WordSuggestionEngine {
        func readLines(resource: String) -> [String] {
            guard let url = bundle.url(forResource: resource, withExtension: "txt"),
                  let content = try? String(contentsOf: url, encoding: .utf8) else {
                return []
            }
            return content.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        let fa = readLines(resource: "fa_words")
        let en = readLines(resource: "en_words")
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
        return WordSuggestionEngine(faWords: fa, enWords: en, nextWordSeeds: seeds)
    }

    func suggest(
        rawWord: String,
        language: KeyboardLanguage,
        customReplacements: [String: String] = [:],
        learnedWords: [String: Int] = [:],
        limit: Int = 3
    ) -> SuggestionResult {
        let word = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return SuggestionResult() }
        switch language {
        case .persian:
            return suggestPersian(word: word, customReplacements: customReplacements, learnedWords: learnedWords, limit: limit)
        case .english:
            return suggestEnglish(word: word, customReplacements: customReplacements, learnedWords: learnedWords, limit: limit)
        }
    }

    private func suggestPersian(
        word: String,
        customReplacements: [String: String],
        learnedWords: [String: Int],
        limit: Int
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

        if let customHit = customReplacements[word] ?? customReplacements[normalized],
           !customHit.isEmpty, customHit != word {
            autoCorrect = customHit
            addCandidate(customHit)
        }

        if autoCorrect == nil, let builtInHit = Self.faAutoFixes[normalized], builtInHit != word {
            autoCorrect = builtInHit
            addCandidate(builtInHit)
        }

        var prefixPool: [(String, Double)] = []
        for (lw, count) in learnedWords where lw.hasPrefix(normalized) && lw != word && Self.isPersianWord(lw) {
            prefixPool.append((lw, 1000.0 + Double(count) * 120.0 - Double(lw.count) * 2.0))
        }
        for dictWord in faList where dictWord.hasPrefix(normalized) && dictWord != word {
            let rank = faRank[dictWord] ?? 9999
            prefixPool.append((dictWord, 500.0 - Double(rank) * 0.45 - Double(dictWord.count) * 1.5))
        }
        for (item, _) in prefixPool.sorted(by: { $0.1 > $1.1 }) {
            if candidates.count >= limit + 2 { break }
            addCandidate(item)
        }

        let isKnownExact = faRank[normalized] != nil
            || learnedWords[normalized] != nil
            || customReplacements.values.contains(normalized)
        if !isKnownExact && normalized.count >= 3,
           let best = findBestDistance1(
               target: normalized,
               lexicon: faList.prefix(Self.maxCorrectionScan),
               learnedWords: learnedWords,
               lowerCaseCompare: false
           ), best != word {
            if autoCorrect == nil { autoCorrect = best }
            candidates.removeAll { $0 == best }
            candidates.insert(best, at: 0)
        }

        return SuggestionResult(suggestions: Array(candidates.prefix(limit)), autoCorrectTarget: autoCorrect)
    }

    private func suggestEnglish(
        word: String,
        customReplacements: [String: String],
        learnedWords: [String: Int],
        limit: Int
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

        var candidates: [String] = []
        var candidateSet = Set<String>()
        func addCandidate(_ value: String) {
            if candidateSet.insert(value).inserted {
                candidates.append(value)
            }
        }
        var autoCorrect: String?

        if let customHit = customReplacements[word] ?? customReplacements[lower],
           !customHit.isEmpty, customHit != word {
            autoCorrect = customHit
            addCandidate(customHit)
        }

        if autoCorrect == nil, let builtInHit = Self.enAutoFixes[lower], builtInHit != word {
            let cased = (builtInHit == "I" || builtInHit.hasPrefix("I'")) ? builtInHit : matchCase(builtInHit)
            autoCorrect = cased
            addCandidate(cased)
        }

        var prefixPool: [(String, Double)] = []
        for (lw, count) in learnedWords where lw.lowercased().hasPrefix(lower) && lw != word && Self.isEnglishWord(lw) {
            prefixPool.append((matchCase(lw), 1000.0 + Double(count) * 120.0 - Double(lw.count) * 2.0))
        }
        for dictWord in enList {
            let dLower = dictWord.lowercased()
            if dLower.hasPrefix(lower) && dLower != lower {
                let rank = enLowerRank[dLower] ?? 9999
                prefixPool.append((matchCase(dictWord), 500.0 - Double(rank) * 0.45 - Double(dictWord.count) * 1.5))
            }
        }
        for (item, _) in prefixPool.sorted(by: { $0.1 > $1.1 }) {
            if candidates.count >= limit + 2 { break }
            addCandidate(item)
        }

        let isKnownExact = enLowerRank[lower] != nil || learnedWords.keys.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
        if !isKnownExact && lower.count >= 3,
           let best = findBestDistance1(
               target: lower,
               lexicon: enList.prefix(Self.maxCorrectionScan),
               learnedWords: learnedWords,
               lowerCaseCompare: true
           ) {
            let cased = matchCase(best)
            if cased != word {
                if autoCorrect == nil { autoCorrect = cased }
                candidates.removeAll { $0 == cased }
                candidates.insert(cased, at: 0)
            }
        }

        return SuggestionResult(suggestions: Array(candidates.prefix(limit)), autoCorrectTarget: autoCorrect)
    }

    /// 3-layer Samsung/Gboard-style next-word and short-phrase predictor:
    /// 1. Personal Trigrams ("prevPrev prev" -> w3, plus chained "w3 w4" phrase)
    /// 2. Personal Bigrams ("prev" -> w2, plus chained phrase)
    /// 3. Built-in Persian/English seed continuations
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

        // Layer 3: Built-in seeds
        if let prevPrevKey {
            let key2 = Self.normalizeKey("\(prevPrevKey) \(prevKey)")
            for (idx, w) in (normalizedSeeds[key2] ?? []).enumerated() {
                addScore(w, 220.0 - Double(idx) * 10.0)
            }
        }
        let key1 = Self.normalizeKey(prevKey)
        for (idx, w) in (normalizedSeeds[key1] ?? []).enumerated() {
            addScore(w, 120.0 - Double(idx) * 10.0)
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

    private func findBestDistance1(
        target: String,
        lexicon: ArraySlice<String>,
        learnedWords: [String: Int],
        lowerCaseCompare: Bool
    ) -> String? {
        var bestWord: String?
        var bestScore = -Double.infinity
        let targetChars = Array(target)

        for (i, candidate) in lexicon.enumerated() {
            let cmp = lowerCaseCompare ? candidate.lowercased() : candidate
            let cmpChars = Array(cmp)
            if abs(cmpChars.count - targetChars.count) > 1 { continue }
            if cmp == target { return nil }
            if Self.isDamerauDistance1(targetChars, cmpChars) {
                let learnedBoost = Double(learnedWords[candidate] ?? 0) * 50.0
                let score = 1000.0 - Double(i) + learnedBoost
                if score > bestScore {
                    bestScore = score
                    bestWord = candidate
                }
            }
        }
        return bestWord
    }

    private static func isDamerauDistance1(_ a: [Character], _ b: [Character]) -> Bool {
        if abs(a.count - b.count) > 1 { return false }
        if a.count == b.count {
            var diff1 = -1
            var diff2 = -1
            for i in 0..<a.count where a[i] != b[i] {
                if diff1 == -1 { diff1 = i }
                else if diff2 == -1 { diff2 = i }
                else { return false }
            }
            if diff1 == -1 { return false }
            if diff2 == -1 { return true }
            return diff2 == diff1 + 1 && a[diff1] == b[diff2] && a[diff2] == b[diff1]
        }
        let shorter = a.count < b.count ? a : b
        let longer = a.count < b.count ? b : a
        var i = 0, j = 0, skipped = false
        while i < shorter.count && j < longer.count {
            if shorter[i] == longer[j] { i += 1; j += 1 }
            else if !skipped { skipped = true; j += 1 }
            else { return false }
        }
        return true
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

    private static func normalizeKey(_ key: String) -> String {
        normalizeFa(key.trimmingCharacters(in: .whitespaces)).lowercased()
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
