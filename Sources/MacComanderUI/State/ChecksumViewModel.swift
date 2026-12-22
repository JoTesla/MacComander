import CoreModels
import CoreOperations
import Darwin
import Foundation

/// Режим окна контрольных сумм.
public enum ChecksumMode: String, CaseIterable, Sendable {
    case create = "create"
    case verify = "verify"

    public var title: String {
        switch self {
        case .create: return L10n.t("checksum.mode_create", "Создать манифест")
        case .verify: return L10n.t("checksum.mode_verify", "Проверить")
        }
    }
}

/// Модель состояния окна контрольных сумм (`SHA256`, `MD5`, `CRC32/.sfv`) с защитой от перезаписи.
@MainActor
public final class ChecksumViewModel: ObservableObject {
    public let baseDirectory: URL
    public let targetURLs: [URL]

    @Published public var mode: ChecksumMode
    @Published public var algorithm: ChecksumAlgorithm = .sha256
    @Published public var manifestFileName: String = "checksums.sha256"
    @Published public private(set) var manifestPreview: String = ""
    @Published public private(set) var verificationResults: [ChecksumVerificationResult] = []
    @Published public private(set) var pendingOverwriteURL: URL?
    @Published public private(set) var isBusy: Bool = false
    @Published public var statusMessage: String = ""
    @Published public var errorMessage: String?

    private let engine = ChecksumEngine()
    private let verifyManifestURL: URL?
    private var pendingManifestText: String?

    public init(urls: [URL], baseDirectory: URL) {
        self.targetURLs = urls.map(\.standardizedFileURL)
        self.baseDirectory = baseDirectory.standardizedFileURL
        if let first = targetURLs.first,
           ["sha256", "md5", "sfv"].contains(first.pathExtension.lowercased()),
           targetURLs.count == 1 {
            self.mode = .verify
            self.verifyManifestURL = first
        } else {
            self.mode = .create
            self.verifyManifestURL = nil
        }
    }

    /// Проверяет допустимость имени файла манифеста (запрет path traversal и пустых имён).
    public static func validateManifestFileName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return L10n.t("checksum.err_empty_name", "Имя файла манифеста не может быть пустым") }
        if trimmed == "." || trimmed == ".." { return L10n.f("checksum.err_invalid_name", "Недопустимое имя файла: %@", trimmed) }
        if trimmed.hasPrefix("/") || trimmed.contains("/") || trimmed.contains("\\") {
            return L10n.t("checksum.err_name_separators", "Имя манифеста не должно содержать разделители пути")
        }
        return nil
    }

    public func generateManifest(saveToDisk: Bool = false) async {
        isBusy = true
        errorMessage = nil
        pendingOverwriteURL = nil
        pendingManifestText = nil
        defer { isBusy = false }

        let targetName = manifestFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedOutputURL: URL?
        if saveToDisk {
            if let validationError = Self.validateManifestFileName(targetName) {
                errorMessage = validationError
                return
            }
            resolvedOutputURL = baseDirectory.appendingPathComponent(targetName).standardizedFileURL
        }

        let filesToHash = targetURLs.filter { url in
            guard let output = resolvedOutputURL else { return true }
            return url.standardizedFileURL.path != output.path
        }

        do {
            let text = try await engine.createManifest(
                for: filesToHash,
                baseDirectory: baseDirectory,
                algorithm: algorithm
            )
            manifestPreview = text
            guard let outputURL = resolvedOutputURL else {
                statusMessage = L10n.f("checksum.calculated_count", "Рассчитано файлов: %d", filesToHash.count)
                return
            }
            let saved = try await Self.writeExclusive(text: text, to: outputURL)
            if saved {
                statusMessage = L10n.f("remote.saved_profile", "Сохранено: %@", outputURL.lastPathComponent)
            } else {
                pendingOverwriteURL = outputURL
                pendingManifestText = text
                statusMessage = L10n.t("checksum.exists_confirm", "Файл уже существует: подтвердите замену")
            }
        } catch is CancellationError {
            statusMessage = L10n.t("common.cancelled", "Отменено")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func confirmOverwriteManifest() async {
        guard let outputURL = pendingOverwriteURL, let text = pendingManifestText else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            try await Self.writeAtomicReplace(text: text, to: outputURL)
            pendingOverwriteURL = nil
            pendingManifestText = nil
            statusMessage = L10n.f("checksum.overwritten", "Перезаписано: %@", outputURL.lastPathComponent)
        } catch is CancellationError {
            statusMessage = L10n.t("common.cancelled", "Отменено")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func cancelOverwriteManifest() {
        pendingOverwriteURL = nil
        pendingManifestText = nil
        statusMessage = L10n.t("checksum.save_cancelled", "Сохранение отменено")
    }

    public func verify(manifestURL: URL? = nil) async {
        guard let target = manifestURL ?? verifyManifestURL else {
            errorMessage = L10n.t("checksum.no_manifest", "Не выбран файл манифеста (.sha256 / .md5 / .sfv)")
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let verified = try await engine.verifyManifest(at: target, baseDirectory: baseDirectory)
            verificationResults = verified
            let okCount = verified.filter { $0.status == .ok }.count
            statusMessage = L10n.f("checksum.ok_count", "OK: %d из %d", okCount, verified.count)
        } catch is CancellationError {
            statusMessage = L10n.t("common.cancelled", "Отменено")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func writeExclusive(text: String, to dstURL: URL) async throws -> Bool {
        let work = Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let tmpURL = dstURL.deletingLastPathComponent().appendingPathComponent(".mc_chk_tmp_\(UUID().uuidString)")
            try Data(text.utf8).write(to: tmpURL)
            var committed = false
            defer { if !committed { try? fm.removeItem(at: tmpURL) } }
            let rc = Darwin.renamex_np(tmpURL.path, dstURL.path, UInt32(RENAME_EXCL))
            if rc != 0 {
                if errno == EEXIST { return false }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            committed = true
            return true
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func writeAtomicReplace(text: String, to dstURL: URL) async throws {
        let work = Task.detached(priority: .userInitiated) {
            try Data(text.utf8).write(to: dstURL, options: .atomic)
        }
        try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }
}
