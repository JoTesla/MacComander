import CoreModels
import CoreOperations
import SwiftUI

/// Окно расширенного поиска файлов (`Alt+F7` / `Cmd+F`) с выгрузкой «Файлы на панель».
public struct AdvancedSearchSheetView: View {
    @StateObject private var vm: SearchSheetViewModel
    @ObservedObject private var targetPane: FilePaneViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var appTheme

    public init(targetPane: FilePaneViewModel) {
        self.targetPane = targetPane
        self._vm = StateObject(wrappedValue: SearchSheetViewModel(initialRootURL: targetPane.currentURL))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.t("sheet.search.title", "Расширенный поиск (Alt+F7 / Cmd+F)"))
                    .font(.headline)
                Spacer()
                if vm.isSearching {
                    ProgressView().scaleEffect(0.7)
                }
                Text(L10n.f("sheet.search.found", "Найдено: %d", vm.results.count))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }

            HStack {
                Text(L10n.t("sheet.search.folder", "Папка:")).frame(width: 60, alignment: .trailing)
                TextField(L10n.t("sheet.search.folder_placeholder", "/путь"), text: $vm.rootPath)
                    .themedSheetField(appTheme)
            }

            HStack {
                Text(L10n.t("sheet.search.name", "Имя:")).frame(width: 60, alignment: .trailing)
                TextField("*.swift; README*", text: $vm.namePattern)
                    .themedSheetField(appTheme)
                Toggle("RegEx", isOn: $vm.isRegexName)
            }

            HStack {
                Text(L10n.t("sheet.search.text", "Текст:")).frame(width: 60, alignment: .trailing)
                TextField(L10n.t("sheet.search.text_placeholder", "Поиск внутри файла..."), text: $vm.contentQuery)
                    .themedSheetField(appTheme)
                Picker(L10n.t("sheet.search.encoding", "Кодировка"), selection: $vm.contentEncoding) {
                    Text(L10n.t("sheet.search.encoding_auto", "Авто")).tag(TextEncodingOption.auto)
                    Text("UTF-8").tag(TextEncodingOption.utf8)
                    Text("CP1251").tag(TextEncodingOption.windows1251)
                }
                .labelsHidden()
                .frame(width: 96)
                Toggle(L10n.t("sheet.search.case_sensitive", "Регистр"), isOn: $vm.isCaseSensitiveContent)
            }

            HStack(spacing: 16) {
                Toggle(L10n.t("sheet.search.size", "Размер"), isOn: $vm.useSizeFilter)
                if vm.useSizeFilter {
                    Picker("", selection: $vm.sizeOperator) {
                        Text(">").tag(SizeComparisonOperator.greaterThan)
                        Text("<").tag(SizeComparisonOperator.lessThan)
                        Text("=").tag(SizeComparisonOperator.equal)
                    }
                    .labelsHidden()
                    .frame(width: 52)
                    TextField("1", text: $vm.sizeValueText)
                        .themedSheetField(appTheme)
                        .frame(width: 70)
                    Picker("", selection: $vm.sizeUnit) {
                        ForEach(SearchSizeUnit.allCases, id: \.self) { unit in
                            Text(unit.title).tag(unit)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 64)
                }
                Spacer()
                Toggle(L10n.t("sheet.search.hidden", "Скрытые"), isOn: $vm.includeHidden)
                Toggle(L10n.t("sheet.search.only_dirs", "Только папки"), isOn: $vm.onlyDirectories)
                Toggle(L10n.t("sheet.search.only_exec", "Исполняемые"), isOn: $vm.onlyExecutable)
            }

            HStack(spacing: 12) {
                Toggle(L10n.t("sheet.search.date_from", "Дата от:"), isOn: $vm.useDateFrom)
                if vm.useDateFrom {
                    DatePicker("", selection: $vm.dateFrom, displayedComponents: .date)
                        .labelsHidden()
                }
                Toggle(L10n.t("sheet.search.date_to", "до:"), isOn: $vm.useDateTo)
                if vm.useDateTo {
                    DatePicker("", selection: $vm.dateTo, displayedComponents: .date)
                        .labelsHidden()
                }
                Spacer()
            }

            if let error = vm.errorMessage {
                Text(error).font(.caption).foregroundStyle(Color.red)
            }

            List(vm.results, selection: $vm.selectedResultID) { item in
                HStack {
                    Image(systemName: item.isDirectory ? "folder.fill" : "doc.text")
                        .foregroundStyle(appTheme.resolvedAccentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.system(size: 12, weight: .medium))
                        Text(item.location.displayPath)
                            .font(.system(size: 10))
                            .foregroundStyle(appTheme.resolvedSecondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(item.formattedSize)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(appTheme.resolvedSecondaryText)
                }
                .listRowBackground(
                    vm.selectedResultID == item.id && !appTheme.isAdaptiveSystemDefault
                        ? appTheme.selectionBackground.swiftUIColor.opacity(0.45)
                        : Color.clear
                )
                .tag(item.id)
            }
            .frame(minHeight: 210)
            .themedSheetSurface(appTheme)

            HStack {
                Button(vm.isSearching ? L10n.t("sheet.search.stop", "Стоп") : L10n.t("sheet.search.find", "Найти")) {
                    if vm.isSearching {
                        vm.stopSearch()
                    } else {
                        vm.startSearch()
                    }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                .keyboardShortcut(.defaultAction)

                Button(L10n.t("sheet.search.go", "Перейти")) {
                    vm.revealSelected(in: targetPane)
                    dismiss()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(vm.selectedResultID == nil)

                Button(L10n.t("sheet.search.feed_to_panel", "Файлы на панель")) {
                    vm.feedResults(to: targetPane)
                    dismiss()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(vm.results.isEmpty)

                Spacer()

                Button(L10n.t("common.close", "Закрыть")) {
                    vm.stopSearch()
                    dismiss()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            }
        }
        .padding(18)
        .frame(width: 680, height: 500)
        .onDisappear {
            vm.stopSearch()
        }
    }
}
