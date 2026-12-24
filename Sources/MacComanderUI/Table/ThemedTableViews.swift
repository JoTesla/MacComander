import AppKit
import CoreModels

/// Тематизированная строка `NSTableView` с поддержкой курсора активной/неактивной панели и отмеченных элементов.
public final class ThemedTableRowView: NSTableRowView {
    public var theme: AppColorTheme = .macComanderAdaptive {
        didSet {
            if oldValue != theme { CursorRowTextContrastUpdater.refresh(rowView: self) }
        }
    }
    public var isActivePanel: Bool = true {
        didSet {
            if oldValue != isActivePanel { CursorRowTextContrastUpdater.refresh(rowView: self) }
        }
    }
    public var isMarkedItem: Bool = false
    public var isCalculatingSize: Bool = false
    public var sizeBarFraction: CGFloat = 0 {
        didSet {
            if abs(oldValue - sizeBarFraction) > 0.001 { needsDisplay = true }
        }
    }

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
        sizeBarFraction = 0
        RowProgressShimmer.update(on: self, isActive: false, accentColor: .controlAccentColor)
    }

    public override var isSelected: Bool {
        didSet {
            if oldValue != isSelected { CursorRowTextContrastUpdater.refresh(rowView: self) }
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        CursorRowTextContrastUpdater.refresh(rowView: self)
    }

    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if isSelected { CursorRowTextContrastUpdater.refresh(rowView: self) }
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
            if !isSelected && sizeBarFraction > 0.001 {
                drawSizeBar()
            }
            return
        }
        if sizeBarFraction > 0.001 {
            drawSizeBar()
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

    private func drawSizeBar() {
        let clamped = min(max(sizeBarFraction, 0), 1)
        let width = max(2, (bounds.width - 4) * clamped)
        let barRect = NSRect(x: 2, y: 1, width: width, height: max(1, bounds.height - 2))
        let baseAccent = theme.isAdaptiveSystemDefault ? NSColor.controlAccentColor : theme.accentColor.nsColor
        let barColor: NSColor
        if clamped < 0.5 {
            barColor = baseAccent.blended(withFraction: clamped * 1.4, of: .systemOrange) ?? baseAccent
        } else {
            barColor = NSColor.systemOrange.blended(withFraction: (clamped - 0.5) * 2.0, of: .systemRed) ?? .systemRed
        }
        let opacity = 0.15 + 0.07 * clamped
        barColor.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: barRect, xRadius: 3, yRadius: 3).fill()
    }
}

/// Вспомогательные методы конфигурации и синхронизации темы таблицы.
@MainActor
public enum ThemedTableViews {
    private static func columnTitle(for id: String) -> String? {
        switch id {
        case "name": return L10n.t("table.col.name", "Имя")
        case "extension": return L10n.t("table.col.extension", "Расш.")
        case "size": return L10n.t("table.col.size", "Размер")
        case "modificationDate": return L10n.t("table.col.modified", "Дата изменения")
        case "permissions": return L10n.t("table.col.permissions", "Права")
        default: return nil
        }
    }

    public static func configureColumns(on tableView: NSTableView) {
        let columns: [(String, CGFloat, CGFloat)] = [
            ("name", 260, 120), ("extension", 70, 50), ("size", 90, 70),
            ("modificationDate", 130, 100), ("permissions", 96, 80)
        ]
        for (id, width, minWidth) in columns {
            let title = columnTitle(for: id) ?? id
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title; column.width = width; column.minWidth = minWidth
            column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            column.headerCell = ThemedTableHeaderCell(textCell: title)
            tableView.addTableColumn(column)
        }
    }

    /// Вычисляет доли размера (`0...1`) относительно самого крупного элемента видимого списка.
    public static func sizeBarFractions(for items: [FileItem], enabled: Bool) -> [FileItem.ID: CGFloat] {
        guard enabled else { return [:] }
        var maxBytes: Int64 = 0
        for item in items where !item.isParentEntry {
            if let size = item.size, size > maxBytes {
                maxBytes = size
            }
        }
        guard maxBytes > 0 else { return [:] }
        var result: [FileItem.ID: CGFloat] = [:]
        for item in items where !item.isParentEntry {
            if let size = item.size, size > 0 {
                result[item.id] = min(1, CGFloat(size) / CGFloat(maxBytes))
            }
        }
        return result
    }

    public static func configureRowView(
        _ rowView: ThemedTableRowView, item: FileItem?, theme: AppColorTheme,
        isActivePanel: Bool, isMarked: Bool, isCalculating: Bool, sizeBarFraction: CGFloat
    ) {
        rowView.theme = theme
        rowView.isActivePanel = isActivePanel
        rowView.isMarkedItem = isMarked && item != nil
        rowView.isCalculatingSize = isCalculating && item != nil
        rowView.sizeBarFraction = sizeBarFraction
        rowView.updateShimmer()
    }

    public static func applyTheme(
        _ theme: AppColorTheme, isActivePanel: Bool, to scrollView: NSScrollView,
        tableView: NSTableView, pane: FilePaneViewModel
    ) {
        let appearance = theme.preferredNSAppearance
        if scrollView.appearance !== appearance { scrollView.appearance = appearance }
        if tableView.appearance !== appearance { tableView.appearance = appearance }

        if let header = tableView.headerView as? ThemedTableHeaderView {
            header.theme = theme
            header.needsDisplay = true
        }
        for column in tableView.tableColumns {
            if let localized = columnTitle(for: column.identifier.rawValue) {
                column.title = localized; column.headerCell.stringValue = localized
            }
            if let cell = column.headerCell as? ThemedTableHeaderCell { cell.theme = theme }
        }
        ThemedTableHeaderView.syncSortIndicator(sortDescriptor: pane.sortDescriptor, on: tableView)
        let visibleItems = pane.visibleItems
        let fractions = sizeBarFractions(for: visibleItems, enabled: pane.autoCalculateFolderSizes)
        tableView.enumerateAvailableRowViews { rowView, row in
            guard let themed = rowView as? ThemedTableRowView else { return }
            let item = visibleItems.indices.contains(row) ? visibleItems[row] : nil
            let itemID = item?.id
            configureRowView(
                themed,
                item: item,
                theme: theme,
                isActivePanel: isActivePanel,
                isMarked: itemID.map { pane.selectedIDs.contains($0) } ?? false,
                isCalculating: itemID.map { pane.calculatingSizeIDs.contains($0) } ?? false,
                sizeBarFraction: itemID.flatMap { fractions[$0] } ?? 0
            )
            themed.needsDisplay = true
        }
    }
}
