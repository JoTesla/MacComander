import AppKit
import CoreModels
import SwiftUI
import UniformTypeIdentifiers

/// Секция настроек цветовых схем: установленные темы, предпросмотр каталогов и локальный импорт.
struct ThemeSettingsSectionView: View {
    @ObservedObject var settings: AppSettingsStore
    @StateObject private var vm = ThemeCatalogViewState()

    private let catalogService = ThemeCatalogService()

    var body: some View {
        let theme = settings.activeTheme
        HStack(spacing: 14) {
            installedColumn(theme: theme)
                .frame(minWidth: 230, maxWidth: 255)
            Divider()
            onlineCatalogColumn(theme: theme)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(theme.resolvedPrimaryText)
        .onDisappear {
            vm.cancelAllTasks()
            vm.previewingID = nil
            vm.installingID = nil
            vm.activePreviewCatalogID = nil
            settings.cancelThemePreview()
        }
    }

    private func installedColumn(theme: AppColorTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Установленные темы").font(.headline)
                Spacer()
                Button("Импорт...") { openLocalThemePicker() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            List {
                ForEach(settings.allThemes) { item in
                    let isSelected = settings.previewTheme == nil && settings.activeThemeID == item.id
                    InstalledThemeRow(
                        item: item,
                        activeTheme: theme,
                        isSelected: isSelected,
                        canDelete: settings.canDeleteTheme(item),
                        onSelect: {
                            vm.activePreviewCatalogID = nil
                            settings.activeThemeID = item.id
                        },
                        onDelete: {
                            settings.removeTheme(id: item.id)
                            vm.isError = false
                            vm.statusMessage = "Удалена тема «\(item.name)»"
                        }
                    )
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
            )

            if !settings.hiddenBuiltinThemeIDs.isEmpty {
                Button("Восстановить базовые темы") {
                    settings.restoreDefaultThemes()
                    vm.isError = false
                    vm.statusMessage = "Базовые темы восстановлены"
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !vm.statusMessage.isEmpty {
                Text(vm.statusMessage)
                    .font(.caption)
                    .foregroundStyle(vm.isError ? Color.red : theme.resolvedSecondaryText)
                    .lineLimit(2)
            }
        }
    }

    private func onlineCatalogColumn(theme: AppColorTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Каталог", selection: $vm.selectedCatalog) {
                    ForEach(ThemeCatalogSource.allCases) { source in
                        Text(source.rawValue).tag(source)
                    }
                }
                .labelsHidden()
                Button("Загрузить") { loadCatalog() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.isLoadingCatalog)
            }

            TextField("Поиск темы... (клик или ПКМ по строке для предпросмотра)", text: $vm.searchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if vm.selectedCatalog == .openVSX { loadCatalog() }
                }

            if let preview = settings.previewTheme {
                ThemePreviewBannerView(
                    preview: preview,
                    activeTheme: theme,
                    onSave: {
                        vm.activePreviewCatalogID = nil
                        settings.commitThemePreview()
                        vm.statusMessage = "Установлена тема «\(preview.name)»"
                    },
                    onReset: cancelPreview
                )
            }

            if vm.isLoadingCatalog {
                ProgressView("Загрузка каталога...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(vm.filteredItems) { item in
                    ThemeCatalogItemRow(
                        item: item,
                        theme: theme,
                        cachedPreview: vm.previewCache[item.id],
                        isPreviewing: vm.activePreviewCatalogID == item.id,
                        isLoadingPreview: vm.previewingID == item.id,
                        isInstalling: vm.installingID == item.id,
                        hasAnyPreview: settings.previewTheme != nil,
                        onPreview: { previewCatalogItem(item) },
                        onCancelPreview: cancelPreview,
                        onInstall: { installCatalogItem(item) }
                    )
                }
                .listStyle(.inset)
                .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
                )
            }
        }
    }

