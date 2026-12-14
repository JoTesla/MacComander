import CoreModels
import Darwin
import Foundation

/// Безопасная выборочная распаковка и разбор `.vsix` пакетов тем через `bsdtar`.
enum VSIXThemeExtractor {
    static func importVSIX(data: Data, fallbackName: String) async throws -> AppColorTheme {
        let processBox = ProcessCancellationBox()
        let work = Task.detached(priority: .userInitiated) { () throws -> AppColorTheme in
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mc-vsix-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tempDir) }
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let vsixURL = tempDir.appendingPathComponent("theme.vsix")
            try data.write(to: vsixURL)
            try Task.checkCancellation()

            let listing = try runBsdtar(arguments: ["-tvf", vsixURL.path], box: processBox)
            try validateArchiveListing(listing)
            try Task.checkCancellation()

            let entries = archiveEntries(from: listing)
            let extractDir = tempDir.appendingPathComponent("extracted")
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

            if let pkgEntry = matchingEntry(forRelativePath: "extension/package.json", in: entries) {
                try extractEntry(pkgEntry, from: vsixURL, to: extractDir, box: processBox)
            } else {
                try extractAll(from: vsixURL, to: extractDir, box: processBox)
            }

            let resolvedRoot = extractDir.resolvingSymlinksInPath().path
            let pkgURL = extractDir.appendingPathComponent("extension/package.json").resolvingSymlinksInPath()
            guard pkgURL.path.hasPrefix(resolvedRoot + "/") else {
                throw ThemeCatalogError.unsafeArchivePath("extension/package.json")
            }
            guard let pkgData = try? Data(contentsOf: pkgURL),
                  let pkg = try? JSONSerialization.jsonObject(with: pkgData) as? [String: Any],
                  let contributes = pkg["contributes"] as? [String: Any],
                  let themes = contributes["themes"] as? [[String: Any]],
                  let first = themes.first,
                  let relPath = first["path"] as? String else {
                throw ThemeCatalogError.themeNotFoundInVSIX
            }

            let normalizedThemeRel = normalizeExtensionRelativePath(relPath)
            if let themeEntry = matchingEntry(forRelativePath: normalizedThemeRel, in: entries) {
                try extractEntry(themeEntry, from: vsixURL, to: extractDir, box: processBox)
            } else if !FileManager.default.fileExists(atPath: extractDir.appendingPathComponent(normalizedThemeRel).path) {
                try extractAll(from: vsixURL, to: extractDir, box: processBox)
            }

            let themeURL = extractDir.appendingPathComponent("extension").appendingPathComponent(relPath).resolvingSymlinksInPath()
            guard themeURL.path.hasPrefix(resolvedRoot + "/") else {
                throw ThemeCatalogError.unsafeArchivePath(relPath)
            }
            let themeData = try Data(contentsOf: themeURL)
            let name = (first["label"] as? String) ?? fallbackName
            let ext = URL(fileURLWithPath: relPath).pathExtension
            return try ExternalThemeImporter.importTheme(
                from: themeData,
                fallbackName: name,
                fileExtension: ext.isEmpty ? "json" : ext
            )
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            processBox.terminate()
            work.cancel()
        }
    }

    static func validateArchiveListing(_ listing: String) throws {
        for rawLine in listing.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let typeChar = line.first
            if typeChar == "l" || typeChar == "h" {
                throw ThemeCatalogError.unsafeArchivePath(line)
            }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 9 else { continue }
            let path = parts[8...].joined(separator: " ")
            if path.hasPrefix("/") || path.split(separator: "/").contains("..") {
                throw ThemeCatalogError.unsafeArchivePath(path)
            }
        }
    }

    static func runBsdtar(arguments: [String], box: ProcessCancellationBox = ProcessCancellationBox()) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        proc.arguments = arguments
        let outPipe = Pipe(), errPipe = Pipe()
        proc.standardOutput = outPipe; proc.standardError = errPipe
        box.set(proc)
        defer { box.clear() }
        if box.isCancelledState || Task.isCancelled { throw CancellationError() }
        try proc.run()
        if box.terminateIfCancelled() || Task.isCancelled {
            if proc.isRunning { proc.terminate() }
            throw CancellationError()
        }
        let dataBox = PipeDataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            dataBox.stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            dataBox.stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.wait()
        proc.waitUntilExit()
        if box.isCancelledState || Task.isCancelled { throw CancellationError() }
        let out = String(decoding: dataBox.stdout, as: UTF8.self)
        if proc.terminationStatus != 0 {
            let err = String(decoding: dataBox.stderr, as: UTF8.self)
            throw ThemeCatalogError.archiveExtractionFailed(err.isEmpty ? "exit \(proc.terminationStatus)" : err)
        }
        return out
    }

    private static func archiveEntries(from listing: String) -> [String] {
        listing.split(separator: "\n").compactMap { rawLine in
            let parts = rawLine.trimmingCharacters(in: .whitespaces).split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 9 else { return nil }
            return parts[8...].joined(separator: " ")
        }
    }

    private static func matchingEntry(forRelativePath relativePath: String, in entries: [String]) -> String? {
        let target = normalizePathSeparators(relativePath)
        return entries.first { normalizePathSeparators($0) == target }
    }

    private static func normalizePathSeparators(_ path: String) -> String {
        var result = path.replacingOccurrences(of: "\\", with: "/")
        while result.hasPrefix("./") { result.removeFirst(2) }
        return result
    }

    private static func normalizeExtensionRelativePath(_ relativePath: String) -> String {
        var clean = normalizePathSeparators(relativePath)
        while clean.hasPrefix("/") { clean.removeFirst() }
        return "extension/\(clean)"
    }

    private static func extractEntry(_ entry: String, from vsixURL: URL, to dir: URL, box: ProcessCancellationBox) throws {
        _ = try runBsdtar(
            arguments: ["--no-same-owner", "--no-same-permissions", "-xf", vsixURL.path, "-C", dir.path, entry],
            box: box
        )
    }

    private static func extractAll(from vsixURL: URL, to dir: URL, box: ProcessCancellationBox) throws {
        _ = try runBsdtar(
            arguments: ["--no-same-owner", "--no-same-permissions", "-xf", vsixURL.path, "-C", dir.path],
            box: box
        )
    }
}

final class ProcessCancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isCancelled = false

    var isCancelledState: Bool {
        lock.lock(); defer { lock.unlock() }
        return isCancelled
    }

    func set(_ proc: Process) {
        lock.lock(); process = proc; lock.unlock()
    }

    func clear() {
        lock.lock(); process = nil; lock.unlock()
    }

    func terminateIfCancelled() -> Bool {
        lock.lock()
        let cancelled = isCancelled
        let proc = process
        lock.unlock()
        if cancelled, let proc { forceTerminate(proc) }
        return cancelled
    }

    func terminate() {
        lock.lock()
        isCancelled = true
        let proc = process
        lock.unlock()
        if let proc { forceTerminate(proc) }
    }

    private func forceTerminate(_ proc: Process) {
        let pid = proc.processIdentifier
        if proc.isRunning {
            proc.terminate()
            if pid > 0 && proc.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }
}

private final class PipeDataBox: @unchecked Sendable {
    var stdout = Data()
    var stderr = Data()
}
