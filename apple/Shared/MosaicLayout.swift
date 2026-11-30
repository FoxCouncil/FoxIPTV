// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import CoreGraphics
import Foundation

enum MosaicLayout
{
    static func arrange(_ aspects: [Double], width: Double, height: Double) -> [CGRect]
    {
        if aspects.isEmpty || width <= 0 || height <= 0
        {
            return []
        }

        let total = aspects.reduce(0, +)
        let rows = max(1, min(aspects.count, Int((total * height / width).squareRoot().rounded(.toNearestOrEven))))
        let target = total / Double(rows)
        var groups: [[Int]] = []
        var current: [Int] = []
        var sum = 0.0

        for index in aspects.indices
        {
            let left = aspects.count - index
            let rowsAfter = rows - groups.count - 1
            let mustBreak = !current.isEmpty && left == rowsAfter
            let wantBreak = !current.isEmpty && rowsAfter > 0 && (sum >= target || abs(sum + aspects[index] - target) > abs(sum - target))

            if mustBreak || wantBreak
            {
                groups.append(current)

                current = []
                sum = 0
            }

            current.append(index)

            sum += aspects[index]
        }

        groups.append(current)

        let natural = groups.map { group in width / group.reduce(0) { $0 + aspects[$1] } }
        let scale = height / natural.reduce(0, +)
        var cells: [CGRect] = []
        var top = 0.0

        for (row, group) in groups.enumerated()
        {
            let rowHeight = natural[row] * scale
            let rowSum = group.reduce(0) { $0 + aspects[$1] }
            var x = 0.0

            for item in group
            {
                let cellWidth = width * aspects[item] / rowSum

                cells.append(CGRect(x: x, y: top, width: cellWidth, height: rowHeight))

                x += cellWidth
            }

            top += rowHeight
        }

        return cells
    }
}
