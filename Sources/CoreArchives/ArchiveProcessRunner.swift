import CoreModels
import Foundation
import os

/// Поддерживаемые форматы архивов MacComander.
public enum ArchiveFormat: String, CaseIterable, Codable, Sendable {
    case zip
    case tar
    case tgz
    case gz
    case sevenZip

    /// Определяет формат архива по расширению файла.
    public static func detect(url: URL) -> ArchiveFormat? {
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") {
            return .tgz
        }
        switch url.pathExtension.lowercased() {
        case "zip": return .zip
        case "tar": return .tar
        case "gz": return .gz
        case "7z": return .sevenZip
        default: return nil
        }
    }

    public var isReadOnly: Bool {
        self == .gz
    }
}

/// Результат выполнения внешней архивной утилиты.
public struct ArchiveProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public var stdoutString: String {
        String(decoding: stdout, as: UTF8.self)
    }

    public var stderrString: String {
        String(decoding: stderr, as: UTF8.self)
    }
}

/// Безопасный запускатель CLI-утилит архивирования без Pipe Deadlock и без блокировки Swift pool.
public struct ArchiveProcessRunner: Sendable {
    public static let bsdtarPath = "/usr/bin/bsdtar"
    public static let zipPath = "/usr/bin/zip"
    public static let gzipPath = "/usr/bin/gzip"
    public static let sevenZipPath = "/opt/homebrew/bin/7z"
    public static let defaultMaxStdoutBytes = 32 * 1024 * 1024
    public static let defaultMaxStderrBytes = 2 * 1024 * 1024

    public static var isSevenZipAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: sevenZipPath)
    }

    public init() {}

    /// Запускает процесс через GCD-хендлеры и `withCheckedThrowingContinuation` с лимитом буфера и отменой.
    public func run(
        executablePath: String,
        arguments: [String],
        currentDirectory: URL? = nil,
        stdinData: Data? = nil,
        maxStdoutBytes: Int = defaultMaxStdoutBytes
    ) async throws -> ArchiveProcessResult {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw VFSError.unsupportedOperation(L10n.f("archive.err.tool_not_found", "Утилита не найдена: %@", executablePath))
        }

        let process = makeProcess(executablePath: executablePath, arguments: arguments, currentDirectory: currentDirectory)
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        let stdinPipe: Pipe? = stdinData != nil ? Pipe() : nil
        if let stdinPipe { process.standardInput = stdinPipe }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let buffers = OSAllocatedUnfairLock<(out: Data, err: Data, overflow: Bool)>(
                    initialState: (Data(), Data(), false)
                )
                let outDone = DispatchGroup()

                outDone.enter()
                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        outDone.leave()
                    } else {
                        let exceeded = buffers.withLock { state -> Bool in
                            if state.out.count + chunk.count > maxStdoutBytes {
                                state.overflow = true
                                return true
                            }
                            state.out.append(chunk)
                            return false
                        }
                        if exceeded {
                            handle.readabilityHandler = nil
                            if process.isRunning { process.terminate() }
                            outDone.leave()
                        }
                    }
                }

                Self.attachStderrReader(stderrPipe, buffers: buffers, group: outDone)

                process.terminationHandler = { finished in
                    outDone.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        let data = buffers.withLock { $0 }
                        if data.overflow {
                            continuation.resume(throwing: VFSError.ioError(L10n.f("archive.err.output_limit", "Превышен лимит вывода процесса (%d байт)", maxStdoutBytes)))
                        } else {
                            continuation.resume(returning: ArchiveProcessResult(
                                exitCode: finished.terminationStatus, stdout: data.out, stderr: data.err
                            ))
                        }
                    }
                }

                do {
                    try process.run()
                    if let stdinPipe, let stdinData {
                        DispatchQueue.global(qos: .userInitiated).async {
                            try? stdinPipe.fileHandleForWriting.write(contentsOf: stdinData)
                            try? stdinPipe.fileHandleForWriting.close()
                        }
                    }
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Потоково перенаправляет stdout процесса в файл без накопления вывода в оперативной памяти.
    public func runToFile(
        executablePath: String,
        arguments: [String],
        outputFileURL: URL,
        currentDirectory: URL? = nil
    ) async throws -> ArchiveProcessResult {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw VFSError.unsupportedOperation(L10n.f("archive.err.tool_not_found", "Утилита не найдена: %@", executablePath))
        }
        guard FileManager.default.createFile(atPath: outputFileURL.path, contents: nil) else {
            throw VFSError.ioError(L10n.f("sync.err.temp_create_failed", "Не удалось создать временный файл: %@", outputFileURL.path))
        }
        let outputHandle = try FileHandle(forWritingTo: outputFileURL)
        let process = makeProcess(executablePath: executablePath, arguments: arguments, currentDirectory: currentDirectory)
        let stderrPipe = Pipe()
        process.standardOutput = outputHandle
        process.standardError = stderrPipe

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let buffers = OSAllocatedUnfairLock<(out: Data, err: Data, overflow: Bool)>(
                    initialState: (Data(), Data(), false)
                )
                let errDone = DispatchGroup()
                Self.attachStderrReader(stderrPipe, buffers: buffers, group: errDone)

                process.terminationHandler = { finished in
                    errDone.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        try? outputHandle.close()
                        let err = buffers.withLock { $0.err }
                        continuation.resume(returning: ArchiveProcessResult(
                            exitCode: finished.terminationStatus, stdout: Data(), stderr: err
                        ))
                    }
                }

                do {
                    try process.run()
                } catch {
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    try? outputHandle.close()
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private func makeProcess(executablePath: String, arguments: [String], currentDirectory: URL?) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }
        return process
    }

    private static func attachStderrReader(
        _ pipe: Pipe,
        buffers: OSAllocatedUnfairLock<(out: Data, err: Data, overflow: Bool)>,
        group: DispatchGroup
    ) {
        group.enter()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
            } else {
                buffers.withLock { state in
                    if state.err.count < defaultMaxStderrBytes {
                        let remaining = defaultMaxStderrBytes - state.err.count
                        state.err.append(chunk.prefix(remaining))
                    }
                }
            }
        }
    }
}
