import Foundation

/// App-context bucket for personalized language modeling.
/// Raw values match Android's `ContextBucket.name` so SQLite schemas stay identical across platforms.
enum ContextBucket: String, CaseIterable, Codable, Sendable {
    case `default` = "DEFAULT"
    case casual = "CASUAL"
    case formal = "FORMAL"

    private static let casualPrefixes: [String] = [
        "org.telegram",
        "com.whatsapp",
        "com.instagram",
        "org.thoughtcrime.securesms",
        "ir.eitaa",
        "ir.nasim",
        "ir.bale",
        "ir.resaneh1.iptv",
        "ir.rubika",
        "mobi.mmdt.ottplus",
        "ir.soroush",
        "com.google.android.apps.messaging",
        "com.samsung.android.messaging",
        "com.android.mms",
        "com.twitter.android"
    ]

    private static let formalPrefixes: [String] = [
        "com.google.android.gm",
        "com.microsoft.office.outlook",
        "com.linkedin",
        "com.slack",
        "com.microsoft.teams",
        "com.google.android.apps.docs",
        "notion.id",
        "com.yahoo.mobile.client.android.mail",
        "net.thunderbird.android",
        "com.fsck.k9"
    ]

    static func fromPackageName(_ packageName: String?) -> ContextBucket {
        guard let normalized = packageName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !normalized.isEmpty else {
            return .default
        }

        if casualPrefixes.contains(where: { matchesPackagePrefix(normalized, prefix: $0) }) {
            return .casual
        }
        if formalPrefixes.contains(where: { matchesPackagePrefix(normalized, prefix: $0) }) {
            return .formal
        }
        return .default
    }

    static func parse(_ raw: String) -> ContextBucket {
        ContextBucket(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) ?? .default
    }

    private static func matchesPackagePrefix(_ packageName: String, prefix: String) -> Bool {
        packageName == prefix || packageName.hasPrefix("\(prefix).")
    }
}

/// Pure scoring math for Avix's personalized language model.
/// Matches Android's `PersonalLmScorer.kt` constants and formulas exactly.
enum PersonalLmScorer {
    static let halfLifeDays: Double = 30.0
    static let halfLifeMs: Int64 = 30 * 24 * 60 * 60 * 1000
    static let decayLambda: Double = log(2.0) / Double(halfLifeMs)
    static let activeBucketMultiplier: Double = 1.35
    static let suppressionThreshold: Int = 2

    static func currentTimeMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
    }

    static func decayedScore(score: Double, lastUpdatedMs: Int64, nowMs: Int64) -> Double {
        if score <= 0.0 || score.isNaN {
            return 0.0
        }
        if nowMs <= lastUpdatedMs {
            return score
        }
        let elapsedMs = Double(nowMs - lastUpdatedMs)
        return score * exp(-decayLambda * elapsedMs)
    }

    static func applyObservation(
        oldScore: Double,
        lastUpdatedMs: Int64,
        nowMs: Int64,
        delta: Double = 1.0
    ) -> Double {
        decayedScore(score: oldScore, lastUpdatedMs: lastUpdatedMs, nowMs: nowMs) + delta
    }

    static func combinedContextScore(
        defaultScore: Double,
        defaultUpdatedMs: Int64,
        bucketScore: Double,
        bucketUpdatedMs: Int64,
        activeBucket: ContextBucket,
        nowMs: Int64
    ) -> Double {
        let base = decayedScore(score: defaultScore, lastUpdatedMs: defaultUpdatedMs, nowMs: nowMs)
        if activeBucket == .default {
            return base
        }
        let bucket = decayedScore(score: bucketScore, lastUpdatedMs: bucketUpdatedMs, nowMs: nowMs)
        return base + bucket * activeBucketMultiplier
    }

    static func isSuppressed(revertCount: Int) -> Bool {
        revertCount >= suppressionThreshold
    }

    static func isSuppressed(
        typed: String,
        candidate: String,
        penalties: [String: [String: Int]]
    ) -> Bool {
        isSuppressed(revertCount: penalties[typed]?[candidate] ?? 0)
    }
}
