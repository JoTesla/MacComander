import CoreModels
import SwiftUI

/// Встроенный терминал с поддержкой режима без внешней рамки (для вкладок нижней панели).
public struct EmbeddedTerminalView: View {
    @ObservedObject var session: PTYTerminalSession
    @StateObject private var heightController = TerminalHeightController()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    let syncURL: URL?
    let scale: InterfaceScale
    let isRemotePanelActive: Bool
    let showOuterChrome: Bool
    let onClose: () -> Void

    public init(
        session: PTYTerminalSession,
        syncURL: URL?,
        scale: InterfaceScale,
        isRemotePanelActive: Bool = false,
        showOuterChrome: Bool = true,
        onClose: @escaping () -> Void
    ) {
        self.session = session
        self.syncURL = syncURL
        self.scale = scale
        self.isRemotePanelActive = isRemotePanelActive
        self.showOuterChrome = showOuterChrome
        self.onClose = onClose
    }

    private var terminalFontSize: CGFloat { max(11, scale.fontSize - 1) }

    public var body: some View {
        Group {
            if showOuterChrome {
                terminalBody
                    .frame(height: heightController.height)
                    .surfaceCard(isActive: true)
            } else {
                terminalBody
            }
        }
        .onAppear {
            applyDisplayTheme()
            session.startIfNeeded(initialDirectory: syncURL)
            session.preloadCompletionData()
            session.requestInputFocus()
        }
        .onChange(of: colorScheme) { _, _ in applyDisplayTheme() }
        .onChange(of: appTheme.id) { _, _ in applyDisplayTheme() }
        .onChange(of: terminalFontSize) { _, _ in applyDisplayTheme() }
    }

