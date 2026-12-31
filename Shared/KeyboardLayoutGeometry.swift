import Foundation

/// Pure Swift axis-aligned rectangle used by `KeyboardLayoutGeometry`.
/// Zero UIKit dependency so layout and hit-testing logic stays fast and unit-testable.
struct KeyRect: Equatable {
    let left: Double
    let top: Double
    let right: Double
    let bottom: Double

    var width: Double { right - left }
    var height: Double { bottom - top }
    var centerX: Double { (left + right) * 0.5 }
    var centerY: Double { (top + bottom) * 0.5 }

    func contains(x: Double, y: Double) -> Bool {
        x >= left && x <= right && y >= top && y <= bottom
    }

    func distanceSquared(toX x: Double, y: Double) -> Double {
        let clampedX = min(max(x, left), right)
        let clampedY = min(max(y, top), bottom)
        let dx = x - clampedX
        let dy = y - clampedY
        return dx * dx + dy * dy
    }
}

struct PlacedKey: Equatable {
    let spec: KeySpec
    let rowIndex: Int
    let colIndex: Int
    let visualRect: KeyRect
    let touchRect: KeyRect
    let isNumberRow: Bool
    let isNumberPad: Bool
    let rowKeyCount: Int
}

/// Computes visual bounds and expanded zero-dead-zone touch bounds for every non-spacer key.
final class KeyboardLayoutGeometry {
    let width: Double
    let height: Double
    let keys: [PlacedKey]

    private static let numberRowWeight: Double = 0.76
    private static let standardRowWeight: Double = 1.0
    private static let denseRowThreshold = 11

    init(width: Double, height: Double, keys: [PlacedKey]) {
        self.width = width
        self.height = height
        self.keys = keys
    }

    func findKey(atX x: Double, y: Double) -> PlacedKey? {
        guard !keys.isEmpty else { return nil }

        for key in keys where key.touchRect.contains(x: x, y: y) {
            return key
        }

        var nearest = keys[0]
        var minDistSq = nearest.visualRect.distanceSquared(toX: x, y: y)
        for i in 1..<keys.count {
            let candidate = keys[i]
            let distSq = candidate.visualRect.distanceSquared(toX: x, y: y)
            if distSq < minDistSq {
                minDistSq = distSq
                nearest = candidate
            }
        }
        return nearest
    }

    static func compute(
        rows: [[KeySpec]],
        width: Double,
        height: Double,
        isNumberPad: Bool,
        gapHStandard: Double,
        gapHDense: Double,
        gapV: Double,
        gapVNumberRow: Double
    ) -> KeyboardLayoutGeometry {
        guard width > 0, height > 0, !rows.isEmpty else {
            return KeyboardLayoutGeometry(width: width, height: height, keys: [])
        }

        let rowCount = rows.count
        let hasNumberRow = !isNumberPad && rowCount == 5

        var rowWeights = [Double](repeating: standardRowWeight, count: rowCount)
        var totalRowWeight: Double = 0
        var totalGapV: Double = 0
        for r in 0..<rowCount {
            let weight = (hasNumberRow && r == 0) ? numberRowWeight : standardRowWeight
            rowWeights[r] = weight
            totalRowWeight += weight
            if r < rowCount - 1 {
                totalGapV += (hasNumberRow && r == 0) ? gapVNumberRow : gapV
            }
        }

        let availableHeight = max(0, height - totalGapV)
        var rowTops = [Double](repeating: 0, count: rowCount)
        var rowBottoms = [Double](repeating: 0, count: rowCount)
        var cursorY: Double = 0
        for r in 0..<rowCount {
            let rowHeight = totalRowWeight > 0 ? availableHeight * (rowWeights[r] / totalRowWeight) : 0
            rowTops[r] = cursorY
            let bottom = (r == rowCount - 1) ? height : cursorY + rowHeight
            rowBottoms[r] = max(cursorY, bottom)
            if r < rowCount - 1 {
                cursorY = rowBottoms[r] + ((hasNumberRow && r == 0) ? gapVNumberRow : gapV)
            }
        }

        var placed: [PlacedKey] = []
        placed.reserveCapacity(64)

        for r in 0..<rowCount {
            let rowKeys = rows[r]
            guard !rowKeys.isEmpty else { continue }

            var realKeyCount = 0
            var totalWeight: Double = 0
            for spec in rowKeys {
                totalWeight += spec.weight
                if spec.action != .spacer {
                    realKeyCount += 1
                }
            }
            guard realKeyCount > 0, totalWeight > 0 else { continue }

            let rowGapH = realKeyCount >= denseRowThreshold ? gapHDense : gapHStandard
            let totalGapH = rowGapH * Double(realKeyCount - 1)
            let availableWidth = max(0, width - totalGapH)

            let rowTouchTop = r == 0 ? 0 : (rowBottoms[r - 1] + rowTops[r]) * 0.5
            let rowTouchBottom = (r == rowCount - 1) ? height : (rowBottoms[r] + rowTops[r + 1]) * 0.5
            let isNumberRow = hasNumberRow && r == 0

            var tempColIndices: [Int] = []
            var tempVisualRects: [KeyRect] = []
            var tempSpecs: [KeySpec] = []
            tempColIndices.reserveCapacity(realKeyCount)
            tempVisualRects.reserveCapacity(realKeyCount)
            tempSpecs.reserveCapacity(realKeyCount)

            var cursorX: Double = 0
            var realIdx = 0
            for (c, spec) in rowKeys.enumerated() {
                let itemWidth = availableWidth * (spec.weight / totalWeight)
                if spec.action == .spacer {
                    cursorX += itemWidth
                } else {
                    let left = cursorX
                    let right: Double
                    if realIdx == realKeyCount - 1 {
                        right = max(left, min(width, left + itemWidth))
                    } else {
                        right = max(left, left + itemWidth)
                    }
                    tempColIndices.append(c)
                    tempSpecs.append(spec)
                    tempVisualRects.append(KeyRect(left: left, top: rowTops[r], right: right, bottom: rowBottoms[r]))
                    cursorX = right + (realIdx < realKeyCount - 1 ? rowGapH : 0)
                    realIdx += 1
                }
            }

            for i in 0..<realKeyCount {
                let visual = tempVisualRects[i]
                let touchLeft = i == 0 ? 0 : (tempVisualRects[i - 1].right + visual.left) * 0.5
                let touchRight = (i == realKeyCount - 1) ? width : (visual.right + tempVisualRects[i + 1].left) * 0.5
                placed.append(
                    PlacedKey(
                        spec: tempSpecs[i],
                        rowIndex: r,
                        colIndex: tempColIndices[i],
                        visualRect: visual,
                        touchRect: KeyRect(left: touchLeft, top: rowTouchTop, right: touchRight, bottom: rowTouchBottom),
                        isNumberRow: isNumberRow,
                        isNumberPad: isNumberPad,
                        rowKeyCount: realKeyCount
                    )
                )
            }
        }

        return KeyboardLayoutGeometry(width: width, height: height, keys: placed)
    }
}
