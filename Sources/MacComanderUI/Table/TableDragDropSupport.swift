import AppKit
import CoreModels

/// Вспомогательная фабрика ячеек и обработчики Drag-and-Drop для `FileTableViewRepresentable`.
@MainActor
enum TableDragDropSupport {
    static func makeCell(identifier: NSUserInterfaceItemIdentifier, fontSize: CGFloat) -> NSTableCellView {
        let cell = FileTableCellView(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        cell.autoresizingMask = [.width, .height]
        cell.identifier = identifier
        cell.clipsToBounds = true
        let tf = NSTextField(labelWithString: "")
        tf.usesSingleLineMode = true
        tf.maximumNumberOfLines = 1
        tf.lineBreakMode = .byTruncatingTail
        tf.cell?.wraps = false
        tf.cell?.isScrollable = false
        tf.cell?.truncatesLastVisibleLine = true
        tf.cell?.lineBreakMode = .byTruncatingTail
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tf.setContentCompressionResistancePriority(.required, for: .vertical)
        tf.setContentHuggingPriority(.required, for: .vertical)
        tf.font = NSFont.systemFont(ofSize: fontSize)
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf

        if identifier.rawValue == "name" {
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(iv)
            cell.imageView = iv
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 20),
                iv.heightAnchor.constraint(equalToConstant: 20),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        } else {
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        return cell
    }

    static let localDragMask: NSDragOperation = [.copy, .move, .generic]
    static let externalDragMask: NSDragOperation = [.copy, .move, .link, .generic]

    static func pasteboardWriter(for item: FileItem) -> (any NSPasteboardWriting)? {
        guard !item.isParentEntry, case .local(let url) = item.location else { return nil }
        return url.standardizedFileURL as NSURL
    }

    static func dragURLs(
        forInitiatingRow row: Int,
        visibleItems: [FileItem],
        selectedIDs: Set<String>
    ) -> [URL] {
        guard visibleItems.indices.contains(row) else { return [] }
        let initiated = visibleItems[row]
        guard !initiated.isParentEntry else { return [] }
        if selectedIDs.contains(initiated.id) {
            return visibleItems.compactMap { item in
                guard !item.isParentEntry,
                      selectedIDs.contains(item.id),
                      case .local(let url) = item.location else { return nil }
                return url.standardizedFileURL
            }
        }
        guard case .local(let url) = initiated.location else { return [] }
        return [url.standardizedFileURL]
    }

    static func populatePasteboard(_ pasteboard: NSPasteboard, with urls: [URL]) {
        guard !urls.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0.standardizedFileURL as NSURL })
    }

    static func makeDraggingItems(for urls: [URL], at point: NSPoint) -> [NSDraggingItem] {
        urls.enumerated().map { index, url in
            let stdURL = url.standardizedFileURL
            let item = NSDraggingItem(pasteboardWriter: stdURL as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: stdURL.path)
            icon.size = NSSize(width: 32, height: 32)
            let offset = CGFloat(min(index, 4)) * 4
            item.setDraggingFrame(
                NSRect(x: point.x - 16 + offset, y: point.y - 16 - offset, width: 32, height: 32),
                contents: icon
            )
            return item
        }
    }

    static func validateDrop(_ tableView: NSTableView) -> NSDragOperation {
        let isCopy = NSEvent.modifierFlags.contains(.option)
        tableView.setDropRow(-1, dropOperation: .on)
        return isCopy ? .copy : .move
    }

    static func droppedURLs(from info: any NSDraggingInfo) -> [URL] {
        let objects = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return (objects as? [URL]) ?? []
    }
}
