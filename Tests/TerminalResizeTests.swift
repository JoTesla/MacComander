import AppKit
import Foundation
import Testing
@testable import MacComanderUI

@Suite("Ресайз встроенного терминала по высоте")
@MainActor
struct TerminalResizeTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.maccomander.tests.terminalResize.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test("Ограничение высоты в диапазоне от минимума до половины окна")
    func clampRespectsMinAndHalfWindow() {
        #expect(TerminalHeightController.maxAllowedHeight(forWindowHeight: 1000) == 500)
        #expect(TerminalHeightController.maxAllowedHeight(forWindowHeight: 200) == TerminalHeightController.minHeight)

        #expect(TerminalHeightController.clampHeight(80, windowHeight: 1000) == TerminalHeightController.minHeight)
        #expect(TerminalHeightController.clampHeight(650, windowHeight: 1000) == 500)
        #expect(TerminalHeightController.clampHeight(320, windowHeight: 1000) == 320)
    }

    @Test("Перетаскивание меняет высоту и сохраняет ее между запусками")
    func dragResizesAndPersistsHeight() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = TerminalHeightController(userDefaults: defaults)
        controller.updateWindowHeight(900)
        #expect(controller.height == TerminalHeightController.defaultHeight)

        controller.beginResize()
        controller.updateResize(deltaY: 160)
        #expect(controller.height == 350)

        controller.updateResize(deltaY: 500)
        #expect(controller.height == 450)
        controller.endResize()

        let reloaded = TerminalHeightController(userDefaults: defaults)
        #expect(reloaded.height == 450)
    }

    @Test("Уменьшение окна поджимает высоту терминала до половины новой высоты")
    func shrinkingWindowClampsTerminalHeight() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = TerminalHeightController(userDefaults: defaults)
        controller.updateWindowHeight(1000)
        controller.beginResize()
        controller.updateResize(deltaY: 290)
        controller.endResize()
        #expect(controller.height == 480)

        controller.updateWindowHeight(700)
        #expect(controller.height == 350)
    }

    @Test("Двойной клик переключает высоту между максимумом и значением по умолчанию")
    func doubleClickTogglesExpandedHeight() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = TerminalHeightController(userDefaults: defaults)
        controller.updateWindowHeight(800)

        controller.toggleExpandedHeight()
        #expect(controller.height == 400)

        controller.toggleExpandedHeight()
        #expect(controller.height == TerminalHeightController.defaultHeight)
    }

    @Test("Ручка перетаскивания не двигает окно и запрещает mouseDownCanMoveWindow")
    func handlePreventsWindowDrag() {
        let handle = TerminalResizeHandle.HandleNSView()
        #expect(handle.mouseDownCanMoveWindow == false)
    }
}
