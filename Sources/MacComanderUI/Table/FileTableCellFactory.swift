import AppKit
import CoreModels

/// Фабрика и обновление ячеек `NSTableView` с поддержкой активной темы `AppColorTheme`.
@MainActor
enum FileTableCellFactory {
    private static let colorEngine = FileColorEngine()
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yy HH:mm"
        return f
    }()

    static func makeOrConfigureCell(
        tableView: NSTableView,
        owner: AnyObject,
        tableColumn: NSTableColumn,
        item: FileItem,
        isSelected: Bool,
        isCursor: Bool = false,
        isActivePanel: Bool = true,
        scale: InterfaceScale,
        quickFilterText: String,
        theme: AppColorTheme
    ) -> NSTableCellView {
        let id = tableColumn.identifier
        let fontSize = scale.fontSize
        let cell = (tableView.makeView(withIdentifier: id, owner: owner) as? NSTableCellView)
            ?? TableDragDropSupport.makeCell(identifier: id, fontSize: fontSize)
        let font: NSFont = (id.rawValue == "permissions" || id.rawValue == "size")
            ? .monospacedDigitSystemFont(ofSize: max(10, fontSize - 1), weight: isSelected ? .semibold : .regular)
            : .systemFont(ofSize: fontSize, weight: isSelected ? .semibold : .regular)
        let baseColor = textColor(for: item, isSelected: isSelected, theme: theme)
        let hasCursorFill = isCursor && (!theme.isAdaptiveSystemDefault || isActivePanel)
        let color = hasCursorFill
            ? CursorRowTextContrastUpdater.resolvedColor(
                baseColor: baseColor,
                theme: theme,
                isActivePanel: isActivePanel,
                appearance: tableView.effectiveAppearance
            )
            : baseColor
        if let contrastCell = cell as? FileTableCellView {
            contrastCell.baseTextColor = baseColor
            contrastCell.isNameColumn = (id.rawValue == "name")
            contrastCell.rawNameText = item.name
            contrastCell.quickFilterQuery = quickFilterText
        }
        cell.clipsToBounds = true
        if let tf = cell.textField {
            tf.font = font
            tf.textColor = color
            tf.usesSingleLineMode = true
            tf.maximumNumberOfLines = 1
            tf.lineBreakMode = .byTruncatingTail
            tf.cell?.wraps = false
            tf.cell?.isScrollable = false
            tf.cell?.truncatesLastVisibleLine = true
            tf.cell?.lineBreakMode = .byTruncatingTail
        }
        switch id.rawValue {
        case "name":
            cell.textField?.attributedStringValue = CommanderTableView.highlightedName(
                item.name,
                query: quickFilterText,
                baseColor: color,
                font: font
            )
            cell.textField?.toolTip = item.name
            cell.imageView?.image = FileIconCache.shared.icon(for: item, size: scale.iconSize)
        case "extension":
            cell.textField?.stringValue = item.fileExtension
        case "size":
            cell.textField?.stringValue = item.formattedSize
            cell.textField?.alignment = .right
        case "modificationDate":
            cell.textField?.stringValue = item.isParentEntry ? "" : dateFormatter.string(from: item.modificationDate)
        case "permissions":
            cell.textField?.stringValue = item.isParentEntry ? "" : item.permissions.symbolicString
        default:
            cell.textField?.stringValue = ""
        }
        return cell
    }

    static func textColor(for item: FileItem, isSelected: Bool, theme: AppColorTheme) -> NSColor {
        if isSelected { return .systemRed }
        if theme.isAdaptiveSystemDefault {
            return colorEngine.adaptiveColor(for: item).dynamicNSColor
        }
        let category = colorEngine.category(for: item)
        return theme.fileColors.color(for: category).nsColor
    }
}
