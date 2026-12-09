import CoreGraphics
import Foundation

public enum SimulatorWindowArrangement: String, Codable, CaseIterable, Sendable {
    case tile
    case cascade
}

/// CoreGraphics 좌표계(왼쪽 아래 원점)로 여러 시뮬레이터 창의 배치 프레임을 계산한다.
public enum WindowArranger {
    /// visibleFrame 안에서 `count`개 창을 겹치지 않는 격자로 나란히 배치한다.
    public static func tileFrames(count: Int, aspectRatios: [CGFloat], in visibleFrame: CGRect,
                                  gap: CGFloat = 12, minWidth: CGFloat = 420, minHeight: CGFloat = 520) -> [CGRect] {
        guard count > 0, visibleFrame.width > 0, visibleFrame.height > 0 else { return [] }

        let validAspects = aspectRatios.filter { $0.isFinite && $0 > 0.2 && $0 < 5.0 }
        let targetAspect: CGFloat = validAspects.isEmpty ? 0.85 : (validAspects.reduce(0, +) / CGFloat(validAspects.count))

        var bestCols = 1
        var bestRows = count
        var bestScore = -CGFloat.infinity

        for cols in 1...count {
            let rows = Int(ceil(Double(count) / Double(cols)))
            let cellW = (visibleFrame.width - gap * CGFloat(max(0, cols - 1))) / CGFloat(cols)
            let cellH = (visibleFrame.height - gap * CGFloat(max(0, rows - 1))) / CGFloat(rows)
            guard cellW > 0, cellH > 0 else { continue }
            let emptySlots = cols * rows - count
            let fitScore = min(cellW / targetAspect, cellH)
            let meetsMin = (cellW >= minWidth && cellH >= minHeight) ? CGFloat(10_000) : 0
            let score = meetsMin + fitScore - CGFloat(emptySlots) * 8
            if score > bestScore || (score == bestScore && cols > bestCols) {
                bestScore = score
                bestCols = cols
                bestRows = rows
            }
        }

        let cellWidth = max(1, floor((visibleFrame.width - gap * CGFloat(max(0, bestCols - 1))) / CGFloat(bestCols)))
        let cellHeight = max(1, floor((visibleFrame.height - gap * CGFloat(max(0, bestRows - 1))) / CGFloat(bestRows)))
        let totalWidth = cellWidth * CGFloat(bestCols) + gap * CGFloat(max(0, bestCols - 1))
        let totalHeight = cellHeight * CGFloat(bestRows) + gap * CGFloat(max(0, bestRows - 1))
        let startX = visibleFrame.minX + floor(max(0, visibleFrame.width - totalWidth) / 2)
        // Row 0 sits at the top of visibleFrame (maxY in bottom-left coordinates).
        let topY = visibleFrame.maxY - floor(max(0, visibleFrame.height - totalHeight) / 2)

        var frames: [CGRect] = []
        frames.reserveCapacity(count)
        for index in 0..<count {
            let row = index / bestCols
            let col = index % bestCols
            let x = min(visibleFrame.maxX - cellWidth, max(visibleFrame.minX, startX + CGFloat(col) * (cellWidth + gap)))
            let y = max(visibleFrame.minY, min(visibleFrame.maxY - cellHeight, topY - CGFloat(row + 1) * cellHeight - CGFloat(row) * gap))
            frames.append(CGRect(x: x, y: y, width: min(cellWidth, visibleFrame.width), height: min(cellHeight, visibleFrame.height)))
        }
        return frames
    }

    /// visibleFrame 안에서 왼쪽 위부터 계단식으로 창을 배치한다.
    public static func cascadeFrames(count: Int, windowSize: CGSize, in visibleFrame: CGRect,
                                     step: CGSize = CGSize(width: 34, height: 30)) -> [CGRect] {
        guard count > 0, visibleFrame.width > 0, visibleFrame.height > 0 else { return [] }
        let width = max(1, min(windowSize.width, visibleFrame.width))
        let height = max(1, min(windowSize.height, visibleFrame.height))
        let maxShiftX = max(0, visibleFrame.width - width)
        let maxShiftY = max(0, visibleFrame.height - height)
        let dx = max(1, abs(step.width))
        let dy = max(1, abs(step.height))

        let maxStepsX = maxShiftX > 0 ? max(1, Int(floor(maxShiftX / dx)) + 1) : 1
        let maxStepsY = maxShiftY > 0 ? max(1, Int(floor(maxShiftY / dy)) + 1) : 1
        let cycle = max(1, min(maxStepsX, maxStepsY))

        var frames: [CGRect] = []
        frames.reserveCapacity(count)
        for index in 0..<count {
            let stepIndex = index % cycle
            let passIndex = index / cycle
            let wrapShiftX = min(maxShiftX, CGFloat(passIndex) * (dx * 0.5))
            let xOffset = min(maxShiftX, CGFloat(stepIndex) * dx + wrapShiftX)
            let yOffset = min(maxShiftY, CGFloat(stepIndex) * dy)
            let x = visibleFrame.minX + xOffset
            let y = max(visibleFrame.minY, visibleFrame.maxY - height - yOffset)
            frames.append(CGRect(x: x, y: y, width: width, height: height))
        }
        return frames
    }
}
