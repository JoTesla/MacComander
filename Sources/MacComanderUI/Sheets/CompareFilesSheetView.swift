import CoreModels
import CoreOperations
import SwiftUI

/// Двухколоночный просмотрщик различий файлов с внутристрочной подсветкой.
public struct CompareFilesSheetView: View {
    @StateObject private var vm: CompareFilesViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var appTheme

    public init(leftURL: URL, rightURL: URL) {
        self._vm = StateObject(wrappedValue: CompareFilesViewModel(leftURL: leftURL, rightURL: rightURL))
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(L10n.t("sheet.compare.title", "Сравнение файлов"))
                    .font(.headline)
                Spacer()
                if let result = vm.result {
                    Text(L10n.f("sheet.compare.diffs_count", "Отличий: %d", result.totalDifferences))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(appTheme.resolvedSecondaryText)
                }
                Button(L10n.t("sheet.compare.prev", "◀ Предыдущее")) { vm.previousDifference() }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .disabled((vm.result?.totalDifferences ?? 0) == 0)
                Button(L10n.t("sheet.compare.next", "Следующее ▶")) { vm.nextDifference() }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .disabled((vm.result?.totalDifferences ?? 0) == 0)
                Button(L10n.t("common.close", "Закрыть")) { dismiss() }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .keyboardShortcut(.cancelAction)
            }

            HStack {
                Text(vm.leftURL.lastPathComponent).font(.caption.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                Text(vm.rightURL.lastPathComponent).font(.caption.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
            }

            ThemedSheetDivider(theme: appTheme)

            if vm.isLoading {
                ProgressView(L10n.t("sheet.compare.loading", "Сравнение..."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = vm.errorMessage {
                Text(error).foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let result = vm.result {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(result.rows) { row in
                                diffRow(row, isFocused: vm.currentDiffRowID == row.id)
                                    .id(row.id)
                            }
                        }
                    }
                    .themedSheetSurface(appTheme)
                    .onChange(of: vm.currentDiffCursor) { _, _ in
                        if let targetID = vm.currentDiffRowID {
                            proxy.scrollTo(targetID, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 820, height: 540)
        .task {
            await vm.runCompare()
        }
    }

    private func diffRow(_ row: DiffLinePair, isFocused: Bool) -> some View {
        let bg: Color = {
            switch row.status {
            case .equal: return .clear
            case .modified: return Color.orange.opacity(isFocused ? 0.30 : 0.14)
            case .deletedLeft: return Color.red.opacity(isFocused ? 0.30 : 0.14)
            case .insertedRight: return Color.green.opacity(isFocused ? 0.30 : 0.14)
            }
        }()

        return HStack(spacing: 6) {
            Text(row.leftLineNumber.map(String.init) ?? "")
                .frame(width: 38, alignment: .trailing)
                .foregroundStyle(appTheme.resolvedSecondaryText)
            Text(highlighted(row.leftText, range: row.leftChangedRange, color: .red))
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
            ThemedSheetDivider(theme: appTheme)
            Text(row.rightLineNumber.map(String.init) ?? "")
                .frame(width: 38, alignment: .trailing)
                .foregroundStyle(appTheme.resolvedSecondaryText)
            Text(highlighted(row.rightText, range: row.rightChangedRange, color: .green))
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(bg)
    }

    private func highlighted(_ text: String, range: Range<Int>?, color: Color) -> AttributedString {
        var attr = AttributedString(text)
        guard let range else { return attr }
        let chars = Array(text)
        guard range.lowerBound >= 0, range.upperBound <= chars.count, range.lowerBound < range.upperBound else {
            return attr
        }
        let start = attr.index(attr.startIndex, offsetByCharacters: range.lowerBound)
        let end = attr.index(attr.startIndex, offsetByCharacters: range.upperBound)
        attr[start..<end].backgroundColor = color.opacity(0.35)
        return attr
    }
}
