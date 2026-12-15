import CoreModels
import CoreOperations
import SwiftUI

/// Окно группового переименования (`Cmd+M`) с live-предпросмотром и `Undo`.
public struct MultiRenameSheetView: View {
    @StateObject private var vm: MultiRenameViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var appTheme

    public init(
        items: [FileItem],
        tools: ToolsCoordinator,
        onReload: @escaping () -> Void
    ) {
        self._vm = StateObject(
            wrappedValue: MultiRenameViewModel(
                items: items,
                lastTransaction: tools.lastRenameTransaction,
                onTransactionSaved: { tools.lastRenameTransaction = $0 },
                onReload: onReload
            )
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Групповое переименование (Cmd+M)")
                    .font(.headline)
                Spacer()
                Text("Изменено: \(vm.changedCount) из \(vm.previewItems.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Маска имени:").font(.caption)
                    TextField("[N]", text: $vm.rule.nameTemplate)
                        .themedSheetField(appTheme)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Расширение:").font(.caption)
                    TextField("[E]", text: $vm.rule.extensionTemplate)
                        .themedSheetField(appTheme)
                        .frame(width: 110)
                }
            }

            HStack(spacing: 6) {
                ForEach(["[N]", "[N1-5]", "[N2-]", "[N-4]", "[C]", "[YMD]", "[hms]"], id: \.self) { tag in
                    Button(tag) { vm.insertNameTag(tag) }
                        .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                        .font(.system(size: 11, design: .monospaced))
                }
                Button("[E]") { vm.insertExtensionTag("[E]") }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .font(.system(size: 11, design: .monospaced))
            }

            HStack(spacing: 16) {
                HStack(spacing: 4) {
                    Text("Старт:").font(.caption)
                    TextField("1", value: $vm.rule.counterStart, format: .number)
                        .themedSheetField(appTheme).frame(width: 54)
                }
                HStack(spacing: 4) {
                    Text("Шаг:").font(.caption)
                    TextField("1", value: $vm.rule.counterStep, format: .number)
                        .themedSheetField(appTheme).frame(width: 50)
                }
                HStack(spacing: 4) {
                    Text("Цифр:").font(.caption)
                    TextField("3", value: $vm.rule.counterDigits, format: .number)
                        .themedSheetField(appTheme).frame(width: 46)
                }
                Spacer()
                Picker("Регистр:", selection: $vm.rule.caseMode) {
                    ForEach(CaseTransformMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .frame(width: 240)
            }

            HStack(spacing: 10) {
                Text("Найти:").font(.caption)
                TextField("Шаблон...", text: $vm.rule.searchPattern)
                    .themedSheetField(appTheme)
                Text("Заменить:").font(.caption)
                TextField("Новое...", text: $vm.rule.replacePattern)
                    .themedSheetField(appTheme)
                Toggle("RegEx", isOn: $vm.rule.useRegex)
                Toggle("Регистр", isOn: $vm.rule.caseSensitiveSearch)
            }

            Table(vm.previewItems) {
                TableColumn("Старое имя") { item in
                    Text(item.oldName)
                        .lineLimit(1)
                }
                TableColumn("Новое имя") { item in
                    Text(item.newName)
                        .foregroundStyle(item.hasCollision || item.errorMessage != nil ? Color.red : (item.isChanged ? appTheme.resolvedAccentColor : appTheme.resolvedPrimaryText))
                        .fontWeight(item.isChanged ? .semibold : .regular)
                        .lineLimit(1)
                }
                TableColumn("Статус") { item in
                    if let err = item.errorMessage {
                        Text(err).foregroundStyle(Color.red).font(.caption)
                    } else if item.hasCollision {
                        Text("Коллизия").foregroundStyle(Color.red).font(.caption)
                    } else if item.isChanged {
                        Text("Изменится").foregroundStyle(Color.green).font(.caption)
                    } else {
                        Text("—").foregroundStyle(appTheme.resolvedSecondaryText).font(.caption)
                    }
                }
            }
            .frame(minHeight: 220)
            .themedSheetSurface(appTheme)

            if let error = vm.errorMessage {
                Text(error).font(.caption).foregroundStyle(Color.red)
            }
            if let status = vm.statusMessage {
                Text(status).font(.caption).foregroundStyle(Color.green)
            }

            HStack {
                Button("Откат (Undo)") {
                    Task { await vm.undoLastRename() }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(!vm.canUndo)

                Spacer()

                Button("Закрыть") { dismiss() }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                Button("Переименовать") {
                    Task {
                        if await vm.executeRename() {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                .keyboardShortcut(.defaultAction)
                .disabled(!vm.canExecute)
            }
        }
        .padding(18)
        .frame(width: 720, height: 520)
    }
}
