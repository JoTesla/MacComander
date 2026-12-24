import AppKit
import CoreModels

/// Элемент `NSCollectionViewItem` для режимов «Список» (`.brief`) и «Папки» (`.icons`).
@MainActor
final class FileGridCollectionItem: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("FileGridCollectionItem")

    private let cardView = NSView()
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")

    private var currentMode: PaneViewMode = .icons
    private var iconWidthConstraint: NSLayoutConstraint?
    private var iconHeightConstraint: NSLayoutConstraint?
    private var briefConstraints: [NSLayoutConstraint] = []
    private var iconsConstraints: [NSLayoutConstraint] = []

    var onSingleClick: ((Bool, Bool) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onBeginDrag: ((NSEvent) -> Void)?
    private var dragStartPoint: NSPoint?

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 110))
        root.wantsLayer = true

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 7
        cardView.layer?.masksToBounds = true
        root.addSubview(cardView)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        cardView.addSubview(iconView)

        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.drawsBackground = false
        titleField.isBordered = false
        cardView.addSubview(titleField)

        let w = iconView.widthAnchor.constraint(equalToConstant: 72)
        let h = iconView.heightAnchor.constraint(equalToConstant: 72)
        iconWidthConstraint = w
        iconHeightConstraint = h

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 1),
            cardView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -1),
            cardView.topAnchor.constraint(equalTo: root.topAnchor, constant: 1),
            cardView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -1),
            w, h
        ])

        briefConstraints = [
            iconView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            titleField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleField.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
            titleField.centerYAnchor.constraint(equalTo: cardView.centerYAnchor)
        ]

        iconsConstraints = [
            iconView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 6),
            iconView.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            titleField.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
            titleField.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 4),
            titleField.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -4),
            titleField.bottomAnchor.constraint(lessThanOrEqualTo: cardView.bottomAnchor, constant: -4)
        ]

        NSLayoutConstraint.activate(iconsConstraints)
        self.view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        RowProgressShimmer.layout(on: cardView)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        dragStartPoint = nil
        RowProgressShimmer.update(on: cardView, isActive: false, accentColor: .controlAccentColor)
    }

    override func mouseDown(with event: NSEvent) {
        if let cv = collectionView, let win = cv.window, win.firstResponder !== cv {
            _ = win.makeFirstResponder(cv)
        }
        let isCommand = event.modifierFlags.contains(.command)
        let isShift = event.modifierFlags.contains(.shift)
        dragStartPoint = (!isCommand && !isShift && event.clickCount == 1)
            ? view.convert(event.locationInWindow, from: nil)
            : nil
        onSingleClick?(isCommand, isShift)
        if event.clickCount >= 2 {
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStartPoint else { return }
        let current = view.convert(event.locationInWindow, from: nil)
        if hypot(current.x - start.x, current.y - start.y) >= 4 {
            dragStartPoint = nil
            onBeginDrag?(event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragStartPoint = nil
    }

    func configure(
        item: FileItem,
        mode: PaneViewMode,
        scale: InterfaceScale,
        iconsSize: Int,
        isCursor: Bool,
        isSelectedItem: Bool,
        isActivePanel: Bool,
        quickFilter: String,
        theme: AppColorTheme,
        isCalculatingSize: Bool = false
    ) {
        if currentMode != mode {
            currentMode = mode
            NSLayoutConstraint.deactivate(mode == .brief ? iconsConstraints : briefConstraints)
            NSLayoutConstraint.activate(mode == .brief ? briefConstraints : iconsConstraints)
        }

        let targetIconSize = mode == .brief ? scale.iconSize : CGFloat(iconsSize)
        iconWidthConstraint?.constant = targetIconSize
        iconHeightConstraint?.constant = targetIconSize
        iconView.image = FileIconCache.shared.icon(for: item, size: targetIconSize)

        let rawColor = FileTableCellFactory.textColor(for: item, isSelected: isSelectedItem, theme: theme)
        let baseColor = isCursor
            ? CursorRowTextContrastUpdater.resolvedColor(
                baseColor: rawColor,
                theme: theme,
                isActivePanel: isActivePanel,
                appearance: view.effectiveAppearance
            )
            : rawColor

        let fontSize = mode == .brief ? CGFloat(scale.fontSize) : CGFloat(max(11, scale.fontSize - 1))
        let font = NSFont.systemFont(ofSize: fontSize, weight: item.isDirectory ? .medium : .regular)

        if mode == .brief {
            titleField.alignment = .left
            titleField.usesSingleLineMode = true
            titleField.maximumNumberOfLines = 1
            titleField.lineBreakMode = .byTruncatingTail
            titleField.cell?.wraps = false
            titleField.cell?.isScrollable = false
            titleField.cell?.truncatesLastVisibleLine = true
            titleField.attributedStringValue = CommanderTableView.highlightedName(
                item.name,
                query: quickFilter,
                baseColor: baseColor,
                font: font
            )
        } else {
            titleField.alignment = .center
            titleField.usesSingleLineMode = false
            titleField.maximumNumberOfLines = 2
            titleField.lineBreakMode = .byTruncatingMiddle
            titleField.cell?.wraps = true
            titleField.cell?.isScrollable = false
            titleField.cell?.truncatesLastVisibleLine = true
            titleField.attributedStringValue = CommanderTableView.highlightedName(
                item.name,
                query: quickFilter,
                baseColor: baseColor,
                font: font,
                alignment: .center,
                lineBreakMode: .byTruncatingMiddle
            )
        }

        titleField.toolTip = item.name

        if isCursor {
            if theme.isAdaptiveSystemDefault {
                cardView.layer?.backgroundColor = (isActivePanel ? NSColor.controlAccentColor : NSColor.unemphasizedSelectedContentBackgroundColor).cgColor
                cardView.layer?.borderWidth = 0
            } else {
                let rawSelection = theme.selectionBackground.nsColor
                let activeSelection = rawSelection.alphaComponent < 0.45 ? rawSelection.withAlphaComponent(0.65) : rawSelection
                cardView.layer?.backgroundColor = (isActivePanel ? activeSelection : rawSelection.withAlphaComponent(0.35)).cgColor
                cardView.layer?.borderColor = (isActivePanel ? theme.accentColor.nsColor : NSColor.clear).cgColor
                cardView.layer?.borderWidth = isActivePanel ? 1 : 0
            }
        } else if isSelectedItem {
            let markedColor = theme.isAdaptiveSystemDefault ? NSColor.systemOrange : theme.accentColor.nsColor
            cardView.layer?.backgroundColor = markedColor.withAlphaComponent(0.16).cgColor
            cardView.layer?.borderWidth = 0
        } else {
            cardView.layer?.backgroundColor = NSColor.clear.cgColor
            cardView.layer?.borderWidth = 0
        }
        let shimmerColor = theme.isAdaptiveSystemDefault ? NSColor.controlAccentColor : theme.accentColor.nsColor
        RowProgressShimmer.update(on: cardView, isActive: isCalculatingSize, accentColor: shimmerColor)
    }
}
