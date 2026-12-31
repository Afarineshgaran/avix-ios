import Foundation

/// Spatial key proximity model and weighted Damerau-Levenshtein distance
/// derived directly from `KeyboardLayouts` and `KeyboardLayoutGeometry`.
/// Pure Swift with zero UIKit dependencies (Foundation only), safe for keyboard extensions.
enum SpatialKeyProximity {
    private static let canvasWidth: Double = 1000.0
    private static let canvasHeight: Double = 400.0
    private static let gapHStandard: Double = 6.0
    private static let gapHDense: Double = 4.0
    private static let gapV: Double = 8.0
    private static let gapVNumberRow: Double = 6.0

    private static let nearDistanceFactor: Double = 1.25
    private static let mediumDistanceFactor: Double = 2.2

    static let nearSubstitutionCost: Double = 0.25
    static let mediumSubstitutionCost: Double = 0.60
    static let farSubstitutionCost: Double = 1.0
    static let transpositionCost: Double = 0.4
    static let indelCost: Double = 0.85

    private struct KeyCenter {
        let x: Double
        let y: Double
    }

    private struct LayoutMetrics {
        let centers: [UInt16: KeyCenter]
        let nearThreshold: Double
        let mediumThreshold: Double
    }

    private static let persianMetrics: LayoutMetrics = buildMetrics(for: .persian)
    private static let englishMetrics: LayoutMetrics = buildMetrics(for: .english)

    private static func metrics(for language: KeyboardLanguage) -> LayoutMetrics {
        switch language {
        case .persian: return persianMetrics
        case .english: return englishMetrics
        }
    }

    private static func buildMetrics(for language: KeyboardLanguage) -> LayoutMetrics {
        let rows = KeyboardLayouts.rows(
            for: KeyboardUiState(
                language: language,
                panel: .letters,
                shiftState: .off
            )
        )
        let geometry = KeyboardLayoutGeometry.compute(
            rows: rows,
            width: canvasWidth,
            height: canvasHeight,
            isNumberPad: false,
            gapHStandard: gapHStandard,
            gapHDense: gapHDense,
            gapV: gapV,
            gapVNumberRow: gapVNumberRow
        )

        var centers: [UInt16: KeyCenter] = [:]
        centers.reserveCapacity(64)
        var letterWidthSum: Double = 0.0
        var letterCount = 0

        for placed in geometry.keys {
            guard case .text(let value) = placed.spec.action,
                  value.utf16.count == 1,
                  let unit = value.utf16.first else {
                continue
            }

            let normalized = normalizeUnit(unit, language: language)
            let rect = placed.visualRect
            if centers[normalized] == nil {
                centers[normalized] = KeyCenter(x: rect.centerX, y: rect.centerY)
            }

            // Average width over main letter rows (1...3) so narrower bottom punctuation
            // keys do not skew proximity thresholds.
            if placed.rowIndex >= 1 && placed.rowIndex <= 3 {
                letterWidthSum += rect.width
                letterCount += 1
            }
        }

        let avgKeyWidth = letterCount > 0 ? letterWidthSum / Double(letterCount) : 0.0
        return LayoutMetrics(
            centers: centers,
            nearThreshold: nearDistanceFactor * avgKeyWidth,
            mediumThreshold: mediumDistanceFactor * avgKeyWidth
        )
    }

    @inline(__always)
    private static func normalizeUnit(_ unit: UInt16, language: KeyboardLanguage) -> UInt16 {
        switch language {
        case .persian:
            switch unit {
            case 0x064A: return 0x06CC // ي -> ی
            case 0x0643: return 0x06A9 // ك -> ک
            case 0x0629: return 0x0647 // ة -> ه
            default: return unit
            }
        case .english:
            if unit >= 0x41 && unit <= 0x5A {
                return unit + 0x20 // ASCII A-Z -> a-z
            }
            if unit >= 0x80,
               let scalar = Unicode.Scalar(unit),
               let lower = String(scalar).lowercased().utf16.first,
               String(scalar).lowercased().utf16.count == 1 {
                return lower
            }
            return unit
        }
    }

