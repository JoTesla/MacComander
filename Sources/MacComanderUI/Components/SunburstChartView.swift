import CoreFileSystem
import CoreModels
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

/// Чистый расчёт геометрии и hit-test интерактивной диаграммы Sunburst.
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
}

/// Интерактивная круговая диаграмма Sunburst в духе DaisyDisk на SwiftUI `Canvas`.
struct SunburstChartView: View {
    let root: FolderSizeNode
    @Binding var hoveredNodeID: FolderSizeNode.ID?
    let canNavigateUp: Bool
    let theme: AppColorTheme
    let onSelectSegment: (FolderSizeNode) -> Void
    let onNavigateUp: () -> Void

    private let maxRings = 4

    var body: some View {
        let segments = SunburstLayoutBuilder.buildSegments(root: root, maxRings: maxRings)
        let hoveredSeg = segments.first(where: { $0.node.id == hoveredNodeID })

        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let outerRadius = max(40, side * 0.46)
            let innerRadius = outerRadius * 0.34
            let ringWidth = (outerRadius - innerRadius) / CGFloat(maxRings)

            ZStack {
                Canvas { context, _ in
                    for seg in segments {
                        let r0 = innerRadius + CGFloat(seg.ring) * ringWidth + 1.5
                        let r1 = innerRadius + CGFloat(seg.ring + 1) * ringWidth - 1.5
                        guard r1 > r0 else { continue }
                        var path = Path()
                        path.addArc(
                            center: center, radius: r1,
                            startAngle: .radians(seg.startAngle), endAngle: .radians(seg.endAngle), clockwise: false
                        )
                        path.addArc(
                            center: center, radius: r0,
                            startAngle: .radians(seg.endAngle), endAngle: .radians(seg.startAngle), clockwise: true
                        )
                        path.closeSubpath()

                        let isHovered = seg.node.id == hoveredNodeID
                        let baseColor = SunburstLayoutBuilder.paletteColor(index: seg.colorIndex, ring: seg.ring)
                        context.fill(path, with: .color(isHovered ? baseColor.opacity(1.0) : baseColor))
                        context.stroke(
                            path,
                            with: .color(isHovered ? theme.resolvedPrimaryText.opacity(0.9) : Color.black.opacity(0.16)),
                            lineWidth: isHovered ? 2.0 : 0.75
                        )
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let hit = SunburstLayoutBuilder.hitTest(
                            point: location, center: center, innerRadius: innerRadius,
                            ringWidth: ringWidth, segments: segments
                        )
                        hoveredNodeID = hit?.node.id
                    case .ended:
                        hoveredNodeID = nil
                    }
                }
                .gesture(
                    SpatialTapGesture().onEnded { value in
                        let dist = hypot(value.location.x - center.x, value.location.y - center.y)
                        if dist < innerRadius {
                            if canNavigateUp { onNavigateUp() }
                            return
                        }
                        if let hit = SunburstLayoutBuilder.hitTest(
                            point: value.location, center: center, innerRadius: innerRadius,
                            ringWidth: ringWidth, segments: segments
                        ) {
                            onSelectSegment(hit.node)
                        }
                    }
                )

                centerReadout(hovered: hoveredSeg, innerRadius: innerRadius)
                    .allowsHitTesting(false)
            }
        }
    }

    private func centerReadout(hovered: SunburstSegment?, innerRadius: CGFloat) -> some View {
        let sizeText = ByteCountFormatter.string(
            fromByteCount: hovered?.node.sizeBytes ?? root.sizeBytes,
            countStyle: .file
        )
        let titleText = hovered?.node.name ?? root.name
        let subtitle = hovered.map { String(format: "%.1f%%", $0.share * 100) }
            ?? (canNavigateUp ? L10n.t("analyzer.click_up", "Клик — выше") : L10n.f("analyzer.items_count", "%d эл.", root.itemCount))
        return VStack(spacing: 3) {
            Text(sizeText)
                .font(.system(size: max(12, min(20, innerRadius * 0.25)), weight: .bold).monospacedDigit())
                .foregroundStyle(theme.resolvedPrimaryText)
                .lineLimit(1)
            Text(titleText)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.resolvedPrimaryText.opacity(0.9))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(theme.resolvedSecondaryText)
                .lineLimit(1)
        }
        .frame(width: max(60, innerRadius * 1.65))
    }
}
