import CoreFileSystem
import CoreModels
import SwiftUI

private final class SunburstHoverState: ObservableObject {
    @Published var isCenterHovered: Bool = false
}

/// Интерактивная круговая диаграмма Sunburst в духе DaisyDisk на SwiftUI `Canvas`.
struct SunburstChartView: View {
    let root: FolderSizeNode
    @Binding var hoveredNodeID: FolderSizeNode.ID?
    let canNavigateUp: Bool
    let parentFolderName: String?
    let theme: AppColorTheme
    let onSelectSegment: (FolderSizeNode) -> Void
    let onNavigateUp: () -> Void

    @StateObject private var hoverState = SunburstHoverState()
    private let maxRings = 4

    init(
        root: FolderSizeNode,
        hoveredNodeID: Binding<FolderSizeNode.ID?>,
        canNavigateUp: Bool,
        parentFolderName: String? = nil,
        theme: AppColorTheme,
        onSelectSegment: @escaping (FolderSizeNode) -> Void,
        onNavigateUp: @escaping () -> Void
    ) {
        self.root = root
        self._hoveredNodeID = hoveredNodeID
        self.canNavigateUp = canNavigateUp
        self.parentFolderName = parentFolderName
        self.theme = theme
        self.onSelectSegment = onSelectSegment
        self.onNavigateUp = onNavigateUp
    }

