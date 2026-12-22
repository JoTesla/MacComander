import AppKit
import CoreModels
import os
import SwiftUI
import UniformTypeIdentifiers

private let themeLogger = Logger(subsystem: "com.maccomander.app", category: "themes")

/// Секция настроек цветовых схем: установленные темы, предпросмотр каталогов и локальный импорт.
struct ThemeSettingsSectionView: View {
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.interfaceScale) private var interfaceScale
    @StateObject private var vm = ThemeCatalogViewState()

    private let catalogService = ThemeCatalogService()

    var body: some View {
        let theme = settings.activeTheme
        VStack(spacing: 12) {
            Picker("", selection: $vm.selectedSubTab) {
                ForEach(ThemeSettingsSubTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: round(320 * interfaceScale.scaleFactor))

            Divider()

            switch vm.selectedSubTab {
            case .collection:
                HStack(spacing: 14) {
                    InstalledThemesColumnView(
                        settings: settings,
                        vm: vm,
                        onImport: openLocalThemePicker
                    )
                    .frame(minWidth: round(230 * interfaceScale.scaleFactor), maxWidth: round(255 * interfaceScale.scaleFactor))
                    Divider()
                    onlineCatalogColumn(theme: theme)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .automation:
                ThemeAutomationSettingsView(settings: settings)
            }
        }
        .foregroundStyle(theme.resolvedPrimaryText)
        .onAppear {
            vm.restoreFromCache()
        }
        .onChange(of: vm.selectedCatalog) { _, newValue in
            vm.switchCatalog(to: newValue)
        }
        .onChange(of: vm.selectedSubTab) { _, newTab in
            if newTab == .automation {
                vm.activePreviewCatalogID = nil
                settings.cancelThemePreview()
            }
        }
        .onDisappear {
            vm.cancelAllTasks()
            vm.previewingID = nil
            vm.installingID = nil
            vm.activePreviewCatalogID = nil
            settings.cancelThemePreview()
        }
    }

    private func onlineCatalogColumn(theme: AppColorTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker(L10n.t("settings.themes.catalog", "Каталог"), selection: $vm.selectedCatalog) {
                    ForEach(ThemeCatalogSource.allCases) { source in
                        Text(source.rawValue).tag(source)
                    }
                }
                .labelsHidden()
                Button(vm.catalogItems.isEmpty ? L10n.t("settings.themes.load", "Загрузить") : L10n.t("settings.themes.refresh", "Обновить")) {
                    vm.loadCatalog(using: catalogService)
                }
                .buttonStyle(.bordered)
                .disabled(vm.isLoadingCatalog)
            }

            TextField(L10n.t("settings.themes.search_placeholder", "Поиск темы... (клик или ПКМ по строке для предпросмотра)"), text: $vm.searchQuery)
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
                        vm.statusMessage = L10n.f("settings.themes.status_installed", "Установлена тема «%@»", preview.name)
                    },
                    onReset: cancelPreview
                )
            }

            if vm.isLoadingCatalog {
                ProgressView(L10n.t("settings.themes.loading_catalog", "Загрузка каталога..."))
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
            vm.statusMessage = L10n.f("settings.themes.status_preview", "Предпросмотр: «%@»", cached.name)
            return
        }
        vm.previewingID = item.id
        vm.statusMessage = L10n.f("settings.themes.status_loading_preview", "Загрузка превью «%@»...", item.name)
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
                vm.statusMessage = L10n.f("settings.themes.status_preview", "Предпросмотр: «%@»", theme.name)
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
        vm.statusMessage = L10n.t("settings.themes.status_preview_reset", "Предпросмотр сброшен")
    }

    private func installCatalogItem(_ item: ThemeCatalogItem) {
        vm.installTask?.cancel()
        vm.installingID = nil
        if let cached = vm.previewCache[item.id] {
            vm.activePreviewCatalogID = nil
            settings.installTheme(cached, activate: true)
            vm.isError = false
            vm.statusMessage = L10n.f("settings.themes.status_installed", "Установлена тема «%@»", cached.name)
            return
        }
        vm.installingID = item.id
        vm.statusMessage = L10n.f("settings.themes.status_installing", "Установка «%@»...", item.name)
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
                vm.statusMessage = L10n.f("settings.themes.status_installed", "Установлена тема «%@»", theme.name)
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
                vm.statusMessage = L10n.f("settings.themes.status_imported", "Импортирована тема «%@»", theme.name)
                themeLogger.info("Импортирован файл темы: \(theme.name, privacy: .public)")
            } catch {
                themeLogger.error("Ошибка импорта файла темы: \(error.localizedDescription, privacy: .public)")
                vm.isError = true
                vm.statusMessage = error.localizedDescription
            }
        }
    }
}
