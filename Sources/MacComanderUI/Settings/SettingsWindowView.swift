import AppKit
import CoreModels
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case interface = "Интерфейс"
    case shortcuts = "Горячие клавиши"
    case themes = "Цветовые схемы"

    var id: String { rawValue }
    var symbolName: String {
        switch self {
        case .interface: return "slider.horizontal.3"
        case .shortcuts: return "keyboard"
        case .themes: return "paintpalette"
        }
    }
}

@MainActor
private final class ShortcutRecordingState: ObservableObject {
    @Published var recordingAction: ShortcutAction?
    @Published var selectedTab: SettingsTab = .interface
}

/// Окно настроек MacComander (`Cmd+,`): Интерфейс, Горячие клавиши и Цветовые схемы.
public struct SettingsWindowView: View {
    @ObservedObject private var settings: AppSettingsStore
    @StateObject private var recorder = ShortcutRecordingState()

    public init(settings: AppSettingsStore) {
        self.settings = settings
    }

    public var body: some View {
        let theme = settings.activeTheme
        VStack(spacing: 0) {
            settingsTabBar(theme: theme)
            Divider()
                .overlay(theme.isAdaptiveSystemDefault ? Color.clear : theme.borderColor.swiftUIColor)

            Group {
                switch recorder.selectedTab {
                case .interface:
                    tabsSection(theme: theme)
                case .shortcuts:
                    shortcutsSection(theme: theme)
                case .themes:
                    ThemeSettingsSectionView(settings: settings)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 660, minHeight: 500)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.windowBackground.swiftUIColor)
        .foregroundStyle(theme.resolvedPrimaryText)
        .applyMacComanderTheme(theme, applyWindowBackground: true)
        .onDisappear {
            settings.cancelThemePreview()
        }
    }

    private func settingsTabBar(theme: AppColorTheme) -> some View {
        HStack(spacing: 8) {
            Spacer()
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = recorder.selectedTab == tab
                Button {
                    recorder.selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 16, weight: .medium))
                        Text(tab.rawValue)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .foregroundStyle(isSelected ? theme.resolvedAccentColor : theme.resolvedSecondaryText)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tabBackgroundColor(isSelected: isSelected, theme: theme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? theme.resolvedAccentColor.opacity(0.45) : Color.clear,
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.elevatedBackground.swiftUIColor.opacity(0.8))
    }

    private func tabBackgroundColor(isSelected: Bool, theme: AppColorTheme) -> Color {
        guard isSelected else { return .clear }
        if theme.isAdaptiveSystemDefault { return Color.accentColor.opacity(0.14) }
        return theme.cardBackground.swiftUIColor
    }

    private func tabsSection(theme: AppColorTheme) -> some View {
        Form {
            Section("Панель инструментов и подсказки") {
                Toggle("Показывать маленькие подписи под кнопками тулбара", isOn: $settings.showToolbarButtonLabels)
                Picker("Задержка всплывающих подсказок", selection: $settings.fastTooltipDelayMs) {
                    Text("150 мс (мгновенно)").tag(150)
                    Text("250 мс (быстро)").tag(250)
                    Text("500 мс (умеренно)").tag(500)
                }
            }
            Section("Режимы отображения файлов (Таблица / Список / Папки)") {
                Picker("Вид для новых вкладок", selection: $settings.defaultPaneViewMode) {
                    ForEach(PaneViewMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Размер значков в виде «Папки»: \(settings.iconsViewSize) pt")
                    Slider(
                        value: Binding(
                            get: { Double(settings.iconsViewSize) },
                            set: { settings.iconsViewSize = Int($0.rounded()) }
                        ),
                        in: 48...128,
                        step: 8
                    )
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ширина колонки в виде «Список»: \(settings.briefColumnWidth) pt")
                    Slider(
                        value: Binding(
                            get: { Double(settings.briefColumnWidth) },
                            set: { settings.briefColumnWidth = Int($0.rounded()) }
                        ),
                        in: 140...300,
                        step: 10
                    )
                }
            }
            Section("Поведение вкладок") {
                Toggle("Показывать путь и источник в заголовке вкладки", isOn: $settings.showPathInTabTitle)
                Toggle("Показывать кнопку закрытия (×) на вкладках", isOn: $settings.showTabCloseButtons)
                Toggle("Закрывать вкладку средней кнопкой мыши", isOn: $settings.closeTabOnMiddleClick)
                Toggle("Восстанавливать открытые вкладки при запуске", isOn: $settings.restoreTabsOnLaunch)
            }
            Section("Управление мышью") {
                Picker("Правая кнопка мыши", selection: $settings.rightClickMode) {
                    ForEach(RightClickMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text("В режиме выделения короткий правый клик и перетаскивание выделяют файлы, а удержание (~0,4 с) или Ctrl+ПКМ открывает контекстное меню.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
            Section("Примечание") {
                Text("Закреплённые (Locked) и единственная вкладка панели не закрываются средней кнопкой мыши.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
    }

    private func shortcutsSection(theme: AppColorTheme) -> some View {
        let conflicts = settings.shortcutConflicts()
        return VStack(alignment: .leading, spacing: 12) {
            Form {
                Section("Команды вкладок") {
                    ForEach(ShortcutAction.allCases) { action in
                        HStack {
                            Text(action.title)
                            Spacer()
                            if recorder.recordingAction == action {
                                ShortcutCaptureField { spec in
                                    if let spec {
                                        settings.setShortcut(spec, for: action)
                                    }
                                    recorder.recordingAction = nil
                                }
                                .frame(width: 140, height: 24)
                            } else {
                                Button(settings.shortcut(for: action).displayString) {
                                    recorder.recordingAction = action
                                }
                                .buttonStyle(.bordered)
                                .font(.system(.body, design: .monospaced))
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
            .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)

            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Обнаружены конфликты сочетаний:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    ForEach(Array(conflicts.enumerated()), id: \.offset) { _, pair in
                        Text("• \(pair.0.title) и \(pair.1.title) (\(settings.shortcut(for: pair.0).displayString))")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack {
                Text("Нажмите на сочетание, чтобы записать новое. Esc — отмена.")
                    .font(.caption)
                    .foregroundStyle(theme.resolvedSecondaryText)
                Spacer()
                Button("Сбросить") {
                    recorder.recordingAction = nil
                    settings.resetShortcuts()
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}

/// Захват нажатия клавиш с модификаторами через AppKit `NSView`.
private struct ShortcutCaptureField: NSViewRepresentable {
    let onCaptured: (KeyShortcutSpec?) -> Void

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.onCaptured = onCaptured
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: CaptureView, context: Context) {
        nsView.onCaptured = onCaptured
    }

    @MainActor
    final class CaptureView: NSView {
        var onCaptured: ((KeyShortcutSpec?) -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 1.5
            path.stroke()
            let text = "Нажмите клавиши..." as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.labelColor
            ]
            let size = text.size(withAttributes: attrs)
            text.draw(
                at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                withAttributes: attrs
            )
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { // Esc
                onCaptured?(nil)
                return
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard let chars = event.charactersIgnoringModifiers?.lowercased(),
                  chars.count == 1,
                  flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else {
                return
            }
            let spec = KeyShortcutSpec(
                key: chars,
                command: flags.contains(.command),
                shift: flags.contains(.shift),
                option: flags.contains(.option),
                control: flags.contains(.control)
            )
            onCaptured?(spec)
        }
    }
}
