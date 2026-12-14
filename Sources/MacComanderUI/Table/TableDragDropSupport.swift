import AppKit
import CoreModels

/// Вспомогательная фабрика ячеек и обработчики Drag-and-Drop для `FileTableViewRepresentable`.
@MainActor
enum TableDragDropSupport {
    static func makeCell(identifier: NSUserInterfaceItemIdentifier, fontSize: CGFloat) -> NSTableCellView {
        let cell = NSTableCellView()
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

    static func pasteboardWriter(for item: FileItem) -> (any NSPasteboardWriting)? {
        guard !item.isParentEntry, case .local(let url) = item.location else { return nil }
        return url as NSURL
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
