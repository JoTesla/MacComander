import CoreModels
import Darwin
import Foundation
import SwiftUI

/// Сессия встроенного PTY-терминала на базе `posix_openpt` (без `forkpty`).
@MainActor
public final class PTYTerminalSession: ObservableObject {
    private enum TerminalEvent: Sendable {
        case data(Data)
        case reset
        case display(CGFloat, Bool, RGBAColor?)
    }

    @Published public private(set) var output: String = ""
    @Published public private(set) var attributedOutput: AttributedString = AttributedString()
    @Published public private(set) var isRunning = false
    @Published public var commandInput: String = ""

    private var masterFD: Int32 = -1
    private var masterHandle: FileHandle?
    private var process: Process?
    private var lastSyncedPath: String = ""
    private var streamContinuation: AsyncStream<TerminalEvent>.Continuation?
    private var consumerTask: Task<Void, Never>?
    private var displayFontSize: CGFloat = 12
    private var isDarkMode: Bool = true
    private var defaultForeground: RGBAColor?
    private var lastWindowCols: UInt16 = 120
    private var lastWindowRows: UInt16 = 32

    public init() {}

    deinit {
        streamContinuation?.finish()
        consumerTask?.cancel()
        if masterFD >= 0 { Darwin.close(masterFD) }
    }

    /// Запускает `/bin/zsh`, подключённый к псевдотерминалу POSIX.
    public func start(initialDirectory: URL) {
        guard !isRunning else { return }
        let master = Darwin.posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0 else {
            appendSystemMessage("Ошибка: posix_openpt завершился с кодом \(errno)\n")
            return
        }
        guard Darwin.grantpt(master) == 0, Darwin.unlockpt(master) == 0, let slaveNamePtr = Darwin.ptsname(master) else {
            Darwin.close(master)
            appendSystemMessage("Ошибка: не удалось инициализировать PTY slave\n")
            return
        }
        applyWindowSize(fd: master, columns: lastWindowCols, rows: lastWindowRows)
        let slavePath = String(cString: slaveNamePtr)
        let slave = Darwin.open(slavePath, O_RDWR)
        guard slave >= 0 else {
            Darwin.close(master)
            appendSystemMessage("Ошибка: не удалось открыть \(slavePath)\n")
            return
        }
        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let masterHandle = FileHandle(fileDescriptor: master, closeOnDealloc: false)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-l"]
        proc.currentDirectoryURL = initialDirectory
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        proc.environment = env
        proc.standardInput = slaveHandle
        proc.standardOutput = slaveHandle
        proc.standardError = slaveHandle
        self.masterFD = master
        self.masterHandle = masterHandle
        self.process = proc
        self.lastSyncedPath = initialDirectory.standardizedFileURL.path
        let continuation = startOutputPipeline()
        masterHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { continuation.yield(.data(data)) }
        }
        proc.terminationHandler = { [weak self] terminatedProc in
            Task { @MainActor [weak self] in
                guard let self, self.process === terminatedProc else { return }
                self.drainRemainingOutput()
                self.cleanupResources()
            }
        }
        do {
            try proc.run()
            isRunning = true
        } catch {
            appendSystemMessage("Не удалось запустить /bin/zsh: \(error.localizedDescription)\n")
            stop()
        }
    }

    /// Обновляет параметры рендеринга ANSI-буфера.
    public func configureDisplay(fontSize: CGFloat, isDarkMode: Bool, defaultForeground: RGBAColor? = nil) {
        guard displayFontSize != fontSize || self.isDarkMode != isDarkMode || self.defaultForeground != defaultForeground else { return }
        displayFontSize = fontSize; self.isDarkMode = isDarkMode; self.defaultForeground = defaultForeground
        streamContinuation?.yield(.display(fontSize, isDarkMode, defaultForeground))
    }

    /// Обновляет размер окна PTY через `TIOCSWINSZ`.
    public func updateWindowSize(columns: Int, rows: Int) {
        let clampedCols = UInt16(max(40, min(500, columns)))
        let clampedRows = UInt16(max(6, min(200, rows)))
        guard clampedCols != lastWindowCols || clampedRows != lastWindowRows else { return }
        lastWindowCols = clampedCols
        lastWindowRows = clampedRows
        if masterFD >= 0 {
            applyWindowSize(fd: masterFD, columns: clampedCols, rows: clampedRows)
        }
    }

    /// Очищает экранный буфер и историю ANSI-парсера.
    public func clear() {
        streamContinuation?.yield(.reset)
        output = ""
        attributedOutput = AttributedString()
    }

    /// Отправляет команду в PTY с переводом строки.
    public func sendCommand(_ command: String) {
        let trimmed = command
        sendRaw("\(trimmed)\n")
        commandInput = ""
    }

    /// Синхронизирует рабочую директорию терминала с активной панелью.
    public func syncDirectory(to url: URL) {
        let path = url.standardizedFileURL.path
        guard isRunning, path != lastSyncedPath else { return }
        lastSyncedPath = path
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        sendRaw("cd '\(escaped)'\n")
    }

    /// Завершает процесс оболочки и закрывает дескриптор master PTY.
    public func stop() {
        masterHandle?.readabilityHandler = nil
        if let proc = process, proc.isRunning { proc.terminate() }
        streamContinuation?.finish(); streamContinuation = nil
        consumerTask?.cancel(); consumerTask = nil
        cleanupResources()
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
        streamContinuation?.finish()
        streamContinuation = nil
    }

    private func cleanupResources() {
        masterHandle?.readabilityHandler = nil
        masterHandle = nil
        if masterFD >= 0 { Darwin.close(masterFD); masterFD = -1 }
        process = nil
        isRunning = false
    }

    private func startOutputPipeline() -> AsyncStream<TerminalEvent>.Continuation {
        streamContinuation?.finish()
        consumerTask?.cancel()
        let (stream, continuation) = AsyncStream<TerminalEvent>.makeStream()
        let initialFont = displayFontSize
        let initialDark = isDarkMode
        let initialFG = defaultForeground
        streamContinuation = continuation
        consumerTask = Task.detached(priority: .userInitiated) { [weak self] in
            var parser = TerminalANSIParser(maxLines: 1500)
            var fontSize = initialFont
            var dark = initialDark
            var fg = initialFG
            for await event in stream {
                if Task.isCancelled { break }
                switch event {
                case .data(let chunk): parser.feed(chunk)
                case .reset: parser.reset()
                case .display(let size, let isDark, let customFG): fontSize = size; dark = isDark; fg = customFG
                }
                let plain = parser.plainText
                let attr = parser.attributedString(fontSize: fontSize, isDarkMode: dark, defaultForeground: fg?.swiftUIColor)
                await MainActor.run { [weak self] in
                    self?.output = plain
                    self?.attributedOutput = attr
                }
            }
        }
        return continuation
    }

    private func applyWindowSize(fd: Int32, columns: UInt16, rows: UInt16) {
        var ws = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        _ = Darwin.ioctl(fd, TIOCSWINSZ, &ws)
    }
    private func appendSystemMessage(_ text: String) {
        output.append(text)
        var msg = AttributedString(text)
        msg.font = .system(size: displayFontSize, design: .monospaced)
        attributedOutput.append(msg)
    }
}

