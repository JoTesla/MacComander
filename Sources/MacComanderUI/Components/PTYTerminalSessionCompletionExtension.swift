import CoreFileSystem
import Darwin
import Foundation

public extension PTYTerminalSession {
    /// Возвращает актуальную рабочую директорию процесса zsh через `proc_pidinfo` или локальный fallback.
    func resolvedCurrentDirectory() -> URL {
        if let pid = process?.processIdentifier, pid > 0, let live = Self.processWorkingDirectory(pid: pid) {
            currentDirectoryURL = live
            return live
        }
        return currentDirectoryURL
    }

    /// Предзагружает `$PATH` и `~/.zsh_history` на выделенной фоновой очереди.
    func preloadCompletionData() {
        guard !preloadedOnce else { return }
        preloadedOnce = true
        Task { [weak self] in
            let loaded = try? await BlockingIOExecutor.run(label: "com.maccomander.terminal.preload") { _ in
                (TerminalCompletionEngine.loadPathCommands(), TerminalCompletionEngine.loadZshHistory())
            }
            guard let self, let (cmds, hist) = loaded else { return }
            self.cachedPathCommands = cmds
            if !hist.isEmpty {
                let existing = Set(self.commandHistory)
                self.commandHistory = hist.filter { !existing.contains($0) } + self.commandHistory
            }
        }
    }

    func handleUserInputChanged(_ newValue: String, cursorUTF16Offset: Int?) {
        guard !isApplyingCompletionOrHistory else { return }
        completionBaseInput = nil
        completionBaseResult = nil
        selectedCompletionIndex = nil
        historyCursor = nil
        completionGeneration &+= 1
        let gen = completionGeneration
        completionTask?.cancel()

        if newValue.trimmingCharacters(in: .whitespaces).isEmpty {
            completions = []
            return
        }

        let dir = resolvedCurrentDirectory()
        let cmds = cachedPathCommands
        let hist = commandHistory
        completionTask = Task { [weak self] in
            let result = try? await BlockingIOExecutor.run(label: "com.maccomander.terminal.complete") { isCancelled in
                if isCancelled() {
                    return TerminalCompletionResult(tokenRange: newValue.startIndex..<newValue.startIndex, tokenText: "", items: [], commonPrefix: nil)
                }
                return TerminalCompletionEngine.complete(
                    input: newValue,
                    cursorUTF16Offset: cursorUTF16Offset,
                    currentDirectory: dir,
                    pathCommands: cmds,
                    history: hist
                )
            }
            guard let self, !Task.isCancelled, self.completionGeneration == gen, self.commandInput == newValue, let result else { return }
            self.completions = result.items
        }
    }

    func handleTabCompletion(reverse: Bool = false, cursorUTF16Offset: Int? = nil) {
        if advanceCompletionCycle(reverse: reverse) { return }
        let dir = resolvedCurrentDirectory()
        if dir.path.hasPrefix("/Volumes/") {
            let snapshot = commandInput
            let cmds = cachedPathCommands
            let hist = commandHistory
            completionGeneration &+= 1
            let gen = completionGeneration
            completionTask?.cancel()
            completionTask = Task { [weak self] in
                let result = try? await BlockingIOExecutor.run(label: "com.maccomander.terminal.tab") { _ in
                    TerminalCompletionEngine.complete(
                        input: snapshot,
                        cursorUTF16Offset: cursorUTF16Offset,
                        currentDirectory: dir,
                        pathCommands: cmds,
                        history: hist
                    )
                }
                guard let self, !Task.isCancelled, self.completionGeneration == gen, self.commandInput == snapshot, let result else { return }
                self.applyTabResult(result, forInput: snapshot, reverse: reverse)
            }
        } else {
            handleTabCompletionSync(reverse: reverse, cursorUTF16Offset: cursorUTF16Offset)
        }
    }

    func handleTabCompletionSync(reverse: Bool = false, cursorUTF16Offset: Int? = nil) {
        if advanceCompletionCycle(reverse: reverse) { return }
        let snapshot = commandInput
        let result = TerminalCompletionEngine.complete(
            input: snapshot,
            cursorUTF16Offset: cursorUTF16Offset,
            currentDirectory: resolvedCurrentDirectory(),
            pathCommands: cachedPathCommands,
            history: commandHistory
        )
        applyTabResult(result, forInput: snapshot, reverse: reverse)
    }

