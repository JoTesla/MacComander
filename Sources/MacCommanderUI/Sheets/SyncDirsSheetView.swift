import CoreOperations
import SwiftUI

/// Окно двусторонней синхронизации каталогов.
public struct SyncDirsSheetView: View {
    @StateObject private var vm: SyncDirsViewModel
    @Environment(\.dismiss) private var dismiss

    public init(leftRoot: URL, rightRoot: URL, onReloadBoth: @escaping () -> Void) {
        self._vm = StateObject(
            wrappedValue: SyncDirsViewModel(
                leftRoot: leftRoot,
                rightRoot: rightRoot,
                onReloadBoth: onReloadBoth
            )
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Синхронизация каталогов")
                    .font(.headline)
                Spacer()
                if vm.isBusy {
                    ProgressView().scaleEffect(0.7)
                }
                Text(vm.statusMessage)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }

            HStack {
                Text("Слева: \(vm.leftRoot.path)").font(.caption).lineLimit(1)
                Spacer()
                Text("Справа: \(vm.rightRoot.path)").font(.caption).lineLimit(1)
            }
            .foregroundStyle(Color.secondary)

            HStack(spacing: 8) {
                Toggle("->", isOn: $vm.showCopyToRight).toggleStyle(.button)
                Toggle("=", isOn: $vm.showEqual).toggleStyle(.button)
                Toggle("!=", isOn: $vm.showDifferent).toggleStyle(.button)
                Toggle("<-", isOn: $vm.showCopyToLeft).toggleStyle(.button)
                Spacer()
                Toggle("По содержимому", isOn: $vm.compareByContent)
                Toggle("Скрытые", isOn: $vm.includeHidden)
            }

            Table(vm.visibleEntries) {
                TableColumn("Файл") { entry in
                    Text(entry.relativePath).lineLimit(1)
                }
                TableColumn("Размер (Л)") { entry in
                    Text(entry.leftSize.map { "\($0)" } ?? "—").monospacedDigit()
                }
                TableColumn("Действие") { entry in
                    Button(entry.selectedAction.symbol) {
                        vm.toggleAction(for: entry.id)
                    }
                    .buttonStyle(.bordered)
                    .foregroundStyle(actionColor(entry.selectedAction))
                }
                TableColumn("Размер (П)") { entry in
                    Text(entry.rightSize.map { "\($0)" } ?? "—").monospacedDigit()
                }
            }
            .frame(minHeight: 260)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            if let error = vm.errorMessage {
                Text(error).font(.caption).foregroundStyle(Color.red)
            }

            HStack {
                Button("Сканировать") {
                    Task { await vm.scan() }
                }
                .disabled(vm.isBusy)

                Button("Синхронизировать") {
                    Task { await vm.applySync() }
                }
                .disabled(vm.isBusy || vm.visibleEntries.isEmpty)
                .keyboardShortcut(.defaultAction)

                Spacer()
                Button("Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 760, height: 500)
        .task {
            await vm.scan()
        }
    }

    private func actionColor(_ action: SyncStatus) -> Color {
        switch action {
        case .copyToRight: return .blue
        case .copyToLeft: return .green
        case .identical: return .secondary
        case .different: return .orange
        case .conflict: return .red
        }
    }
}
