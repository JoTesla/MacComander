import AppKit
import CoreModels
import SwiftUI
import Testing
@testable import MacComanderUI

@Suite("Темизация диалоговых окон (sheet) по AppColorTheme")
@MainActor
struct SheetThemeStylingTests {
    private func makeCustomTheme(id: String, isDark: Bool, windowHex: String) -> AppColorTheme {
        let base = AppColorTheme.solarizedDark
        let bg = RGBAColor(hex: windowHex)!
        return AppColorTheme(
            id: id,
            name: id,
            source: .builtin,
            isDark: isDark,
            windowBackground: bg,
            cardBackground: bg,
            elevatedBackground: bg,
            primaryText: isDark ? RGBAColor(hex: "#F2F6FA")! : RGBAColor(hex: "#181C22")!,
            secondaryText: isDark ? RGBAColor(hex: "#9FB0C2")! : RGBAColor(hex: "#58606E")!,
            accentColor: RGBAColor(hex: "#2AA198")!,
            selectionBackground: RGBAColor(hex: "#2AA19840")!,
            borderColor: RGBAColor(hex: "#3A5A60")!,
            fileColors: base.fileColors,
            syntax: base.syntax,
            terminal: base.terminal
        )
    }

    private func hostInWindow<V: View>(_ rootView: V) async throws -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 460, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: rootView)
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        return window
    }

    @Test("Контрастный цвет текста кнопок подбирается по яркости акцента")
    func contrastingForegroundForAccentColors() {
        let darkAccent = RGBAColor(red: 0.10, green: 0.35, blue: 0.35)
        let brightAccent = RGBAColor(red: 0.95, green: 0.85, blue: 0.25)

        #expect(ThemedSheetButtonStyle.relativeLuminance(of: darkAccent) < 0.58)
        #expect(ThemedSheetButtonStyle.relativeLuminance(of: brightAccent) > 0.58)
        #expect(ThemedSheetButtonStyle.contrastingForegroundColor(for: darkAccent) == .white)
        #expect(
            ThemedSheetButtonStyle.contrastingForegroundColor(for: brightAccent)
                == Color(red: 0.08, green: 0.09, blue: 0.10)
        )
    }

    @Test("macComanderSheetStyle красит NSWindow в тёмную, светлую и адаптивную темы")
    func sheetModifierAppliesWindowAppearanceAndBackground() async throws {
        let tealDark = makeCustomTheme(id: "test.teal.dark", isDark: true, windowHex: "#144747")
        let darkWindow = try await hostInWindow(
            MaskSelectionSheetView(
                isSelecting: true,
                pattern: .constant("*.*"),
                onCancel: {},
                onApply: {}
            )
            .macComanderSheetStyle(tealDark)
        )
        defer { darkWindow.close() }
        #expect(darkWindow.appearance?.name == .darkAqua)
        #expect(darkWindow.backgroundColor == tealDark.windowBackground.nsColor)
        #expect(darkWindow.titlebarAppearsTransparent == true)

        let lightTheme = makeCustomTheme(id: "test.light", isDark: false, windowHex: "#F4F6F9")
        let lightWindow = try await hostInWindow(
            MaskSelectionSheetView(
                isSelecting: false,
                pattern: .constant("*.txt"),
                onCancel: {},
                onApply: {}
            )
            .macComanderSheetStyle(lightTheme)
        )
        defer { lightWindow.close() }
        #expect(lightWindow.appearance?.name == .aqua)
        #expect(lightWindow.backgroundColor == lightTheme.windowBackground.nsColor)
        #expect(lightWindow.titlebarAppearsTransparent == true)

        let adaptiveWindow = try await hostInWindow(
            MaskSelectionSheetView(
                isSelecting: true,
                pattern: .constant("*"),
                onCancel: {},
                onApply: {}
            )
            .macComanderSheetStyle(.macComanderAdaptive)
        )
        defer { adaptiveWindow.close() }
        #expect(adaptiveWindow.backgroundColor == NSColor.windowBackgroundColor)
        #expect(adaptiveWindow.titlebarAppearsTransparent == false)
    }

    @Test("OperationDialogsView в macComanderSheetStyle применяет фон окна текущей темы")
    func operationDialogWindowGetsThemeBackground() async throws {
        let suite = "MacComanderSheetThemeTest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let workspace = WorkspaceViewModel(defaults: defaults, loadInitialData: false)
        let coordinator = OperationsCoordinator(workspace: workspace)
        let tealDark = makeCustomTheme(id: "test.ops.teal", isDark: true, windowHex: "#123C3C")

        let window = try await hostInWindow(
            OperationDialogsView(coordinator: coordinator, dialog: .createDirectory)
                .macComanderSheetStyle(tealDark)
        )
        defer { window.close() }
        #expect(window.appearance?.name == .darkAqua)
        #expect(window.backgroundColor == tealDark.windowBackground.nsColor)
    }
}
