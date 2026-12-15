import AppKit
import CoreModels
import ObjectiveC

/// Тематизированная строка `NSTableView` с поддержкой курсора активной/неактивной панели и отмеченных элементов.
public final class ThemedTableRowView: NSTableRowView {
    public var theme: AppColorTheme = .macComanderAdaptive
    public var isActivePanel: Bool = true
    public var isMarkedItem: Bool = false
    public var isCalculatingSize: Bool = false

    public func updateShimmer(forceRestart: Bool = false) {
        let accent = theme.isAdaptiveSystemDefault ? NSColor.controlAccentColor : theme.accentColor.nsColor
        RowProgressShimmer.update(on: self, isActive: isCalculatingSize, accentColor: accent, forceRestart: forceRestart)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && isCalculatingSize {
            updateShimmer(forceRestart: true)
        }
    }

    public override func layout() {
        super.layout()
        RowProgressShimmer.layout(on: self)
        if isCalculatingSize && bounds.width > 0 && !RowProgressShimmer.hasActiveAnimation(on: self) {
            updateShimmer()
        }
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        isCalculatingSize = false
        RowProgressShimmer.update(on: self, isActive: false, accentColor: .controlAccentColor)
    }

    public override var interiorBackgroundStyle: NSView.BackgroundStyle {
        theme.isAdaptiveSystemDefault ? super.interiorBackgroundStyle : .normal
    }

    public override func drawSelection(in dirtyRect: NSRect) {
        if theme.isAdaptiveSystemDefault {
            super.drawSelection(in: dirtyRect)
            return
        }
        let baseSelection = theme.selectionBackground.nsColor
        let fillColor = baseSelection.alphaComponent < 0.45
            ? baseSelection.withAlphaComponent(0.65)
            : baseSelection
        fillColor.setFill()
        bounds.fill()

        if isActivePanel {
            let accent = theme.accentColor.nsColor
            accent.setFill()
            NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
            accent.withAlphaComponent(0.45).setStroke()
            let strokeRect = bounds.insetBy(dx: 0.5, dy: 0.5)
            NSBezierPath(rect: strokeRect).stroke()
        }
    }

    public override func drawBackground(in dirtyRect: NSRect) {
        if theme.isAdaptiveSystemDefault {
            super.drawBackground(in: dirtyRect)
            return
        }
        if isSelected && !isActivePanel {
            theme.selectionBackground.nsColor.withAlphaComponent(0.35).setFill()
            bounds.fill()
            return
        }
        if isMarkedItem {
            theme.accentColor.nsColor.withAlphaComponent(0.14).setFill()
            bounds.fill()
        }
    }
}

private final class HeaderThemeBox: NSObject, Sendable {
    let theme: AppColorTheme
    init(_ theme: AppColorTheme) { self.theme = theme }
}

private nonisolated(unsafe) var headerThemeAssociationKey: UInt8 = 0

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

    public override func copy(with zone: NSZone? = nil) -> Any {
        let copied = super.copy(with: zone)
        if let cell = copied as? ThemedTableHeaderCell {
            cell.theme = theme
        }
        return copied
    }

    public override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let activeTheme = (controlView as? ThemedTableHeaderView)?.theme ?? theme
        if activeTheme.isAdaptiveSystemDefault {
            super.draw(withFrame: cellFrame, in: controlView)
            return
        }
        activeTheme.elevatedBackground.nsColor.setFill()
        cellFrame.fill()

        activeTheme.borderColor.nsColor.setFill()
        NSRect(x: cellFrame.minX, y: cellFrame.maxY - 1, width: cellFrame.width, height: 1).fill()
        NSRect(x: cellFrame.maxX - 1, y: cellFrame.minY + 4, width: 1, height: max(0, cellFrame.height - 8)).fill()

        let titleRect = NSRect(
            x: cellFrame.minX + 6,
            y: cellFrame.minY + max(0, (cellFrame.height - 15) / 2),
            width: max(0, cellFrame.width - 20),
            height: 15
        )
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: activeTheme.secondaryText.nsColor
        ]
        (stringValue as NSString).draw(in: titleRect, withAttributes: attrs)
    }

    public override func drawSortIndicator(withFrame cellFrame: NSRect, in controlView: NSView, ascending: Bool, priority: Int) {
        let activeTheme = (controlView as? ThemedTableHeaderView)?.theme ?? theme
        if activeTheme.isAdaptiveSystemDefault {
            super.drawSortIndicator(withFrame: cellFrame, in: controlView, ascending: ascending, priority: priority)
            return
        }
        let symbol = ascending ? "▲" : "▼"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .bold),
            .foregroundColor: activeTheme.accentColor.nsColor
        ]
        let point = NSPoint(x: cellFrame.maxX - 14, y: cellFrame.minY + max(0, (cellFrame.height - 11) / 2))
        (symbol as NSString).draw(at: point, withAttributes: attrs)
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
}

/// Вспомогательные методы конфигурации и синхронизации темы таблицы.
@MainActor
public enum ThemedTableViews {
    public static func configureColumns(on tableView: NSTableView) {
        let columns: [(String, String, CGFloat, CGFloat)] = [
            ("name", "Имя", 260, 120),
            ("extension", "Расш.", 70, 50),
            ("size", "Размер", 90, 70),
            ("modificationDate", "Дата изменения", 130, 100),
            ("permissions", "Права", 96, 80)
        ]
        for (id, title, width, minWidth) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = minWidth
            column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            column.headerCell = ThemedTableHeaderCell(textCell: title)
            tableView.addTableColumn(column)
        }
    }

    public static func applyTheme(
        _ theme: AppColorTheme,
        isActivePanel: Bool,
        to scrollView: NSScrollView,
        tableView: NSTableView,
        pane: FilePaneViewModel
    ) {
        let appearance = theme.preferredNSAppearance
        if scrollView.appearance !== appearance { scrollView.appearance = appearance }
        if tableView.appearance !== appearance { tableView.appearance = appearance }

        if let header = tableView.headerView as? ThemedTableHeaderView {
            header.theme = theme
            header.needsDisplay = true
        }
        for column in tableView.tableColumns {
            if let cell = column.headerCell as? ThemedTableHeaderCell {
                cell.theme = theme
            }
        }
        tableView.enumerateAvailableRowViews { rowView, row in
            guard let themed = rowView as? ThemedTableRowView else { return }
            let itemID = pane.visibleItems.indices.contains(row) ? pane.visibleItems[row].id : nil
            let isMarked = itemID.map { pane.selectedIDs.contains($0) } ?? false
            themed.theme = theme
            themed.isActivePanel = isActivePanel
            themed.isMarkedItem = isMarked
            themed.isCalculatingSize = itemID.map { pane.calculatingSizeIDs.contains($0) } ?? false
            themed.updateShimmer()
            themed.needsDisplay = true
        }
    }
}
