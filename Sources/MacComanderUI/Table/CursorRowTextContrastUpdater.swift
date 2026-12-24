import AppKit
import CoreModels

/// Ячейка таблицы с кэшированным исходным цветом текста для пересчёта контраста под курсором.
@MainActor
final class FileTableCellView: NSTableCellView {
    var baseTextColor: NSColor?
    var isNameColumn: Bool = false
    var rawNameText: String = ""
    var quickFilterQuery: String = ""
}

/// Синхронизация контрастного/инвертированного цвета текста для строки под курсором и карточек.
@MainActor
enum CursorRowTextContrastUpdater {
    static func rgbaColor(from color: NSColor, appearance: NSAppearance) -> RGBAColor {
        var resolved = RGBAColor(red: 0, green: 0, blue: 0, alpha: 1)
        appearance.performAsCurrentDrawingAppearance {
            let converted = color.usingColorSpace(.sRGB) ?? color.usingColorSpace(.deviceRGB)
            if let c = converted {
                resolved = RGBAColor(
                    red: Double(c.redComponent),
                    green: Double(c.greenComponent),
                    blue: Double(c.blueComponent),
                    alpha: Double(c.alphaComponent)
                )
            }
        }
        return resolved
    }

    static func cursorBackgroundColor(
        theme: AppColorTheme,
        isActivePanel: Bool,
        appearance: NSAppearance
    ) -> (cursor: RGBAColor, panel: RGBAColor) {
        if theme.isAdaptiveSystemDefault {
            let panel = rgbaColor(from: .windowBackgroundColor, appearance: appearance)
            if isActivePanel {
                let primary = rgbaColor(from: .selectedContentBackgroundColor, appearance: appearance)
                let cursor = primary.alpha <= 0.01
                    ? rgbaColor(from: .controlAccentColor, appearance: appearance)
                    : primary
                return (cursor, panel)
            } else {
                let inactive = rgbaColor(from: .unemphasizedSelectedContentBackgroundColor, appearance: appearance)
                return (inactive, panel)
            }
        }

        let panel = CursorTextContrastEngine.composite(theme.cardBackground, over: theme.windowBackground)
        let raw = theme.selectionBackground
        let alpha = isActivePanel ? (raw.alpha < 0.45 ? 0.65 : raw.alpha) : 0.35
        let cursor = RGBAColor(red: raw.red, green: raw.green, blue: raw.blue, alpha: alpha)
        return (cursor, panel)
    }

    static func resolvedColor(
        baseColor: NSColor,
        theme: AppColorTheme,
        isActivePanel: Bool,
        appearance: NSAppearance
    ) -> NSColor {
        let baseRGBA = rgbaColor(from: baseColor, appearance: appearance)
        let backgrounds = cursorBackgroundColor(theme: theme, isActivePanel: isActivePanel, appearance: appearance)
        let resolved = CursorTextContrastEngine.resolvedTextColor(
            text: baseRGBA,
            cursorBackground: backgrounds.cursor,
            panelBackground: backgrounds.panel
        )
        return resolved.nsColor
    }

    static func refresh(rowView: ThemedTableRowView) {
        let hasCursorFill = rowView.isSelected && (!rowView.theme.isAdaptiveSystemDefault || rowView.isActivePanel)
        for col in 0..<rowView.numberOfColumns {
            guard let cell = rowView.view(atColumn: col) as? FileTableCellView,
                  let tf = cell.textField,
                  tf.currentEditor() == nil,
                  let baseColor = cell.baseTextColor else {
                continue
            }
            let displayColor = hasCursorFill
                ? resolvedColor(
                    baseColor: baseColor,
                    theme: rowView.theme,
                    isActivePanel: rowView.isActivePanel,
                    appearance: rowView.effectiveAppearance
                )
                : baseColor
            tf.textColor = displayColor
            if cell.isNameColumn {
                tf.attributedStringValue = CommanderTableView.highlightedName(
                    cell.rawNameText,
                    query: cell.quickFilterQuery,
                    baseColor: displayColor,
                    font: tf.font ?? .systemFont(ofSize: 13)
                )
            }
        }
    }

    static func refreshRow(at row: Int, in tableView: NSTableView) {
        guard row >= 0, row < tableView.numberOfRows,
              let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) as? ThemedTableRowView else {
            return
        }
        refresh(rowView: rowView)
    }
}
