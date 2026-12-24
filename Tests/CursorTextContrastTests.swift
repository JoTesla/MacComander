import AppKit
import CoreModels
@testable import MacComanderUI
import Testing

@Suite("Cursor Text Contrast Tests")
struct CursorTextContrastTests {
    @Test("Таблица 12 секторов цветового круга полная, симметричная и содержит классические пары")
    func colorWheelComplementaryTableIsSymmetric() {
        #expect(ColorWheelSector.allCases.count == 12)
        #expect(ColorWheelSector.complementaryTable.count == 12)
        for sector in ColorWheelSector.allCases {
            #expect(sector.opposite != sector)
            #expect(sector.opposite.opposite == sector)
        }
        #expect(ColorWheelSector.blue.opposite == .yellow)
        #expect(ColorWheelSector.azure.opposite == .orange)
        #expect(ColorWheelSector.cyan.opposite == .red)
        #expect(ColorWheelSector.violet.opposite == .chartreuse)
        #expect(ColorWheelSector.green.opposite == .magenta)
        #expect(ColorWheelSector.springGreen.opposite == .rose)
    }

    @Test("Синее название папки на синем курсоре macOS инвертируется в противоположный тёплый оттенок с высоким контрастом")
    func blueFolderOnBlueCursorInvertsToOppositeHue() {
        let folderBlue = RGBAColor(red: 0.07, green: 0.36, blue: 0.78, alpha: 1.0)
        let cursorBlue = RGBAColor(red: 0.0, green: 0.478, blue: 1.0, alpha: 1.0)
        let whitePanel = RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)

        let resolved = CursorTextContrastEngine.resolvedTextColor(
            text: folderBlue,
            cursorBackground: cursorBlue,
            panelBackground: whitePanel
        )
        let resolvedHSV = CursorTextContrastEngine.rgbToHSV(resolved)
        let cursorHSV = CursorTextContrastEngine.rgbToHSV(cursorBlue)
        let contrast = CursorTextContrastEngine.contrastRatio(resolved, cursorBlue)

