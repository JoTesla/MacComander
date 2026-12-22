import CoreModels
import CoreOperations
import SwiftUI

/// Окно создания и проверки контрольных сумм (`SHA-256`, `MD5`, `CRC32/.sfv`).
public struct ChecksumSheetView: View {
    @StateObject private var vm: ChecksumViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var appTheme

    public init(urls: [URL], baseDirectory: URL) {
        self._vm = StateObject(wrappedValue: ChecksumViewModel(urls: urls, baseDirectory: baseDirectory))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.t("sheet.checksum.title", "Контрольные суммы"))
                    .font(.headline)
                Spacer()
                Picker(L10n.t("sheet.checksum.mode", "Режим"), selection: $vm.mode) {
                    ForEach(ChecksumMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }

            if vm.mode == .create {
                createContent
            } else {
                verifyContent
            }

            if let error = vm.errorMessage {
                Text(error).font(.caption).foregroundStyle(Color.red)
            }

            if let existingURL = vm.pendingOverwriteURL {
                HStack(spacing: 8) {
                    Text(L10n.f("sheet.checksum.exists", "Файл %@ уже существует.", existingURL.lastPathComponent))
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                    Button(L10n.t("common.replace", "Заменить")) {
                        Task { await vm.confirmOverwriteManifest() }
                    }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                    Button(L10n.t("common.cancel", "Отмена")) {
                        vm.cancelOverwriteManifest()
                    }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                }
            }

            HStack {
                if vm.isBusy { ProgressView().scaleEffect(0.7) }
                Text(vm.statusMessage)
                    .font(.caption)
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                Spacer()
                Button(L10n.t("common.close", "Закрыть")) { dismiss() }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 660, height: 460)
        .task {
            if vm.mode == .verify {
                await vm.verify()
            } else {
                await vm.generateManifest(saveToDisk: false)
            }
        }
    }

    private var createContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker(L10n.t("sheet.checksum.algorithm", "Алгоритм:"), selection: $vm.algorithm) {
                    ForEach(ChecksumAlgorithm.allCases, id: \.self) { algo in
                        Text(algo.displayName).tag(algo)
                    }
                }
                .frame(width: 210)
                TextField("checksums.sha256", text: $vm.manifestFileName)
                    .themedSheetField(appTheme)
                Button(L10n.t("sheet.checksum.calculate", "Рассчитать")) {
                    Task { await vm.generateManifest(saveToDisk: false) }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(vm.isBusy)
                Button(L10n.t("sheet.checksum.save_file", "Сохранить файл")) {
                    Task { await vm.generateManifest(saveToDisk: true) }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
                .disabled(vm.isBusy || vm.manifestPreview.isEmpty)
            }

            ScrollView {
                Text(vm.manifestPreview.isEmpty ? L10n.t("sheet.checksum.no_data", "Нет данных") : vm.manifestPreview)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .themedSheetSurface(appTheme)
        }
    }

    private var verifyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(L10n.t("sheet.checksum.retry_verify", "Повторить проверку")) {
                    Task { await vm.verify() }
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                .disabled(vm.isBusy)
                Spacer()
            }

            Table(vm.verificationResults) {
                TableColumn(L10n.t("sheet.sync.col_file", "Файл")) { r in Text(r.relativePath).lineLimit(1) }
                TableColumn(L10n.t("sheet.checksum.col_status", "Статус")) { r in
                    Text(statusTitle(r.status))
                        .foregroundStyle(statusColor(r.status))
                        .fontWeight(.semibold)
                }
                TableColumn(L10n.t("sheet.checksum.col_expected", "Ожидаемый")) { r in Text(r.expectedHash).font(.system(size: 10, design: .monospaced)).lineLimit(1) }
            }
            .frame(minHeight: 240)
            .themedSheetSurface(appTheme)
        }
    }

    private func statusTitle(_ status: ChecksumVerificationStatus) -> String {
        switch status {
        case .ok: return "OK"
        case .mismatch: return "MISMATCH"
        case .missing: return "MISSING"
        case .unreadable: return "UNREADABLE"
        case .invalidEntry: return "INVALID"
        }
    }

    private func statusColor(_ status: ChecksumVerificationStatus) -> Color {
        switch status {
        case .ok: return .green
        case .mismatch: return .red
        case .missing, .unreadable, .invalidEntry: return .orange
        }
    }
}
