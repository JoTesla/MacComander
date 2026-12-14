import AppKit
import CoreModels
import os
import SwiftUI
import UniformTypeIdentifiers

private let themeLogger = Logger(subsystem: "com.maccomander.app", category: "themes")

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
        .onAppear {
            vm.restoreFromCache()
        }
        .onChange(of: vm.selectedCatalog) { _, newValue in
            vm.switchCatalog(to: newValue)
        }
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
                Button(vm.catalogItems.isEmpty ? "Загрузить" : "Обновить") {
                    vm.loadCatalog(using: catalogService)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isLoadingCatalog)
            }

            TextField("Поиск темы... (клик или ПКМ по строке для предпросмотра)", text: $vm.searchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if vm.selectedCatalog == .openVSX {
                        vm.loadCatalog(using: catalogService)
                    }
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
                        isInstalled: vm.isInstalled(item, in: settings.allThemes),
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
        themeLogger.info("Запуск превью темы: \(item.name, privacy: .public)")
        let service = catalogService
        let targetID = item.id
        vm.previewTask = Task {
            do {
                let theme = try await service.install(item: item, timeoutSeconds: 15)
                guard !Task.isCancelled else {
                    if vm.previewingID == targetID { vm.previewingID = nil }
                    return
                }
                vm.cachePreview(theme, for: targetID)
                vm.activePreviewCatalogID = targetID
                settings.startThemePreview(theme)
                vm.statusMessage = "Предпросмотр: «\(theme.name)»"
                themeLogger.info("Применено превью темы: \(theme.name, privacy: .public)")
                if vm.previewingID == targetID { vm.previewingID = nil }
            } catch {
                if isCancellation(error) {
                    if vm.previewingID == targetID { vm.previewingID = nil }
                    return
                }
                themeLogger.error("Ошибка превью темы \(item.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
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
        themeLogger.info("Установка темы из каталога: \(item.name, privacy: .public)")
        let service = catalogService
        let targetID = item.id
        vm.installTask = Task {
            do {
                let theme = try await service.install(item: item, timeoutSeconds: 15)
                guard !Task.isCancelled else {
                    if vm.installingID == targetID { vm.installingID = nil }
                    return
                }
                vm.cachePreview(theme, for: targetID)
                vm.activePreviewCatalogID = nil
                settings.installTheme(theme, activate: true)
                vm.statusMessage = "Установлена тема «\(theme.name)»"
                themeLogger.info("Установлена тема: \(theme.name, privacy: .public)")
                if vm.installingID == targetID { vm.installingID = nil }
            } catch {
                if isCancellation(error) {
                    if vm.installingID == targetID { vm.installingID = nil }
                    return
                }
                themeLogger.error("Ошибка установки темы \(item.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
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
                themeLogger.info("Импортирован файл темы: \(theme.name, privacy: .public)")
            } catch {
                themeLogger.error("Ошибка импорта файла темы: \(error.localizedDescription, privacy: .public)")
                vm.isError = true
                vm.statusMessage = error.localizedDescription
            }
        }
    }
}