    private var terminalBody: some View {
        VStack(spacing: 0) {
            if showOuterChrome {
                TerminalResizeHandle(
                    controller: heightController,
                    pillColor: appTheme.isAdaptiveSystemDefault ? .tertiaryLabelColor : appTheme.secondaryText.nsColor
                )
                .frame(height: 10)
                headerBar
                Divider()
            }
            outputArea
            if !session.completions.isEmpty {
                TerminalSuggestionsBar(
                    items: session.completions,
                    selectedIndex: session.selectedCompletionIndex,
                    fontSize: terminalFontSize,
                    onSelect: { session.applyCompletionItem($0) }
                )
            }
            Divider()
            inputRow
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Label(L10n.t("terminal.title", "Терминал (/bin/zsh)"), systemImage: "terminal")
                .font(.system(size: terminalFontSize, weight: .semibold))
                .foregroundStyle(appTheme.resolvedPrimaryText)
            Text(TabAndTerminalTitleFormatter.terminalHeaderSubtitle(for: syncURL, isRemotePanelActive: isRemotePanelActive))
                .font(.system(size: max(10, terminalFontSize - 1), design: .monospaced))
                .foregroundStyle(appTheme.resolvedSecondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(L10n.t("common.close", "Закрыть"), action: onClose)
                .buttonStyle(.borderless)
                .font(.system(size: terminalFontSize))
                .foregroundStyle(appTheme.resolvedSecondaryText)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { session.requestInputFocus() }
    }

    private var outputArea: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Group {
                            if session.output.isEmpty {
                                Text(L10n.t("terminal.ready", "Терминал готов..."))
                                    .foregroundStyle(appTheme.resolvedSecondaryText)
                                    .onTapGesture { session.requestInputFocus() }
                            } else {
                                Text(session.attributedOutput)
                            }
                        }
                        .font(.system(size: terminalFontSize, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                        Color.clear.frame(height: 1).id("terminal-bottom")
                    }
                }
                .background(appTheme.isAdaptiveSystemDefault ? Color.clear : appTheme.terminal.background.swiftUIColor)
                .onChange(of: session.output) { _, _ in
                    proxy.scrollTo("terminal-bottom", anchor: .bottom)
                }
            }
            .onAppear { updateTerminalSize(geo.size) }
            .onChange(of: geo.size) { _, newSize in updateTerminalSize(newSize) }
        }
    }

    private var inputRow: some View {
        HStack(spacing: 6) {
            Text("$")
                .font(.system(size: terminalFontSize, weight: .bold, design: .monospaced))
                .foregroundStyle(appTheme.resolvedAccentColor)
                .onTapGesture { session.requestInputFocus() }
            TerminalCommandField(
                text: $session.commandInput,
                requestedCursorUTF16Offset: $session.requestedCursorUTF16Offset,
                placeholder: L10n.t("terminal.command_placeholder", "Введите команду..."),
                fontSize: terminalFontSize,
                textColor: appTheme.isAdaptiveSystemDefault ? .labelColor : appTheme.primaryText.nsColor,
                placeholderColor: appTheme.isAdaptiveSystemDefault ? .secondaryLabelColor : appTheme.secondaryText.nsColor,
                focusToken: session.focusRequestToken,
                onTextChanged: { value, offset in session.handleUserInputChanged(value, cursorUTF16Offset: offset) },
                onSubmit: { session.sendCommand(session.commandInput) },
                onTab: { reverse, offset in session.handleTabCompletion(reverse: reverse, cursorUTF16Offset: offset) },
                onHistoryUp: { session.navigateHistoryUp() },
                onHistoryDown: { session.navigateHistoryDown() },
                onEscape: { session.dismissCompletions() },
                onCtrlC: { session.sendInterrupt() },
                onCtrlL: { session.clear() },
                onCtrlD: { session.sendEOF() },
                onCtrlU: { session.clearInput() }
            )
            .frame(height: max(18, terminalFontSize + 6))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func applyDisplayTheme() {
        let dark = appTheme.isAdaptiveSystemDefault ? (colorScheme == .dark) : appTheme.isDark
        session.configureDisplay(
            fontSize: terminalFontSize,
            isDarkMode: dark,
            defaultForeground: appTheme.isAdaptiveSystemDefault ? nil : appTheme.terminal.foreground
        )
    }

    private func updateTerminalSize(_ size: CGSize) {
        let charWidth = max(6.0, terminalFontSize * 0.62)
        let lineHeight = max(12.0, terminalFontSize * 1.35)
        let cols = Int(max(40, (size.width - 16) / charWidth))
        let rows = Int(max(6, (size.height - 16) / lineHeight))
        session.updateWindowSize(columns: cols, rows: rows)
    }
}

private struct TerminalSuggestionsBar: View {
    @Environment(\.appTheme) private var appTheme
    let items: [TerminalCompletionItem]
    let selectedIndex: Int?
    let fontSize: CGFloat
    let onSelect: (TerminalCompletionItem) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                suggestionChip(item: item, isSelected: selectedIndex == index)
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .onChange(of: selectedIndex) { _, idx in
                        if let idx, items.indices.contains(idx) {
                            proxy.scrollTo(items[idx].id, anchor: .center)
                        }
                    }
                }
                Text("Tab · ⇧Tab · Esc")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                    .padding(.trailing, 10)
            }
            .frame(height: 26)
            .background(appTheme.isAdaptiveSystemDefault ? Color(nsColor: .controlBackgroundColor) : appTheme.elevatedBackground.swiftUIColor)
        }
    }

    private func suggestionChip(item: TerminalCompletionItem, isSelected: Bool) -> some View {
        Button {
            onSelect(item)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: iconName(for: item.kind))
                    .font(.system(size: max(9, fontSize - 2)))
                Text(item.displayText)
                    .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : appTheme.resolvedPrimaryText)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isSelected ? appTheme.resolvedAccentColor : (appTheme.isAdaptiveSystemDefault ? Color.primary.opacity(0.08) : appTheme.cardBackground.swiftUIColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(
                        isSelected ? appTheme.resolvedAccentColor : (appTheme.isAdaptiveSystemDefault ? Color.primary.opacity(0.14) : appTheme.borderColor.swiftUIColor),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func iconName(for kind: TerminalCompletionKind) -> String {
        switch kind {
        case .directory: return "folder"
        case .file: return "doc.text"
        case .command: return "terminal"
        case .subcommand: return "arrow.turn.down.right"
        case .history: return "clock"
        }
    }
}
