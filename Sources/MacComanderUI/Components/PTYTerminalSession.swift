import CoreFileSystem
import CoreModels
import Darwin
import Foundation
import SwiftUI

/// Сессия встроенного PTY-терминала на базе `posix_openpt` (без `forkpty`) с автодополнением и историей.
@MainActor
public final class PTYTerminalSession: ObservableObject {
    private enum TerminalEvent: Sendable { case data(Data), reset, display(CGFloat, Bool, RGBAColor?) }

    @Published public private(set) var output: String = ""
    @Published public private(set) var attributedOutput: AttributedString = AttributedString()
    @Published public private(set) var isRunning = false
    public private(set) var isStarted = false
    @Published public var commandInput: String = ""
    @Published public var requestedCursorUTF16Offset: Int?
    @Published public internal(set) var completions: [TerminalCompletionItem] = []
    @Published public internal(set) var selectedCompletionIndex: Int?
    @Published public private(set) var focusRequestToken: Int = 0

    private var masterFD: Int32 = -1
    private var masterHandle: FileHandle?
    var process: Process?
    var lastSyncedPath: String = ""
    var currentDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var streamContinuation: AsyncStream<TerminalEvent>.Continuation?
    private var consumerTask: Task<Void, Never>?
    private var displayFontSize: CGFloat = 12
    private var isDarkMode: Bool = true
    private var defaultForeground: RGBAColor?
    private var lastWindowCols: UInt16 = 120
    private var lastWindowRows: UInt16 = 32

    var commandHistory: [String] = []
    var historyCursor: Int?
    var historyDraft: String = ""
    var cachedPathCommands: [String] = []
    var completionBaseInput: String?
    var completionBaseResult: TerminalCompletionResult?
    var completionTask: Task<Void, Never>?
    var completionGeneration: UInt64 = 0
    var isApplyingCompletionOrHistory = false
    var preloadedOnce = false

    public init() {}

    deinit {
        streamContinuation?.finish(); consumerTask?.cancel(); completionTask?.cancel()
        if masterFD >= 0 { Darwin.close(masterFD) }
    }

