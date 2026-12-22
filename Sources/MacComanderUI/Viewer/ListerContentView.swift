import CoreModels
import SwiftUI
import ViewerEngine

/// Единое представление Lister (`F3`) и `Quick View` (`Cmd+Q`).
public struct ListerContentView: View {
    let targetURL: URL?
    let directoryItem: FileItem?
    let isStandaloneSheet: Bool
    let onClose: () -> Void

    @StateObject private var vm = ListerViewModel()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme

    public init(
        targetURL: URL?,
        directoryItem: FileItem? = nil,
        isStandaloneSheet: Bool = false,
        onClose: @escaping () -> Void
    ) {
        self.targetURL = targetURL
        self.directoryItem = directoryItem
        self.isStandaloneSheet = isStandaloneSheet
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            ThemedSheetDivider(theme: appTheme)

            if let dir = directoryItem, dir.isDirectory {
                directorySummary(dir)
            } else if let url = targetURL {
                contentBody(for: url)
                if vm.mode == .text || vm.mode == .code || vm.mode == .hex {
                    ThemedSheetDivider(theme: appTheme)
                    footerBar
                }
            } else {
                Text(L10n.t("viewer.select_file", "Выберите файл для просмотра"))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(
            minWidth: isStandaloneSheet ? 740 : 280,
            minHeight: isStandaloneSheet ? 520 : 260
        )
        .onAppear {
            vm.syntaxPalette = appTheme.isAdaptiveSystemDefault ? nil : appTheme.syntax
            if let url = targetURL, directoryItem?.isDirectory != true {
                vm.open(url: url, isDarkMode: resolvedIsDarkMode)
            }
        }
        .onChange(of: targetURL) { _, newURL in
            if let newURL, directoryItem?.isDirectory != true {
                vm.open(url: newURL, isDarkMode: resolvedIsDarkMode)
            } else {
                vm.close()
            }
        }
        .onChange(of: colorScheme) { _, newScheme in
            vm.refreshWindow(isDarkMode: appTheme.isAdaptiveSystemDefault ? (newScheme == .dark) : appTheme.isDark)
        }
        .onChange(of: appTheme.id) { _, _ in
            vm.syntaxPalette = appTheme.isAdaptiveSystemDefault ? nil : appTheme.syntax
            vm.refreshWindow(isDarkMode: resolvedIsDarkMode)
        }
        .onDisappear {
            vm.close()
        }
    }

    private var resolvedIsDarkMode: Bool {
        appTheme.isAdaptiveSystemDefault ? (colorScheme == .dark) : appTheme.isDark
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text(directoryItem?.name ?? targetURL?.lastPathComponent ?? L10n.t("viewer.title", "Просмотр"))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 6)

            if directoryItem?.isDirectory != true && targetURL != nil {
                Picker(L10n.t("sheet.checksum.mode", "Режим"), selection: Binding(
                    get: { vm.mode },
                    set: { vm.setMode($0, isDarkMode: resolvedIsDarkMode) }
                )) {
                    Text(L10n.t("viewer.mode.text", "Текст")).tag(ViewerContentMode.text)
                    Text(L10n.t("viewer.mode.code", "Код")).tag(ViewerContentMode.code)
                    Text("Hex").tag(ViewerContentMode.hex)
                    Text(L10n.t("viewer.mode.media", "Медиа")).tag(ViewerContentMode.image)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)

                if vm.mode == .text || vm.mode == .code {
                    Picker(L10n.t("sheet.search.encoding", "Кодировка"), selection: Binding(
                        get: { vm.encoding },
                        set: { vm.setEncoding($0, isDarkMode: resolvedIsDarkMode) }
                    )) {
                        ForEach(ViewerTextEncoding.allCases, id: \.self) { enc in
                            Text(enc.displayName).tag(enc)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 112)

                    Toggle(L10n.t("viewer.word_wrap", "Перенос"), isOn: $vm.wordWrap)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
            }

            Button(L10n.t("common.close", "Закрыть")) {
                vm.close()
                onClose()
            }
            .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            .keyboardShortcut(isStandaloneSheet ? .cancelAction : nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func contentBody(for url: URL) -> some View {
        if let error = vm.errorMessage {
            Text(error)
                .foregroundStyle(Color.red)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if vm.isLoading {
            ProgressView(L10n.t("common.loading", "Загрузка..."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch vm.mode {
            case .text, .code:
                textViewer
            case .hex:
                hexViewer
            case .image:
                ListerImageView(url: url)
            case .pdf:
                ListerPDFView(url: url)
            case .media:
                ListerMediaView(url: url)
            }
        }
    }

    private var textViewer: some View {
        let attributed = AttributedString(vm.highlightedText)
        return ScrollView([.vertical, .horizontal]) {
            Text(attributed)
                .textSelection(.enabled)
                .lineLimit(vm.wordWrap ? nil : 1000)
                .frame(maxWidth: vm.wordWrap ? .infinity : nil, alignment: .leading)
                .padding(10)
        }
    }

    private var hexViewer: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(vm.hexLines) { line in
                    HStack(spacing: 12) {
                        Text(line.offsetString).foregroundStyle(appTheme.resolvedSecondaryText)
                        Text(line.hexColumns).frame(minWidth: 340, alignment: .leading)
                        Text(line.asciiColumn).foregroundStyle(appTheme.resolvedAccentColor)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                }
            }
            .padding(10)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            TextField(L10n.t("viewer.search_placeholder", "Поиск в файле..."), text: $vm.searchQuery)
                .themedSheetField(appTheme)
                .frame(width: 180)
                .onSubmit { vm.findNext(isDarkMode: resolvedIsDarkMode) }
            Button(L10n.t("sheet.search.find", "Найти")) { vm.findNext(isDarkMode: resolvedIsDarkMode) }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            if !vm.searchStatus.isEmpty {
                Text(vm.searchStatus)
                    .font(.caption)
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
            Spacer()
            Text(String(format: "0x%08X / %d %@", vm.windowOffset, vm.fileSize, L10n.t("unit.bytes", "Б")))
                .font(.caption.monospacedDigit())
                .foregroundStyle(appTheme.resolvedSecondaryText)
            Button("⏮") { vm.goToStart(isDarkMode: resolvedIsDarkMode) }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(!vm.canGoPreviousPage)
            Button("◀") { vm.previousPage(isDarkMode: resolvedIsDarkMode) }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(!vm.canGoPreviousPage)
            Button("▶") { vm.nextPage(isDarkMode: resolvedIsDarkMode) }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(!vm.canGoNextPage)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func directorySummary(_ item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(item.name, systemImage: "folder.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(appTheme.resolvedAccentColor)
            Text(L10n.t("viewer.dir_type", "Тип: Директория"))
            Text(L10n.f("viewer.dir_size", "Размер: %@", item.formattedSize))
            Text(L10n.f("viewer.dir_perms", "Права: %@", item.permissions.symbolicString))
            Text(L10n.f("viewer.dir_modified", "Изменено: %@", item.modificationDate.formatted(date: .abbreviated, time: .shortened)))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
    }
}