        #expect(contrast >= 3.5)
        #expect(CursorTextContrastEngine.shortestHueDistance(resolvedHSV.hueDegrees, cursorHSV.hueDegrees) >= 120.0)
        let resolvedSector = ColorWheelSector.sector(forHueDegrees: resolvedHSV.hueDegrees)
        #expect(resolvedSector == .orange || resolvedSector == .yellow)
    }

    @Test("Смежные оттенки (голубой и фиолетовый) на синем курсоре также инвертируются в противоположный сектор")
    func cyanAndVioletTextOnBlueCursorInvert() {
        let cursorBlue = CursorTextContrastEngine.hsvToRGB(hueDegrees: 215, saturation: 1.0, value: 0.85)
        let cyanText = CursorTextContrastEngine.hsvToRGB(hueDegrees: 185, saturation: 0.85, value: 0.75)
        let violetText = CursorTextContrastEngine.hsvToRGB(hueDegrees: 270, saturation: 0.85, value: 0.75)
        let whitePanel = RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)

        let resolvedCyan = CursorTextContrastEngine.resolvedTextColor(
            text: cyanText,
            cursorBackground: cursorBlue,
            panelBackground: whitePanel
        )
        let resolvedViolet = CursorTextContrastEngine.resolvedTextColor(
            text: violetText,
            cursorBackground: cursorBlue,
            panelBackground: whitePanel
        )

        #expect(CursorTextContrastEngine.contrastRatio(resolvedCyan, cursorBlue) >= 3.5)
        #expect(CursorTextContrastEngine.contrastRatio(resolvedViolet, cursorBlue) >= 3.5)
        #expect(resolvedCyan != cyanText)
        #expect(resolvedViolet != violetText)
        #expect(ColorWheelSector.sector(forHueDegrees: CursorTextContrastEngine.rgbToHSV(resolvedCyan).hueDegrees) == .red)
        #expect(ColorWheelSector.sector(forHueDegrees: CursorTextContrastEngine.rgbToHSV(resolvedViolet).hueDegrees) == .chartreuse)
    }

    @Test("Контрастный несовпадающий цвет текста не изменяется")
    func alreadyContrastingTextIsPreserved() {
        let darkBlueCursor = RGBAColor(red: 0.05, green: 0.14, blue: 0.35, alpha: 1.0)
        let brightYellowText = RGBAColor(red: 0.98, green: 0.88, blue: 0.25, alpha: 1.0)
        let darkPanel = RGBAColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)

        let resolved = CursorTextContrastEngine.resolvedTextColor(
            text: brightYellowText,
            cursorBackground: darkBlueCursor,
            panelBackground: darkPanel
        )
        #expect(resolved == brightYellowText)

        let lightInactiveCursor = RGBAColor(red: 0.88, green: 0.89, blue: 0.91, alpha: 1.0)
        let deepBlueFolder = RGBAColor(red: 0.05, green: 0.24, blue: 0.62, alpha: 1.0)
        let whitePanel = RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)

        let resolvedInactive = CursorTextContrastEngine.resolvedTextColor(
            text: deepBlueFolder,
            cursorBackground: lightInactiveCursor,
            panelBackground: whitePanel
        )
        #expect(resolvedInactive == deepBlueFolder)
    }

    @Test("Полупрозрачный курсор корректно композитится с фоном панели")
    func translucentCursorCompositesWithPanelBackground() {
        let panelBg = RGBAColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let translucentWhite = RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.35)
        let composited = CursorTextContrastEngine.composite(translucentWhite, over: panelBg)

        #expect(abs(composited.red - 0.35) < 0.001)
        #expect(abs(composited.green - 0.35) < 0.001)
        #expect(abs(composited.blue - 0.35) < 0.001)
        #expect(composited.alpha == 1.0)

        let darkText = RGBAColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1.0)
        let resolved = CursorTextContrastEngine.resolvedTextColor(
            text: darkText,
            cursorBackground: translucentWhite,
            panelBackground: panelBg
        )
        #expect(CursorTextContrastEngine.relativeLuminance(of: resolved) > 0.7)
    }

    @Test("ThemedTableRowView автоматически меняет и восстанавливает цвет ячеек name и size при перемещении курсора")
    @MainActor
    func themedRowViewUpdatesAndRestoresCellColors() throws {
        var blueTheme = AppColorTheme.macComanderDarkGraphite
        blueTheme.windowBackground = RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        blueTheme.cardBackground = RGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        blueTheme.selectionBackground = RGBAColor(red: 0.0, green: 0.45, blue: 0.98, alpha: 1.0)

        let folderBlue = NSColor(srgbRed: 0.06, green: 0.35, blue: 0.80, alpha: 1.0)

        final class MockTableHandler: NSObject, NSTableViewDataSource, NSTableViewDelegate {
            let theme: AppColorTheme
            let folderBlue: NSColor
            var rowView: ThemedTableRowView?
            var nameField: NSTextField?
            var sizeField: NSTextField?

            init(theme: AppColorTheme, folderBlue: NSColor) {
                self.theme = theme
                self.folderBlue = folderBlue
            }

            func numberOfRows(in tableView: NSTableView) -> Int { 1 }

            func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
                let rv = ThemedTableRowView(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
                rv.theme = theme
                rv.isActivePanel = true
                rowView = rv
                return rv
            }

            func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
                guard let id = tableColumn?.identifier else { return nil }
                let cell = FileTableCellView(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
                let text = id.rawValue == "name" ? "System" : "<DIR>"
                let tf = NSTextField(labelWithString: text)
                tf.font = .systemFont(ofSize: id.rawValue == "name" ? 13 : 12)
                tf.textColor = folderBlue
                cell.addSubview(tf)
                cell.textField = tf
                cell.baseTextColor = folderBlue
                if id.rawValue == "name" {
                    cell.isNameColumn = true
                    cell.rawNameText = "System"
                    cell.quickFilterQuery = ""
                    nameField = tf
                } else {
                    sizeField = tf
                }
                return cell
            }
        }

        let tableView = NSTableView(frame: NSRect(x: 0, y: 0, width: 240, height: 44))
        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.width = 160
        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.width = 80
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(sizeCol)

        let handler = MockTableHandler(theme: blueTheme, folderBlue: folderBlue)
        tableView.dataSource = handler
        tableView.delegate = handler
        tableView.reloadData()
        tableView.layoutSubtreeIfNeeded()

        let rowView = try #require(handler.rowView ?? tableView.rowView(atRow: 0, makeIfNecessary: true) as? ThemedTableRowView)
        let nameField = try #require(handler.nameField)
        let sizeField = try #require(handler.sizeField)

        rowView.isSelected = true
        let selectedNameColor = (nameField.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?
            .usingColorSpace(.sRGB)
        let selectedSizeColor = sizeField.textColor?.usingColorSpace(.sRGB)
        let baseSRGB = folderBlue.usingColorSpace(.sRGB)

        #expect(selectedNameColor != nil)
        #expect(selectedSizeColor != nil)
        #expect(selectedNameColor != baseSRGB)
        #expect(selectedSizeColor != baseSRGB)

        if let sc = selectedNameColor {
            let resolvedRGBA = RGBAColor(red: sc.redComponent, green: sc.greenComponent, blue: sc.blueComponent, alpha: 1.0)
            let contrast = CursorTextContrastEngine.contrastRatio(resolvedRGBA, blueTheme.selectionBackground)
            #expect(contrast >= 3.5)
        }

        rowView.isSelected = false
        let restoredNameColor = (nameField.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?
            .usingColorSpace(.sRGB)
        let restoredSizeColor = sizeField.textColor?.usingColorSpace(.sRGB)
        #expect(restoredNameColor == baseSRGB)
        #expect(restoredSizeColor == baseSRGB)
    }
}
