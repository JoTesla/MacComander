import AppKit
import Foundation
import os
import QuickLookUI

/// Потокобезопасный `nonisolated` источник данных для `QLPreviewPanel` (Swift 6).
public final class QuickLookDataSource: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate, Sendable {
    private let itemsLock = OSAllocatedUnfairLock<[URL]>(initialState: [])

    public override init() {
        super.init()
    }

    public func updateItems(_ urls: [URL]) {
        itemsLock.withLock { $0 = urls }
    }

    public var currentItems: [URL] {
        itemsLock.withLock { $0 }
    }

    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        itemsLock.withLock { $0.count }
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let url: URL? = itemsLock.withLock { list in
            guard list.indices.contains(index) else { return nil }
            return list[index]
        }
        return url as NSURL?
    }
}

/// Контроллер управления общим окном macOS QuickLook (`QLPreviewPanel`).
@MainActor
public final class QuickLookController {
    public static let shared = QuickLookController()
    public let dataSource = QuickLookDataSource()

    private init() {}

    public func show(urls: [URL]) {
        dataSource.updateItems(urls)
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = dataSource
        panel.delegate = dataSource
        panel.reloadData()
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }
}
