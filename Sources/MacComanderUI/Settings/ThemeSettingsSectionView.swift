import AppKit
import CoreModels
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ThemeCatalogViewState: ObservableObject {
    @Published var selectedCatalog: ThemeCatalogSource = .iterm2GitHub
    @Published var searchQuery = ""
    @Published var catalogItems: [ThemeCatalogItem] = []
    @Published var isLoadingCatalog = false
    @Published var installingID: String?
    @Published var statusMessage = ""
    @Published var isError = false
    var catalogTask: Task<Void, Never>?
    var installTask: Task<Void, Never>?

    var filteredItems: [ThemeCatalogItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return catalogItems }
        return catalogItems.filter { $0.name.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) }
    }
}

/// Секция настроек цветовых схем: установленные темы, локальный импорт и онлайн-каталоги.
struct ThemeSettingsSectionView: View {
    @ObservedObject var settings: AppSettingsStore
    @StateObject private var vm = ThemeCatalogViewState()

    private let catalogService = ThemeCatalogService()

    var body: some View {
        HStack(spacing: 14) {
            installedColumn
                .frame(minWidth: 230, maxWidth: 250)
            Divider()
            onlineCatalogColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear {
            vm.catalogTask?.cancel()
            vm.installTask?.cancel()
        }
    }

    private var installedColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Установленные темы").font(.headline)
                Spacer()
                Button("Импорт...") { openLocalThemePicker() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            List {
                ForEach(settings.allThemes) { theme in
                    HStack(spacing: 8) {
                        themeSwatch(theme)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(theme.name).lineLimit(1)
                            Text(theme.source.rawValue).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if settings.activeThemeID == theme.id {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                        } else if theme.source != .builtin {
                            Button {
                                settings.removeCustomTheme(id: theme.id)
                            } label: {
                                Image(systemName: "trash").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { settings.activeThemeID = theme.id }
                }
            }
            .listStyle(.inset)

            if !vm.statusMessage.isEmpty {
                Text(vm.statusMessage)
                    .font(.caption)
                    .foregroundStyle(vm.isError ? Color.red : Color.secondary)
                    .lineLimit(2)
            }
        }
    }

    private var onlineCatalogColumn: some View {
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

            TextField("Поиск темы...", text: $vm.searchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if vm.selectedCatalog == .openVSX { loadCatalog() }
                }

            if vm.isLoadingCatalog {
                ProgressView("Загрузка каталога...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(vm.filteredItems) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).lineLimit(1)
                            Text(item.subtitle).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if vm.installingID == item.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Установить и применить") {
                                installCatalogItem(item)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func themeSwatch(_ theme: AppColorTheme) -> some View {
        HStack(spacing: 1) {
            theme.windowBackground.swiftUIColor
            theme.accentColor.swiftUIColor
            theme.syntax.keyword.swiftUIColor
            theme.syntax.string.swiftUIColor
        }
        .frame(width: 28, height: 14)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.5))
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
            } catch is CancellationError {
                return
            } catch {
                vm.isError = true
                vm.statusMessage = error.localizedDescription
            }
            vm.isLoadingCatalog = false
        }
    }

    private func installCatalogItem(_ item: ThemeCatalogItem) {
        vm.installTask?.cancel()
        vm.installingID = item.id
        vm.statusMessage = "Установка «\(item.name)»..."
        vm.isError = false
        let service = catalogService
        let targetID = item.id
        vm.installTask = Task {
            do {
                let theme = try await service.install(item: item)
                guard !Task.isCancelled else { return }
                settings.installTheme(theme, activate: true)
                vm.statusMessage = "Установлена тема «\(theme.name)»"
            } catch is CancellationError {
                if vm.installingID == targetID { vm.installingID = nil }
                return
            } catch {
                vm.isError = true
                vm.statusMessage = error.localizedDescription
            }
            if vm.installingID == targetID { vm.installingID = nil }
        }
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