    func configureForTesting(directory: URL, pathCommands: [String] = [], history: [String] = []) {
        currentDirectoryURL = directory.standardizedFileURL
        lastSyncedPath = currentDirectoryURL.path
        cachedPathCommands = pathCommands
        commandHistory = history
        preloadedOnce = true
    }

    func applyCompletionItem(_ item: TerminalCompletionItem) {
        let base = completionBaseInput ?? commandInput
        let result = completionBaseResult ?? TerminalCompletionEngine.complete(
            input: base,
            cursorUTF16Offset: nil,
            currentDirectory: resolvedCurrentDirectory(),
            pathCommands: cachedPathCommands,
            history: commandHistory
        )
        let applied = TerminalCompletionEngine.applyCompletion(item, to: base, result: result)
        dismissCompletions()
        setInputProgrammatically(applied.text, cursorUTF16Offset: applied.cursorUTF16Offset)
        requestInputFocus()
    }

    func dismissCompletions() {
        completionTask?.cancel()
        completions = []
        selectedCompletionIndex = nil
        completionBaseInput = nil
        completionBaseResult = nil
    }

    func navigateHistoryUp() {
        guard !commandHistory.isEmpty else { return }
        dismissCompletions()
        if let cur = historyCursor {
            historyCursor = max(0, cur - 1)
        } else {
            historyDraft = commandInput
            historyCursor = commandHistory.count - 1
        }
        let text = commandHistory[historyCursor!]
        setInputProgrammatically(text, cursorUTF16Offset: text.utf16.count)
    }

    func navigateHistoryDown() {
        guard let cur = historyCursor else { return }
        dismissCompletions()
        if cur + 1 < commandHistory.count {
            historyCursor = cur + 1
            let text = commandHistory[historyCursor!]
            setInputProgrammatically(text, cursorUTF16Offset: text.utf16.count)
        } else {
            historyCursor = nil
            setInputProgrammatically(historyDraft, cursorUTF16Offset: historyDraft.utf16.count)
        }
    }

    private func advanceCompletionCycle(reverse: Bool) -> Bool {
        guard let base = completionBaseInput, let baseResult = completionBaseResult, !completions.isEmpty else { return false }
        let count = completions.count
        let nextIndex = selectedCompletionIndex.map { reverse ? ($0 - 1 + count) % count : ($0 + 1) % count } ?? (reverse ? count - 1 : 0)
        selectedCompletionIndex = nextIndex
        let applied = TerminalCompletionEngine.applyCompletion(completions[nextIndex], to: base, result: baseResult)
        setInputProgrammatically(applied.text, cursorUTF16Offset: applied.cursorUTF16Offset)
        return true
    }

    private func applyTabResult(_ result: TerminalCompletionResult, forInput input: String, reverse: Bool) {
        guard !result.items.isEmpty else { return }
        if result.items.count == 1 {
            let applied = TerminalCompletionEngine.applyCompletion(result.items[0], to: input, result: result)
            dismissCompletions()
            setInputProgrammatically(applied.text, cursorUTF16Offset: applied.cursorUTF16Offset)
            return
        }
        if let prefix = result.commonPrefix, !result.items.allSatisfy(\.replacesFullInput), prefix.count > result.tokenText.count {
            var updated = input
            updated.replaceSubrange(result.tokenRange, with: prefix)
            let endIdx = updated.index(updated.startIndex, offsetBy: updated.distance(from: updated.startIndex, to: result.tokenRange.lowerBound) + prefix.count)
            completions = result.items
            selectedCompletionIndex = nil
            completionBaseInput = nil
            completionBaseResult = nil
            setInputProgrammatically(updated, cursorUTF16Offset: updated[..<endIdx].utf16.count)
            return
        }
        completionBaseInput = input
        completionBaseResult = result
        completions = result.items
        let idx = reverse ? (result.items.count - 1) : 0
        selectedCompletionIndex = idx
        let applied = TerminalCompletionEngine.applyCompletion(result.items[idx], to: input, result: result)
        setInputProgrammatically(applied.text, cursorUTF16Offset: applied.cursorUTF16Offset)
    }

    private static func processWorkingDirectory(pid: pid_t) -> URL? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard Darwin.proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty ? nil : URL(fileURLWithPath: path).standardizedFileURL
    }
}
