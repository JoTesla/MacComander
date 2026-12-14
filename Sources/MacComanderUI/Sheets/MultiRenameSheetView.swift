import CoreModels
import CoreOperations
import SwiftUI

/// Окно группового переименования (`Cmd+M`) с live-предпросмотром и `Undo`.
public struct MultiRenameSheetView: View {
    @StateObject private var vm: MultiRenameViewModel
    @Environment(\.dismiss) private var dismiss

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
                    .foregroundStyle(Color.secondary)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Маска имени:").font(.caption)
                    TextField("[N]", text: $vm.rule.nameTemplate)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Расширение:").font(.caption)
                    TextField("[E]", text: $vm.rule.extensionTemplate)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                }
            }

            HStack(spacing: 6) {
                ForEach(["[N]", "[N1-5]", "[N2-]", "[N-4]", "[C]", "[YMD]", "[hms]"], id: \.self) { tag in
                    Button(tag) { vm.insertNameTag(tag) }
                        .buttonStyle(.bordered)
                        .font(.system(size: 11, design: .monospaced))
                }
                Button("[E]") { vm.insertExtensionTag("[E]") }
                    .buttonStyle(.bordered)
                    .font(.system(size: 11, design: .monospaced))
            }

            HStack(spacing: 16) {
                HStack(spacing: 4) {
                    Text("Старт:").font(.caption)
                    TextField("1", value: $vm.rule.counterStart, format: .number)
                        .textFieldStyle(.roundedBorder).frame(width: 54)
                }
                HStack(spacing: 4) {
                    Text("Шаг:").font(.caption)
                    TextField("1", value: $vm.rule.counterStep, format: .number)
                        .textFieldStyle(.roundedBorder).frame(width: 50)
                }
                HStack(spacing: 4) {
                    Text("Цифр:").font(.caption)
                    TextField("3", value: $vm.rule.counterDigits, format: .number)
                        .textFieldStyle(.roundedBorder).frame(width: 46)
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
                    .textFieldStyle(.roundedBorder)
                Text("Заменить:").font(.caption)
                TextField("Новое...", text: $vm.rule.replacePattern)
                    .textFieldStyle(.roundedBorder)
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
                        .foregroundStyle(item.hasCollision || item.errorMessage != nil ? Color.red : (item.isChanged ? Color.accentColor : Color.primary))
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
                        Text("—").foregroundStyle(Color.secondary).font(.caption)
                    }
                }
            }
            .frame(minHeight: 220)
            .clipShape(RoundedRectangle(cornerRadius: 8))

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
                .disabled(!vm.canUndo)

                Spacer()

                Button("Закрыть") { dismiss() }
                Button("Переименовать") {
                    Task {
                        if await vm.executeRename() {
                            dismiss()
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!vm.canExecute)
            }
        }
        .padding(18)
        .frame(width: 720, height: 520)
    }
}
