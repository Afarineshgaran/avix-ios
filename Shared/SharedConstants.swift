import Foundation

enum SharedConstants {
    static let appName = "Avix"
    static let appNameFA = "آویکس"
    static let domain = "ohid.app"
    static let websiteURLString = "https://ohid.app"
    static let supportEmail = "support@ohid.app"

    static let appGroupID = "group.app.ohid.avix"
    static let urlScheme = "avix"
    static let dictateURLString = "avix://dictate"
    static let settingsURLString = "avix://settings"

    static let defaultLanguage = "fa"
    static let defaultVibrationEnabled = true
    static let defaultVibrationIntensity = 15
    static let defaultAutoCorrectEnabled = false
    static let defaultVoiceCommandsEnabled = true
    static let defaultDoubleSpacePeriodEnabled = true
    static let defaultSoundClickEnabled = true
    static let maxHistory = 30

    enum Keys {
        static let pendingTranscript = "avix.pendingTranscript"
        static let lastTranscript = "avix.lastTranscript"
        static let isRecording = "avix.isRecording"
        static let updatedAt = "avix.updatedAt"
        static let history = "avix.history"
        static let customReplacements = "avix.customReplacements"
        static let autoInsertPending = "avix.autoInsertPending"

        static let keyboardLanguage = "avix.keyboardLanguage"
        static let vibrationEnabled = "avix.vibrationEnabled"
        static let vibrationIntensity = "avix.vibrationIntensity"
        static let autoCorrectEnabled = "avix.autoCorrectEnabled"
        static let voiceCommandsEnabled = "avix.voiceCommandsEnabled"
        static let doubleSpacePeriodEnabled = "avix.doubleSpacePeriodEnabled"
        static let soundClickEnabled = "avix.soundClickEnabled"

        static let learnedWords = "avix.learnedWords"
        static let learnedBigrams = "avix.learnedBigrams"
        static let learnedTrigrams = "avix.learnedTrigrams"
    }

    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    // MARK: - Typed Setting Helpers

    static var keyboardLanguage: String {
        get { sharedDefaults?.string(forKey: Keys.keyboardLanguage) == "en" ? "en" : defaultLanguage }
        set {
            sharedDefaults?.set(newValue == "en" ? "en" : "fa", forKey: Keys.keyboardLanguage)
        }
    }

    static var vibrationEnabled: Bool {
        get {
            guard let defaults = sharedDefaults, defaults.object(forKey: Keys.vibrationEnabled) != nil else {
                return defaultVibrationEnabled
            }
            return defaults.bool(forKey: Keys.vibrationEnabled)
        }
        set { sharedDefaults?.set(newValue, forKey: Keys.vibrationEnabled) }
    }

    static var vibrationIntensity: Int {
        get {
            guard let defaults = sharedDefaults, defaults.object(forKey: Keys.vibrationIntensity) != nil else {
                return defaultVibrationIntensity
            }
            return min(max(defaults.integer(forKey: Keys.vibrationIntensity), 0), 100)
        }
        set { sharedDefaults?.set(min(max(newValue, 0), 100), forKey: Keys.vibrationIntensity) }
    }

    static var autoCorrectEnabled: Bool {
        get {
            guard let defaults = sharedDefaults, defaults.object(forKey: Keys.autoCorrectEnabled) != nil else {
                return defaultAutoCorrectEnabled
            }
            return defaults.bool(forKey: Keys.autoCorrectEnabled)
        }
        set { sharedDefaults?.set(newValue, forKey: Keys.autoCorrectEnabled) }
    }

    static var voiceCommandsEnabled: Bool {
        get {
            guard let defaults = sharedDefaults, defaults.object(forKey: Keys.voiceCommandsEnabled) != nil else {
                return defaultVoiceCommandsEnabled
            }
            return defaults.bool(forKey: Keys.voiceCommandsEnabled)
        }
        set { sharedDefaults?.set(newValue, forKey: Keys.voiceCommandsEnabled) }
    }

    static var doubleSpacePeriodEnabled: Bool {
        get {
            guard let defaults = sharedDefaults, defaults.object(forKey: Keys.doubleSpacePeriodEnabled) != nil else {
                return defaultDoubleSpacePeriodEnabled
            }
            return defaults.bool(forKey: Keys.doubleSpacePeriodEnabled)
        }
        set { sharedDefaults?.set(newValue, forKey: Keys.doubleSpacePeriodEnabled) }
    }

    static var soundClickEnabled: Bool {
        get {
            guard let defaults = sharedDefaults, defaults.object(forKey: Keys.soundClickEnabled) != nil else {
                return defaultSoundClickEnabled
            }
            return defaults.bool(forKey: Keys.soundClickEnabled)
        }
        set { sharedDefaults?.set(newValue, forKey: Keys.soundClickEnabled) }
    }

    static var customReplacements: [String: String] {
        get {
            sharedDefaults?.dictionary(forKey: Keys.customReplacements) as? [String: String] ?? [:]
        }
        set {
            sharedDefaults?.set(newValue, forKey: Keys.customReplacements)
        }
    }
}

/// Shared personalized learning store (unigrams + bigrams + trigrams) persisted in App Group.
struct AvixLearnedMemory: Codable, Equatable {
    var words: [String: Int] = [:]
    var bigrams: [String: [String: Int]] = [:]
    var trigrams: [String: [String: Int]] = [:]

