import AppKit
import Foundation
@testable import MacComanderUI
import Testing

@Suite("Tab Middle-Click Close & Active Index Tests")
struct TabMiddleClickTests {

    @Test("TabMiddleClickHitTester точно определяет вкладку под курсором и отсекает клики вне полосы")
    func hitTesterMatchesExactTabFrame() {
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 28)
        let frames: [UUID: CGRect] = [
            id1: CGRect(x: 0, y: 2, width: 100, height: 24),
            id2: CGRect(x: 104, y: 2, width: 100, height: 24),
            id3: CGRect(x: 208, y: 2, width: 100, height: 24)
        ]

        #expect(TabMiddleClickHitTester.tabID(at: CGPoint(x: 50, y: 14), inBounds: bounds, tabFrames: frames) == id1)
        #expect(TabMiddleClickHitTester.tabID(at: CGPoint(x: 150, y: 14), inBounds: bounds, tabFrames: frames) == id2)
        #expect(TabMiddleClickHitTester.tabID(at: CGPoint(x: 260, y: 14), inBounds: bounds, tabFrames: frames) == id3)
        // Промежуток между вкладками и точка вне bounds
        #expect(TabMiddleClickHitTester.tabID(at: CGPoint(x: 102, y: 14), inBounds: bounds, tabFrames: frames) == nil)
        #expect(TabMiddleClickHitTester.tabID(at: CGPoint(x: 340, y: 14), inBounds: bounds, tabFrames: frames) == nil)
        #expect(TabMiddleClickHitTester.tabID(at: CGPoint(x: 50, y: -5), inBounds: bounds, tabFrames: frames) == nil)
    }

    @Test("MonitorView (isFlipped) в реальном NSWindow закрывает именно 2-ю и 3-ю вкладки и игнорирует drag между вкладками")
    @MainActor
    func monitorViewUsesFlippedWindowCoordinates() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        window.contentView = host

        let monitor = MiddleClickTabBarMonitor.MonitorView(frame: NSRect(x: 10, y: 150, width: 320, height: 28))
        monitor.isEnabled = true
        host.addSubview(monitor)
        #expect(monitor.isFlipped)

        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()
        monitor.framesProvider = {
            [
                id1: CGRect(x: 0, y: 2, width: 100, height: 24),
                id2: CGRect(x: 104, y: 2, width: 100, height: 24),
                id3: CGRect(x: 208, y: 2, width: 100, height: 24)
            ]
        }

        var closedIDs: [UUID] = []
        monitor.onMiddleClickTab = { closedIDs.append($0) }

        // Клик по 2-й вкладке (x=10+150=160, y=150+14=164 в координатах окна)
        let p2 = NSPoint(x: 160, y: 164)
        #expect(monitor.processMiddleClick(type: .otherMouseDown, locationInWindow: p2))
        #expect(monitor.processMiddleClick(type: .otherMouseUp, locationInWindow: p2))
        #expect(closedIDs == [id2])

        // Клик по 3-й вкладке (x=10+260=270, y=164)
        let p3 = NSPoint(x: 270, y: 164)
        #expect(monitor.processMiddleClick(type: .otherMouseDown, locationInWindow: p3))
        #expect(monitor.processMiddleClick(type: .otherMouseUp, locationInWindow: p3))
        #expect(closedIDs == [id2, id3])

        // Нажатие на 1-й, отпускание на 2-й — ничего не закрывает
        let p1 = NSPoint(x: 60, y: 164)
        #expect(monitor.processMiddleClick(type: .otherMouseDown, locationInWindow: p1))
        #expect(!monitor.processMiddleClick(type: .otherMouseUp, locationInWindow: p2))
        #expect(closedIDs == [id2, id3])

        // При отключённой настройке клики игнорируются
        monitor.isEnabled = false
        #expect(!monitor.processMiddleClick(type: .otherMouseDown, locationInWindow: p2))
        #expect(!monitor.processMiddleClick(type: .otherMouseUp, locationInWindow: p2))
        #expect(closedIDs == [id2, id3])
    }

    @Test("closeTab(id:) сохраняет активную вкладку при закрытии неактивной вкладки слева и справа")
    @MainActor
    func closeTabByIDPreservesActiveTab() {
        let dirA = URL(fileURLWithPath: "/tmp/mc-tab-a")
        let dirB = URL(fileURLWithPath: "/tmp/mc-tab-b")
        let dirC = URL(fileURLWithPath: "/tmp/mc-tab-c")
        let pane = FilePaneViewModel(initialURL: dirA)
        pane.addTab(url: dirB)
        pane.addTab(url: dirC)

        let idA = pane.tabs[0].id
        let idB = pane.tabs[1].id
        let idC = pane.tabs[2].id
        #expect(pane.activeTab.id == idC)
        #expect(pane.activeTabIndex == 2)

        // Закрытие первой (неактивной) вкладки A сдвигает activeTabIndex с 2 на 1, оставляя C активной
        pane.closeTab(id: idA)
        #expect(pane.tabs.map(\.id) == [idB, idC])
        #expect(pane.activeTab.id == idC)
        #expect(pane.activeTabIndex == 1)

        // Активируем B и закрываем неактивную правую C — B остаётся активной
        pane.selectTab(at: 0)
        #expect(pane.activeTab.id == idB)
        pane.closeTab(id: idC)
        #expect(pane.tabs.map(\.id) == [idB])
        #expect(pane.activeTab.id == idB)
        #expect(pane.activeTabIndex == 0)
    }
}
