import AppKit
import CoreModels
import ObjectiveC

private final class HeaderThemeBox: NSObject, Sendable {
    let theme: AppColorTheme
    init(_ theme: AppColorTheme) { self.theme = theme }
}

private final class HeaderSortBox: NSObject, Sendable {
    let ascending: Bool
    init(_ ascending: Bool) { self.ascending = ascending }
}

private nonisolated(unsafe) var headerThemeAssociationKey: UInt8 = 0
private nonisolated(unsafe) var headerSortAssociationKey: UInt8 = 0

/// Тематизированная ячейка заголовка колонки таблицы (без хранимых Swift-полей из-за `NSCopyObject`).
public final class ThemedTableHeaderCell: NSTableHeaderCell {
    public var theme: AppColorTheme {
        get {
            (objc_getAssociatedObject(self, &headerThemeAssociationKey) as? HeaderThemeBox)?.theme
                ?? .macComanderAdaptive
        }
        set {
            objc_setAssociatedObject(
                self,
                &headerThemeAssociationKey,
                HeaderThemeBox(newValue),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }

    /// `nil` — столбец неактивен; `true` — по возрастанию; `false` — по убыванию.
    public var sortAscending: Bool? {
        get {
            (objc_getAssociatedObject(self, &headerSortAssociationKey) as? HeaderSortBox)?.ascending
        }
        set {
            objc_setAssociatedObject(
                self,
                &headerSortAssociationKey,
                newValue.map(HeaderSortBox.init),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }

    public override func copy(with zone: NSZone? = nil) -> Any {
        let copied = super.copy(with: zone)
        if let cell = copied as? ThemedTableHeaderCell {
            cell.theme = theme
            cell.sortAscending = sortAscending
        }
        return copied
    }

    public override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let activeTheme = (controlView as? ThemedTableHeaderView)?.theme ?? theme
        let activeSort = sortAscending
        if activeTheme.isAdaptiveSystemDefault {
            super.draw(withFrame: cellFrame, in: controlView)
            if let ascending = activeSort, cellFrame.width >= 28 {
                Self.drawSortTriangle(in: cellFrame, ascending: ascending, color: .controlAccentColor)
            }
            return
        }

        activeTheme.elevatedBackground.nsColor.setFill()
        cellFrame.fill()

        activeTheme.borderColor.nsColor.setFill()
        NSRect(x: cellFrame.minX, y: cellFrame.maxY - 1, width: cellFrame.width, height: 1).fill()
        NSRect(x: cellFrame.maxX - 1, y: cellFrame.minY + 4, width: 1, height: max(0, cellFrame.height - 8)).fill()

        let rightReserve: CGFloat = activeSort != nil ? 18 : 6
        let titleRect = NSRect(
            x: cellFrame.minX + 6,
            y: cellFrame.minY + max(0, (cellFrame.height - 15) / 2),
            width: max(0, cellFrame.width - 6 - rightReserve),
            height: 15
        )
        let titleColor = activeSort != nil ? activeTheme.primaryText.nsColor : activeTheme.secondaryText.nsColor
        let titleWeight: NSFont.Weight = activeSort != nil ? .semibold : .medium
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: titleWeight),
            .foregroundColor: titleColor
        ]
        (stringValue as NSString).draw(in: titleRect, withAttributes: attrs)

        if let ascending = activeSort, cellFrame.width >= 28 {
            Self.drawSortTriangle(
                in: cellFrame,
                ascending: ascending,
                color: activeTheme.primaryText.nsColor.withAlphaComponent(0.92)
            )
        }
    }

    public override func drawSortIndicator(withFrame cellFrame: NSRect, in controlView: NSView, ascending: Bool, priority: Int) {
        let activeTheme = (controlView as? ThemedTableHeaderView)?.theme ?? theme
        let color: NSColor = activeTheme.isAdaptiveSystemDefault ? .controlAccentColor : activeTheme.accentColor.nsColor
        if cellFrame.width >= 28 {
            Self.drawSortTriangle(in: cellFrame, ascending: ascending, color: color)
        }
    }

    private static func drawSortTriangle(in cellFrame: NSRect, ascending: Bool, color: NSColor) {
        let width: CGFloat = 7.0
        let height: CGFloat = 4.2
        let rightX = cellFrame.maxX - 7.0
        let leftX = rightX - width
        let midX = leftX + width / 2.0
        let topY = cellFrame.midY - height / 2.0
        let bottomY = cellFrame.midY + height / 2.0

        let path = NSBezierPath()
        if ascending {
            path.move(to: NSPoint(x: midX, y: topY))
            path.line(to: NSPoint(x: rightX, y: bottomY))
            path.line(to: NSPoint(x: leftX, y: bottomY))
        } else {
            path.move(to: NSPoint(x: leftX, y: topY))
            path.line(to: NSPoint(x: rightX, y: topY))
            path.line(to: NSPoint(x: midX, y: bottomY))
        }
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = 0.6
        color.setFill()
        color.setStroke()
        path.fill()
        path.stroke()
    }
}

/// Тематизированный заголовок таблицы, закрашивающий всю ширину полосы колонок.
public final class ThemedTableHeaderView: NSTableHeaderView {
    public var theme: AppColorTheme = .macComanderAdaptive

    public override func draw(_ dirtyRect: NSRect) {
        if !theme.isAdaptiveSystemDefault {
            theme.elevatedBackground.nsColor.setFill()
            bounds.fill()
            theme.borderColor.nsColor.setFill()
            NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
        }
        super.draw(dirtyRect)
    }

    /// Синхронизирует единый индикатор сортировки с единственным активным столбцом.
    @MainActor
    public static func syncSortIndicator(sortDescriptor: FileSortDescriptor, on tableView: NSTableView) {
        let activeID = sortDescriptor.column.rawValue
        let isAscending = sortDescriptor.direction == .ascending
        for column in tableView.tableColumns {
            tableView.setIndicatorImage(nil, in: column)
            if let cell = column.headerCell as? ThemedTableHeaderCell {
                cell.sortAscending = (column.identifier.rawValue == activeID) ? isAscending : nil
            }
        }
        tableView.headerView?.needsDisplay = true
    }
}