    /// Запускает сессию только один раз, пока она не остановлена через `stop()`.
    public func startIfNeeded(initialDirectory: URL?) {
        guard !isStarted && !isRunning else { return }
        start(initialDirectory: initialDirectory ?? FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Запускает `/bin/zsh` в интерактивном login-режиме на псевдотерминале POSIX.
    public func start(initialDirectory: URL) {
        guard !isRunning else { return }
        let master = Darwin.posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0 else { appendSystemMessage(L10n.f("terminal.err_openpt", "Ошибка: posix_openpt завершился с кодом %d\n", errno)); return }
        guard Darwin.grantpt(master) == 0, Darwin.unlockpt(master) == 0, let slaveNamePtr = Darwin.ptsname(master) else {
            Darwin.close(master); appendSystemMessage(L10n.t("terminal.err_pts", "Ошибка: не удалось инициализировать PTY slave\n")); return
        }
        applyWindowSize(fd: master, columns: lastWindowCols, rows: lastWindowRows)
        let slavePath = String(cString: slaveNamePtr)
        let slave = Darwin.open(slavePath, O_RDWR)
        guard slave >= 0 else { Darwin.close(master); appendSystemMessage(L10n.f("terminal.err_open_slave", "Ошибка: не удалось открыть %@\n", slavePath)); return }
        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let masterHandle = FileHandle(fileDescriptor: master, closeOnDealloc: false)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-i", "-l"]
        proc.currentDirectoryURL = initialDirectory
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        proc.environment = env
        proc.standardInput = slaveHandle; proc.standardOutput = slaveHandle; proc.standardError = slaveHandle
        self.masterFD = master; self.masterHandle = masterHandle; self.process = proc
        self.currentDirectoryURL = initialDirectory.standardizedFileURL
        self.lastSyncedPath = self.currentDirectoryURL.path
        let continuation = startOutputPipeline()
        masterHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { continuation.yield(.data(data)) }
        }
        proc.terminationHandler = { [weak self] terminatedProc in
            Task { @MainActor [weak self] in
                guard let self, self.process === terminatedProc else { return }
                self.drainRemainingOutput(); self.cleanupResources()
            }
        }
        do { try proc.run(); isRunning = true; isStarted = true } catch { appendSystemMessage(L10n.f("terminal.err_start_zsh", "Не удалось запустить /bin/zsh: %@\n", error.localizedDescription)); stop() }
    }

    public func configureDisplay(fontSize: CGFloat, isDarkMode: Bool, defaultForeground: RGBAColor? = nil) {
        guard displayFontSize != fontSize || self.isDarkMode != isDarkMode || self.defaultForeground != defaultForeground else { return }
        displayFontSize = fontSize; self.isDarkMode = isDarkMode; self.defaultForeground = defaultForeground
        streamContinuation?.yield(.display(fontSize, isDarkMode, defaultForeground))
    }

    public func updateWindowSize(columns: Int, rows: Int) {
        let cols = UInt16(max(40, min(500, columns))), rowsClamped = UInt16(max(6, min(200, rows)))
        guard cols != lastWindowCols || rowsClamped != lastWindowRows else { return }
        lastWindowCols = cols; lastWindowRows = rowsClamped
        if masterFD >= 0 { applyWindowSize(fd: masterFD, columns: cols, rows: rowsClamped) }
    }

    public func clear() { streamContinuation?.yield(.reset); output = ""; attributedOutput = AttributedString() }

    public func sendCommand(_ command: String) {
        sendRaw("\(command)\n")
        let nonEmpty = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if !nonEmpty.isEmpty && commandHistory.last != nonEmpty { commandHistory.append(nonEmpty) }
        if let resolved = TerminalCompletionEngine.resolveDirectoryAfterCD(command: command, currentDirectory: resolvedCurrentDirectory()) {
            currentDirectoryURL = resolved; lastSyncedPath = resolved.path
        }
        historyCursor = nil; historyDraft = ""; dismissCompletions()
        setInputProgrammatically("", cursorUTF16Offset: 0)
    }

    public func syncDirectory(to url: URL) {
        let standardized = url.standardizedFileURL
        guard isRunning, standardized.path != lastSyncedPath else { return }
        lastSyncedPath = standardized.path; currentDirectoryURL = standardized
        sendRaw("cd '\(standardized.path.replacingOccurrences(of: "'", with: "'\\''"))'\n")
    }

    public func stop() {
        completionTask?.cancel(); masterHandle?.readabilityHandler = nil
        if let proc = process, proc.isRunning { proc.terminate() }
        streamContinuation?.finish(); streamContinuation = nil
        consumerTask?.cancel(); consumerTask = nil; cleanupResources()
    }

    public func sendInterrupt() {
        sendRaw("\u{03}"); historyCursor = nil; historyDraft = ""; dismissCompletions()
        setInputProgrammatically("", cursorUTF16Offset: 0)
    }

    public func sendEOF() { if commandInput.isEmpty { sendRaw("\u{04}") } }
    public func clearInput() { dismissCompletions(); setInputProgrammatically("", cursorUTF16Offset: 0) }
    public func requestInputFocus() { focusRequestToken &+= 1 }

    func setInputProgrammatically(_ text: String, cursorUTF16Offset: Int?) {
        isApplyingCompletionOrHistory = true
        commandInput = text; requestedCursorUTF16Offset = cursorUTF16Offset
        isApplyingCompletionOrHistory = false
    }

    private func sendRaw(_ text: String) {
        guard let masterHandle, let data = text.data(using: .utf8) else { return }
        try? masterHandle.write(contentsOf: data)
    }

    private func drainRemainingOutput() {
        guard let handle = masterHandle else { return }
        handle.readabilityHandler = nil
        let tail = handle.availableData
        if !tail.isEmpty { streamContinuation?.yield(.data(tail)) }
        streamContinuation?.finish(); streamContinuation = nil
    }

    private func cleanupResources() {
        masterHandle?.readabilityHandler = nil; masterHandle = nil
        if masterFD >= 0 { Darwin.close(masterFD); masterFD = -1 }
        process = nil; isRunning = false; isStarted = false
    }

    private func startOutputPipeline() -> AsyncStream<TerminalEvent>.Continuation {
        streamContinuation?.finish(); consumerTask?.cancel()
        let (stream, continuation) = AsyncStream<TerminalEvent>.makeStream()
        let initialFont = displayFontSize, initialDark = isDarkMode, initialFG = defaultForeground
        streamContinuation = continuation
        consumerTask = Task.detached(priority: .userInitiated) { [weak self] in
            var parser = TerminalANSIParser(maxLines: 1500)
            var fontSize = initialFont, dark = initialDark, fg = initialFG
            for await event in stream {
                if Task.isCancelled { break }
                switch event {
                case .data(let chunk): parser.feed(chunk)
                case .reset: parser.reset()
                case .display(let size, let isDark, let customFG): fontSize = size; dark = isDark; fg = customFG
                }
                let plain = parser.plainText
                let attr = parser.attributedString(fontSize: fontSize, isDarkMode: dark, defaultForeground: fg?.swiftUIColor)
                await MainActor.run { [weak self] in self?.output = plain; self?.attributedOutput = attr }
            }
        }
        return continuation
    }

    private func applyWindowSize(fd: Int32, columns: UInt16, rows: UInt16) {
        var ws = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        _ = Darwin.ioctl(fd, TIOCSWINSZ, &ws)
    }

    private func appendSystemMessage(_ text: String) {
        output.append(text); var msg = AttributedString(text)
        msg.font = .system(size: displayFontSize, design: .monospaced); attributedOutput.append(msg)
    }
}