    var body: some View {
        let segments = SunburstLayoutBuilder.buildSegments(root: root, maxRings: maxRings)
        let hoveredSeg = segments.first(where: { $0.node.id == hoveredNodeID })
        let activeChain = hoveredNodeID.map { SunburstLayoutBuilder.ancestorIDs(for: $0, in: root) } ?? []

        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let outerRadius = max(40, side * 0.46)
            let innerRadius = outerRadius * 0.34
            let ringWidth = (outerRadius - innerRadius) / CGFloat(maxRings)

            ZStack {
                Canvas { context, _ in
                    for seg in segments {
                        drawSegment(seg, in: &context, center: center, innerRadius: innerRadius, ringWidth: ringWidth, activeChain: activeChain)
                    }
                    var placedLabelRects: [CGRect] = []
                    for seg in segments {
                        drawLabelIfFits(
                            seg, in: &context, center: center,
                            innerRadius: innerRadius, ringWidth: ringWidth,
                            activeChain: activeChain, placedRects: &placedLabelRects
                        )
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let dist = hypot(location.x - center.x, location.y - center.y)
                        if dist < innerRadius {
                            hoverState.isCenterHovered = canNavigateUp
                            hoveredNodeID = nil
                        } else {
                            hoverState.isCenterHovered = false
                            let hit = SunburstLayoutBuilder.hitTest(
                                point: location, center: center, innerRadius: innerRadius,
                                ringWidth: ringWidth, segments: segments
                            )
                            hoveredNodeID = hit?.node.id
                        }
                    case .ended:
                        hoverState.isCenterHovered = false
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

    private func drawSegment(
        _ seg: SunburstSegment,
        in context: inout GraphicsContext,
        center: CGPoint,
        innerRadius: CGFloat,
        ringWidth: CGFloat,
        activeChain: Set<FolderSizeNode.ID>
    ) {
        let r0 = innerRadius + CGFloat(seg.ring) * ringWidth + 1.5
        let r1 = innerRadius + CGFloat(seg.ring + 1) * ringWidth - 1.5
        guard r1 > r0 else { return }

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

        let hasHover = !activeChain.isEmpty
        let isHovered = seg.node.id == hoveredNodeID
        let isInChain = activeChain.contains(seg.node.id)
        let isDimmed = hasHover && !isInChain

        let baseColor = SunburstLayoutBuilder.paletteColor(index: seg.colorIndex, ring: seg.ring)
        let fillOpacity: Double = seg.node.isDirectory
            ? (isDimmed ? 0.24 : (isInChain ? 0.85 : 0.62))
            : (isDimmed ? 0.32 : (isInChain ? 1.0 : 0.94))
        context.fill(path, with: .color(baseColor.opacity(fillOpacity)))

        if seg.node.isDirectory {
            let bounds = path.boundingRect
            context.drawLayer { layer in
                layer.clip(to: path)
                var hatch = Path()
                let step: CGFloat = 8
                let span = bounds.width + bounds.height
                var offset: CGFloat = -bounds.height
                while offset <= span {
                    hatch.move(to: CGPoint(x: bounds.minX + offset, y: bounds.minY))
                    hatch.addLine(to: CGPoint(x: bounds.minX + offset - bounds.height, y: bounds.maxY))
                    offset += step
                }
                layer.stroke(hatch, with: .color(Color.white.opacity(isDimmed ? 0.08 : 0.22)), lineWidth: 1.0)
            }
        }

        let strokeColor: Color
        let strokeWidth: CGFloat
        if isHovered {
            strokeColor = Color.white.opacity(0.95)
            strokeWidth = 2.2
        } else if isInChain {
            strokeColor = Color.white.opacity(0.75)
            strokeWidth = 1.6
        } else if !seg.node.isDirectory {
            strokeColor = Color.white.opacity(isDimmed ? 0.16 : 0.45)
            strokeWidth = 1.3
        } else {
            strokeColor = Color.black.opacity(isDimmed ? 0.08 : 0.2)
            strokeWidth = 0.8
        }
        context.stroke(path, with: .color(strokeColor), lineWidth: strokeWidth)
    }

    private func drawLabelIfFits(
        _ seg: SunburstSegment,
        in context: inout GraphicsContext,
        center: CGPoint,
        innerRadius: CGFloat,
        ringWidth: CGFloat,
        activeChain: Set<FolderSizeNode.ID>,
        placedRects: inout [CGRect]
    ) {
        let sweep = seg.endAngle - seg.startAngle
        guard sweep >= 0.52, ringWidth >= 22 else { return }
        let r0 = innerRadius + CGFloat(seg.ring) * ringWidth + 1.5
        let r1 = innerRadius + CGFloat(seg.ring + 1) * ringWidth - 1.5
        let midR = (r0 + r1) / 2
        let arcLen = midR * CGFloat(sweep)
        guard arcLen >= 42 else { return }

        let isDimmed = !activeChain.isEmpty && !activeChain.contains(seg.node.id)
        let rawLabel = seg.node.isDirectory ? "\(seg.node.name)/" : seg.node.name
        let maxChars = max(5, Int((arcLen - 16) / 6.2))
        let display = rawLabel.count > maxChars ? String(rawLabel.prefix(maxChars - 1)) + "…" : rawLabel
        let text = Text(display)
            .font(.system(size: min(11, max(9, ringWidth * 0.34)), weight: seg.node.isDirectory ? .medium : .semibold))
            .foregroundStyle(Color.white.opacity(isDimmed ? 0.35 : 0.96))
        let resolved = context.resolve(text)
        let size = resolved.measure(in: CGSize(width: arcLen, height: ringWidth))

        for ratio in SunburstLayoutBuilder.labelAngleRatios(forRing: seg.ring) {
            let angle = seg.startAngle + sweep * ratio
            let point = CGPoint(x: center.x + cos(angle) * midR, y: center.y + sin(angle) * midR)
            let pillRect = CGRect(
                x: point.x - size.width / 2 - 4, y: point.y - size.height / 2 - 1.5,
                width: size.width + 8, height: size.height + 3
            )
            if SunburstLayoutBuilder.canPlaceLabel(pillRect, among: placedRects) {
                placedRects.append(pillRect)
                context.fill(Path(roundedRect: pillRect, cornerRadius: 4), with: .color(Color.black.opacity(isDimmed ? 0.14 : 0.36)))
                context.draw(resolved, at: point, anchor: .center)
                return
            }
        }
    }

    @ViewBuilder
    private func centerReadout(hovered: SunburstSegment?, innerRadius: CGFloat) -> some View {
        let width = max(64, innerRadius * 1.65)
        if let hovered {
            let relPath = SunburstLayoutBuilder.relativePath(for: hovered.node.id, in: root)
            let sizeText = ByteCountFormatter.string(fromByteCount: hovered.node.sizeBytes, countStyle: .file)
            VStack(spacing: 2) {
                let isAppBundle = hovered.node.isDirectory && hovered.node.name.lowercased().hasSuffix(".app")
                let badgeKey = isAppBundle ? "analyzer.app_bundle_label" : (hovered.node.isDirectory ? "analyzer.folder_label" : "analyzer.file_label")
                Text(L10n.t(badgeKey))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.resolvedAccentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(theme.resolvedAccentColor.opacity(0.16)))
                Text(sizeText)
                    .font(.system(size: max(12, min(19, innerRadius * 0.24)), weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.resolvedPrimaryText)
                    .lineLimit(1)
                Text(hovered.node.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.resolvedPrimaryText.opacity(0.92))
                    .lineLimit(1)
                Text(String(format: "%.1f%%", hovered.share * 100))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(theme.resolvedSecondaryText)
                if let relPath {
                    Text(relPath)
                        .font(.system(size: 9))
                        .foregroundStyle(theme.resolvedSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                if hovered.node.isSparse {
                    let logical = ByteCountFormatter.string(fromByteCount: hovered.node.logicalSizeBytes, countStyle: .file)
                    Text(L10n.f("analyzer.sparse_badge", "* макс. %@", logical))
                        .font(.system(size: 9))
                        .foregroundStyle(theme.resolvedSecondaryText)
                        .lineLimit(1)
                }
            }
            .frame(width: width)
        } else if hoverState.isCenterHovered && canNavigateUp {
            VStack(spacing: 4) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: max(18, min(28, innerRadius * 0.34))))
                    .foregroundStyle(theme.resolvedAccentColor)
                Text(L10n.t("analyzer.up"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.resolvedPrimaryText)
                if let parentName = parentFolderName {
                    Text(L10n.f("analyzer.up_to_folder", "В «%@»", parentName))
                        .font(.caption2)
                        .foregroundStyle(theme.resolvedSecondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(width: width)
        } else {
            let sizeText = ByteCountFormatter.string(fromByteCount: root.sizeBytes, countStyle: .file)
            VStack(spacing: 3) {
                Text(sizeText)
                    .font(.system(size: max(12, min(20, innerRadius * 0.25)), weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.resolvedPrimaryText)
                    .lineLimit(1)
                Text(root.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.resolvedPrimaryText.opacity(0.9))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(L10n.f("analyzer.items_count", "%d эл.", root.itemCount))
                    .font(.caption2)
                    .foregroundStyle(theme.resolvedSecondaryText)
                    .lineLimit(1)
            }
            .frame(width: width)
        }
    }
}