    private static func normalizeUnits(_ text: String, language: KeyboardLanguage) -> [UInt16] {
        var result: [UInt16] = []
        result.reserveCapacity(text.utf16.count)
        for unit in text.utf16 {
            result.append(normalizeUnit(unit, language: language))
        }
        return result
    }

    /// Spatial key-proximity substitution cost between two UTF-16 code units.
    /// Ideal for zero-allocation hot loops (e.g. `CompactTrieLexicon.fuzzySearch`).
    static func substitutionCostUTF16(_ a: UInt16, _ b: UInt16, language: KeyboardLanguage) -> Double {
        let na = normalizeUnit(a, language: language)
        let nb = normalizeUnit(b, language: language)
        if na == nb { return 0.0 }

        let layout = metrics(for: language)
        guard let ca = layout.centers[na], let cb = layout.centers[nb] else {
            return farSubstitutionCost
        }

        let dist = hypot(ca.x - cb.x, ca.y - cb.y)
        if dist <= layout.nearThreshold {
            return nearSubstitutionCost
        } else if dist <= layout.mediumThreshold {
            return mediumSubstitutionCost
        } else {
            return farSubstitutionCost
        }
    }

    /// Spatial key-proximity substitution cost between two characters.
    static func substitutionCost(_ a: Character, _ b: Character, language: KeyboardLanguage) -> Double {
        let aStr = String(a)
        let bStr = String(b)
        guard aStr.utf16.count == 1,
              bStr.utf16.count == 1,
              let ua = aStr.utf16.first,
              let ub = bStr.utf16.first else {
            return a == b ? 0.0 : farSubstitutionCost
        }
        return substitutionCostUTF16(ua, ub, language: language)
    }

    /// Weighted Optimal String Alignment (restricted Damerau-Levenshtein) distance with early exit.
    /// Returns `.infinity` if the distance exceeds `maxCost`.
    static func weightedDamerauDistance(
        _ a: String,
        _ b: String,
        language: KeyboardLanguage,
        maxCost: Double = 1.2
    ) -> Double {
        guard maxCost >= 0.0 else { return .infinity }

        let s1 = normalizeUnits(a, language: language)
        let s2 = normalizeUnits(b, language: language)
        if s1 == s2 { return 0.0 }

        let n = s1.count
        let m = s2.count
        if Double(abs(n - m)) * indelCost > maxCost { return .infinity }
        if n == 0 { return Double(m) * indelCost }
        if m == 0 { return Double(n) * indelCost }

        var prevPrev = [Double](repeating: 0.0, count: m + 1)
        var prev = (0...m).map { Double($0) * indelCost }
        var curr = [Double](repeating: 0.0, count: m + 1)
        var prevRowMin: Double = 0.0

        for i in 1...n {
            curr[0] = Double(i) * indelCost
            var rowMin = curr[0]
            let c1 = s1[i - 1]
            let canCheckTransposeRow = i > 1
            let prevC1: UInt16 = canCheckTransposeRow ? s1[i - 2] : 0

            for j in 1...m {
                let c2 = s2[j - 1]
                let sub = prev[j - 1] + substitutionCostUTF16(c1, c2, language: language)
                let del = prev[j] + indelCost
                let ins = curr[j - 1] + indelCost

                var best = sub
                if del < best { best = del }
                if ins < best { best = ins }

                if canCheckTransposeRow && j > 1 && c1 == s2[j - 2] && prevC1 == c2 {
                    let trans = prevPrev[j - 2] + transpositionCost
                    if trans < best { best = trans }
                }

                curr[j] = best
                if best < rowMin { rowMin = best }
            }

            // A subsequent row can depend on `curr` (cost >= 0) or `prev` via transposition
            // (cost >= transpositionCost), so only exit when neither can stay within `maxCost`.
            if rowMin > maxCost && prevRowMin + transpositionCost > maxCost {
                return .infinity
            }

            let recycled = prevPrev
            prevPrev = prev
            prev = curr
            curr = recycled
            prevRowMin = rowMin
        }

        let distance = prev[m]
        return distance > maxCost ? .infinity : distance
    }
}