/// Выдвижная панель встроенного PTY-терминала.
public struct EmbeddedTerminalView: View {
    @StateObject private var session = PTYTerminalSession()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var appTheme
    let syncURL: URL?
    let scale: InterfaceScale
    let isRemotePanelActive: Bool
    let onClose: () -> Void

    public init(syncURL: URL?, scale: InterfaceScale, isRemotePanelActive: Bool = false, onClose: @escaping () -> Void) {
        self.syncURL = syncURL; self.scale = scale
        self.isRemotePanelActive = isRemotePanelActive; self.onClose = onClose
    }

    private var terminalFontSize: CGFloat { max(11, scale.fontSize - 1) }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Терминал (/bin/zsh)", systemImage: "terminal")
                    .font(.system(size: terminalFontSize, weight: .semibold))
                    .foregroundStyle(appTheme.resolvedPrimaryText)
                Text(TabAndTerminalTitleFormatter.terminalHeaderSubtitle(for: syncURL, isRemotePanelActive: isRemotePanelActive))
                    .font(.system(size: max(10, terminalFontSize - 1), design: .monospaced))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Закрыть", action: onClose).buttonStyle(.borderless).font(.system(size: terminalFontSize)).foregroundStyle(appTheme.resolvedSecondaryText)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        Group {
                            if session.output.isEmpty { Text("Терминал готов...").foregroundStyle(appTheme.resolvedSecondaryText) }
                            else { Text(session.attributedOutput) }
                        }
                        .font(.system(size: terminalFontSize, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8).id("terminal-bottom")
                    }
                    .background(appTheme.isAdaptiveSystemDefault ? Color.clear : appTheme.terminal.background.swiftUIColor)
                    .onChange(of: session.output) { _, _ in proxy.scrollTo("terminal-bottom", anchor: .bottom) }
                }
                .onAppear { updateTerminalSize(geo.size) }
                .onChange(of: geo.size) { _, newSize in updateTerminalSize(newSize) }
            }
            Divider()
            HStack(spacing: 6) {
                Text("$").font(.system(size: terminalFontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(appTheme.resolvedAccentColor)
                TextField("Введите команду...", text: $session.commandInput)
                    .textFieldStyle(.plain)
                    .foregroundStyle(appTheme.resolvedPrimaryText)
                    .font(.system(size: terminalFontSize, design: .monospaced))
                    .onSubmit { session.sendCommand(session.commandInput) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .frame(height: 190)
        .surfaceCard(isActive: true)
        .onAppear { applyDisplayTheme(); session.start(initialDirectory: syncURL ?? FileManager.default.homeDirectoryForCurrentUser) }
        .onChange(of: colorScheme) { _, _ in applyDisplayTheme() }
        .onChange(of: appTheme.id) { _, _ in applyDisplayTheme() }
        .onChange(of: terminalFontSize) { _, _ in applyDisplayTheme() }
        .onChange(of: syncURL) { _, url in if let url { session.syncDirectory(to: url) } }
        .onDisappear { session.stop() }
    }
    private func applyDisplayTheme() {
        let dark = appTheme.isAdaptiveSystemDefault ? (colorScheme == .dark) : appTheme.isDark
        session.configureDisplay(fontSize: terminalFontSize, isDarkMode: dark, defaultForeground: appTheme.isAdaptiveSystemDefault ? nil : appTheme.terminal.foreground)
    }

    private func updateTerminalSize(_ size: CGSize) {
        let charWidth = max(6.0, terminalFontSize * 0.62)
        let lineHeight = max(12.0, terminalFontSize * 1.35)
        let cols = Int(max(40, (size.width - 16) / charWidth))
        let rows = Int(max(6, (size.height - 16) / lineHeight))
        session.updateWindowSize(columns: cols, rows: rows)
    }
}
