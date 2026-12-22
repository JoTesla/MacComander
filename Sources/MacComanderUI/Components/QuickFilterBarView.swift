import CoreModels
import SwiftUI

/// Компактная плашка быстрого фильтра (`Cmd+S` / ввод на лету).
public struct QuickFilterBarView: View {
    @ObservedObject var pane: FilePaneViewModel
    let scale: InterfaceScale
    let onDismiss: () -> Void

    public init(pane: FilePaneViewModel, scale: InterfaceScale, onDismiss: @escaping () -> Void = {}) {
        self.pane = pane
        self.scale = scale
        self.onDismiss = onDismiss
    }

    public var body: some View {
        if pane.isQuickFilterVisible || !pane.quickFilterText.isEmpty {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .foregroundStyle(Color.accentColor)
                    TextField(L10n.t("quick_filter.placeholder", "Быстрый фильтр..."), text: $pane.quickFilterText)
                        .textFieldStyle(.plain)
                        .font(.system(size: max(11, scale.fontSize - 1)))
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .onSubmit {
                            onDismiss()
                        }
                        .onExitCommand {
                            pane.clearQuickFilter()
                            onDismiss()
                        }
                    let matchedCount = pane.visibleItems.filter { !$0.isParentEntry }.count
                    Text("\(matchedCount) / \(pane.totalFileCount)")
                        .font(.system(size: max(10, scale.fontSize - 2)).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                    Button {
                        pane.clearQuickFilter()
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.t("quick_filter.clear_help", "Очистить фильтр (Esc)"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.08))
                Divider()
            }
        }
    }
}