    private func loadCatalog() {
        vm.catalogTask?.cancel()
        vm.isLoadingCatalog = true
        vm.statusMessage = ""
        vm.isError = false
        let source = vm.selectedCatalog
        let query = vm.searchQuery
        let service = catalogService
        vm.catalogTask = Task {
            do {
                let items: [ThemeCatalogItem]
                switch source {
                case .iterm2GitHub: items = try await service.fetchITerm2Catalog()
                case .openVSX: items = try await service.fetchOpenVSXCatalog(query: query)
                }
                guard !Task.isCancelled else { return }
                vm.catalogItems = items
                vm.statusMessage = "Найдено тем: \(items.count)"
                vm.isLoadingCatalog = false
            } catch {
                if isCancellation(error) { return }
                vm.isError = true
                vm.statusMessage = error.localizedDescription
                vm.isLoadingCatalog = false
            }
        }
    }

    private func previewCatalogItem(_ item: ThemeCatalogItem) {
        vm.previewTask?.cancel()
        vm.previewingID = nil
        if let cached = vm.previewCache[item.id] {
            settings.startThemePreview(cached)
            vm.activePreviewCatalogID = item.id
            vm.isError = false
            vm.statusMessage = "Предпросмотр: «\(cached.name)»"
            return
        }
        vm.previewingID = item.id
        vm.statusMessage = "Загрузка превью «\(item.name)»..."
        vm.isError = false
        let service = catalogService
        let targetID = item.id
        vm.previewTask = Task {
            do {
                let theme = try await service.install(item: item, timeoutSeconds: 15)
                guard !Task.isCancelled else {
                    if vm.previewingID == targetID { vm.previewingID = nil }
                    return
                }
                vm.previewCache[targetID] = theme
                vm.activePreviewCatalogID = targetID
                settings.startThemePreview(theme)
                vm.statusMessage = "Предпросмотр: «\(theme.name)»"
                if vm.previewingID == targetID { vm.previewingID = nil }
            } catch {
                if isCancellation(error) {
                    if vm.previewingID == targetID { vm.previewingID = nil }
                    return
                }
                if vm.previewingID == targetID {
                    vm.isError = true
                    vm.statusMessage = error.localizedDescription
                    vm.previewingID = nil
                }
            }
        }
    }

    private func cancelPreview() {
        vm.previewTask?.cancel()
        vm.previewingID = nil
        vm.activePreviewCatalogID = nil
        settings.cancelThemePreview()
        vm.isError = false
        vm.statusMessage = "Предпросмотр сброшен"
    }

    private func installCatalogItem(_ item: ThemeCatalogItem) {
        vm.installTask?.cancel()
        vm.installingID = nil
        if let cached = vm.previewCache[item.id] {
            vm.activePreviewCatalogID = nil
            settings.installTheme(cached, activate: true)
            vm.isError = false
            vm.statusMessage = "Установлена тема «\(cached.name)»"
            return
        }
        vm.installingID = item.id
        vm.statusMessage = "Установка «\(item.name)»..."
        vm.isError = false
        let service = catalogService
        let targetID = item.id
        vm.installTask = Task {
            do {
                let theme = try await service.install(item: item, timeoutSeconds: 15)
                guard !Task.isCancelled else {
                    if vm.installingID == targetID { vm.installingID = nil }
                    return
                }
                vm.previewCache[targetID] = theme
                vm.activePreviewCatalogID = nil
                settings.installTheme(theme, activate: true)
                vm.statusMessage = "Установлена тема «\(theme.name)»"
                if vm.installingID == targetID { vm.installingID = nil }
            } catch {
                if isCancellation(error) {
                    if vm.installingID == targetID { vm.installingID = nil }
                    return
                }
                if vm.installingID == targetID {
                    vm.isError = true
                    vm.statusMessage = error.localizedDescription
                    vm.installingID = nil
                }
            }
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private func openLocalThemePicker() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .json, .xml,
            UTType(filenameExtension: "icls") ?? .xml,
            UTType(filenameExtension: "vsix") ?? .data
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let service = catalogService
        Task {
            do {
                let theme = try await service.importLocalFile(url: url)
                vm.activePreviewCatalogID = nil
                settings.installTheme(theme, activate: true)
                vm.isError = false
                vm.statusMessage = "Импортирована тема «\(theme.name)»"
            } catch {
                vm.isError = true
                vm.statusMessage = error.localizedDescription
            }
        }
    }
}
