import CoreFileSystem
import SwiftUI

/// Один сектор кольцевой диаграммы Sunburst.
public struct SunburstSegment: Identifiable, Sendable {
    public let id: String
    public let node: FolderSizeNode
    public let ring: Int
    public let startAngle: Double
    public let endAngle: Double
    public let colorIndex: Int
    public let share: Double

    public init(
        id: String,
        node: FolderSizeNode,
        ring: Int,
        startAngle: Double,
        endAngle: Double,
        colorIndex: Int,
        share: Double
    ) {
        self.id = id
        self.node = node
        self.ring = ring
        self.startAngle = startAngle
        self.endAngle = endAngle
        self.colorIndex = colorIndex
        self.share = share
    }
}

/// Чистый расчёт геометрии, цепочек предков и hit-test интерактивной диаграммы Sunburst.
public enum SunburstLayoutBuilder {
    public static func buildSegments(
        root: FolderSizeNode,
        maxRings: Int = 4,
        minShare: Double = 0.012
    ) -> [SunburstSegment] {
        guard root.sizeBytes > 0 else { return [] }
        var output: [SunburstSegment] = []
        let total = Double(root.sizeBytes)

        func appendLevel(
            children: [FolderSizeNode],
            parentTotal: Double,
            startAngle: Double,
            endAngle: Double,
            ring: Int,
            baseColorIndex: Int
        ) {
            guard ring < maxRings, parentTotal > 0, endAngle > startAngle else { return }
            let span = endAngle - startAngle
            var cursor = startAngle
            for (idx, child) in children.enumerated() where child.sizeBytes > 0 {
                let globalShare = Double(child.sizeBytes) / total
                let localRatio = Double(child.sizeBytes) / parentTotal
                let sweep = span * localRatio
                guard globalShare >= minShare, sweep > 0.01 else {
                    cursor += sweep
                    continue
                }
                let segStart = cursor
                let segEnd = min(endAngle, cursor + sweep)
                let colorIdx = ring == 0 ? idx : baseColorIndex
                output.append(
                    SunburstSegment(
                        id: "\(ring):\(child.id)",
                        node: child,
                        ring: ring,
                        startAngle: segStart,
                        endAngle: segEnd,
                        colorIndex: colorIdx,
                        share: globalShare
                    )
                )
                if child.isDirectory && !child.children.isEmpty {
                    appendLevel(
                        children: child.children,
                        parentTotal: Double(child.sizeBytes),
                        startAngle: segStart,
                        endAngle: segEnd,
                        ring: ring + 1,
                        baseColorIndex: colorIdx
                    )
                }
                cursor = segEnd
            }
        }

        appendLevel(
            children: root.children,
            parentTotal: total,
            startAngle: -.pi / 2,
            endAngle: 1.5 * .pi,
            ring: 0,
            baseColorIndex: 0
        )
        return output
    }

    public static func hitTest(
        point: CGPoint,
        center: CGPoint,
        innerRadius: CGFloat,
        ringWidth: CGFloat,
        segments: [SunburstSegment]
    ) -> SunburstSegment? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = hypot(dx, dy)
        guard distance >= innerRadius, ringWidth > 0 else { return nil }
        let ring = Int((distance - innerRadius) / ringWidth)
        var angle = atan2(dy, dx)
        if angle < -.pi / 2 {
            angle += 2 * .pi
        }
        return segments.first { seg in
            seg.ring == ring && angle >= seg.startAngle && angle <= seg.endAngle
        }
    }

    /// Возвращает множество ID всех узлов на пути от `root` до `targetID` включительно.
    public static func ancestorIDs(for targetID: FolderSizeNode.ID, in root: FolderSizeNode) -> Set<FolderSizeNode.ID> {
        guard let path = nodePath(to: targetID, in: root) else { return [] }
        return Set(path.map(\.id))
    }

    /// Возвращает компактный относительный путь (`"0 / data / Docker.raw"`) для узлов вложенности > 1.
    public static func relativePath(for targetID: FolderSizeNode.ID, in root: FolderSizeNode) -> String? {
        guard let path = nodePath(to: targetID, in: root), path.count > 2 else { return nil }
        return path.dropFirst().map(\.name).joined(separator: " / ")
    }

    /// Кандидаты доли угла для подписи сегмента с разнесением по номеру кольца, чтобы соседние кольца не накладывались.
    public static func labelAngleRatios(forRing ring: Int) -> [Double] {
        let matrix: [[Double]] = [
            [0.5, 0.35, 0.65],
            [0.35, 0.65, 0.5, 0.25, 0.75],
            [0.65, 0.35, 0.5, 0.78, 0.22],
            [0.42, 0.58, 0.28, 0.72, 0.5]
        ]
        return matrix[abs(ring) % matrix.count]
    }

    /// Проверяет, свободно ли место для подписи и не перекрывает ли она центральный круг диаграммы.
    public static func canPlaceLabel(
        _ rect: CGRect,
        among placed: [CGRect],
        center: CGPoint,
        centerExclusionRadius: CGFloat
    ) -> Bool {
        let cx = min(max(center.x, rect.minX), rect.maxX)
        let cy = min(max(center.y, rect.minY), rect.maxY)
        guard hypot(cx - center.x, cy - center.y) >= centerExclusionRadius else { return false }
        let padded = rect.insetBy(dx: -3, dy: -2)
        return !placed.contains(where: { $0.intersects(padded) })
    }

    public static func paletteColor(index: Int, ring: Int) -> Color {
        let base: [Color] = [
            Color(red: 0.24, green: 0.56, blue: 0.98),
            Color(red: 0.19, green: 0.75, blue: 0.62),
            Color(red: 0.97, green: 0.62, blue: 0.21),
            Color(red: 0.92, green: 0.36, blue: 0.42),
            Color(red: 0.64, green: 0.47, blue: 0.95),
            Color(red: 0.25, green: 0.72, blue: 0.90),
            Color(red: 0.89, green: 0.78, blue: 0.22),
            Color(red: 0.93, green: 0.47, blue: 0.72)
        ]
        let color = base[abs(index) % base.count]
        let opacity = max(0.45, 0.92 - Double(ring) * 0.12)
        return color.opacity(opacity)
    }

    private static func nodePath(to targetID: FolderSizeNode.ID, in current: FolderSizeNode) -> [FolderSizeNode]? {
        if current.id == targetID { return [current] }
        for child in current.children {
            if let sub = nodePath(to: targetID, in: child) {
                return [current] + sub
            }
        }
        return nil
    }
}