    static let maxWords = 2000
    static let maxBigramKeys = 400
    static let maxTrigramKeys = 500
    static let maxFollowers = 5
    private static let singleCharLearnable: Set<String> = ["و", "I", "a", "A"]

    static func load(from defaults: UserDefaults? = SharedConstants.sharedDefaults) -> AvixLearnedMemory {
        guard let defaults else { return AvixLearnedMemory() }
        let decoder = JSONDecoder()
        var mem = AvixLearnedMemory()
        if let data = defaults.data(forKey: SharedConstants.Keys.learnedWords),
           let decoded = try? decoder.decode([String: Int].self, from: data) {
            mem.words = decoded
        }
        if let data = defaults.data(forKey: SharedConstants.Keys.learnedBigrams),
           let decoded = try? decoder.decode([String: [String: Int]].self, from: data) {
            mem.bigrams = decoded
        }
        if let data = defaults.data(forKey: SharedConstants.Keys.learnedTrigrams),
           let decoded = try? decoder.decode([String: [String: Int]].self, from: data) {
            mem.trigrams = decoded
        }
        return mem
    }

    func save(to defaults: UserDefaults? = SharedConstants.sharedDefaults) {
        guard let defaults else { return }
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(words) {
            defaults.set(data, forKey: SharedConstants.Keys.learnedWords)
        }
        if let data = try? encoder.encode(bigrams) {
            defaults.set(data, forKey: SharedConstants.Keys.learnedBigrams)
        }
        if let data = try? encoder.encode(trigrams) {
            defaults.set(data, forKey: SharedConstants.Keys.learnedTrigrams)
        }
    }

    static func clear(in defaults: UserDefaults? = SharedConstants.sharedDefaults) {
        guard let defaults else { return }
        defaults.removeObject(forKey: SharedConstants.Keys.learnedWords)
        defaults.removeObject(forKey: SharedConstants.Keys.learnedBigrams)
        defaults.removeObject(forKey: SharedConstants.Keys.learnedTrigrams)
    }

    mutating func recordTransition(prevPrevWord: String? = nil, previousWord: String?, currentWord: String) {
        let cleaned = Self.normalizeToken(currentWord)
        guard Self.isLearnable(cleaned) else { return }

        words[cleaned, default: 0] += 1
        words = Self.capWords(words)

        let prev = previousWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }
        let prevPrev = prevPrevWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }

        if let prev, prev != cleaned {
            bigrams[prev, default: [:]][cleaned, default: 0] += 1
            bigrams = Self.capTransitions(bigrams, maxKeys: Self.maxBigramKeys)
        }
        if let prevPrev, let prev {
            let triKey = "\(prevPrev) \(prev)"
            trigrams[triKey, default: [:]][cleaned, default: 0] += 1
            trigrams = Self.capTransitions(trigrams, maxKeys: Self.maxTrigramKeys)
        }
    }

    mutating func recordMultiWord(prevPrevWord: String? = nil, previousWord: String? = nil, phrase: String) {
        let tokens = phrase
            .components(separatedBy: .whitespacesAndNewlines)
            .map(Self.normalizeToken)
            .filter(Self.isLearnable)
        guard !tokens.isEmpty else { return }

        var pp = prevPrevWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }
        var p = previousWord.map(Self.normalizeToken).flatMap { Self.isLearnable($0) ? $0 : nil }

        for token in tokens {
            words[token, default: 0] += 1
            if let p, p != token {
                bigrams[p, default: [:]][token, default: 0] += 1
            }
            if let pp, let p {
                trigrams["\(pp) \(p)", default: [:]][token, default: 0] += 1
            }
            pp = p
            p = token
        }

        words = Self.capWords(words)
        bigrams = Self.capTransitions(bigrams, maxKeys: Self.maxBigramKeys)
        trigrams = Self.capTransitions(trigrams, maxKeys: Self.maxTrigramKeys)
    }

    private static func isLearnable(_ token: String) -> Bool {
        (token.count >= 2 && token.count <= 32) || singleCharLearnable.contains(token)
    }

    private static func normalizeToken(_ raw: String) -> String {
        let trimChars = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: ".،؛؟!,;:«»()[]{}\"'")
        )
        return raw.trimmingCharacters(in: trimChars)
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "ة", with: "ه")
    }

    private static func capWords(_ map: [String: Int]) -> [String: Int] {
        guard map.count > maxWords else { return map }
        return Dictionary(uniqueKeysWithValues: map.sorted { $0.value > $1.value }.prefix(maxWords).map { ($0.key, $0.value) })
    }

    private static func capTransitions(_ map: [String: [String: Int]], maxKeys: Int) -> [String: [String: Int]] {
        let sorted = map.sorted { lhs, rhs in
            lhs.value.values.reduce(0, +) > rhs.value.values.reduce(0, +)
        }.prefix(maxKeys)
        var result: [String: [String: Int]] = [:]
        result.reserveCapacity(sorted.count)
        for (key, followers) in sorted {
            let topFollowers = followers.sorted { $0.value > $1.value }.prefix(maxFollowers)
            result[key] = Dictionary(uniqueKeysWithValues: topFollowers.map { ($0.key, $0.value) })
        }
        return result
    }
}
