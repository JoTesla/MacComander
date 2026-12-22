import CoreModels
import Darwin
import Foundation
import os

/// Наблюдатель за изменениями в директории на базе `DispatchSource` (`O_EVTONLY`).
public final class DirectoryWatcher: Sendable {
    private static let sharedQueue = DispatchQueue(label: "com.maccomander.fs.watcher", qos: .utility)

    private struct State: @unchecked Sendable {
        var source: (any DispatchSourceFileSystemObject)?
        var debounceTask: Task<Void, Never>?
        var isStopped: Bool = false
        var debounceDuration: Duration
    }

    private let state: OSAllocatedUnfairLock<State>
    private let onChange: @Sendable () -> Void

    public let directoryURL: URL

    public init(
        directoryURL: URL,
        debounceInterval: TimeInterval = 0.12,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.directoryURL = directoryURL.standardizedFileURL
        let duration: Duration = .milliseconds(max(1, Int(debounceInterval * 1000)))
        self.state = OSAllocatedUnfairLock(initialState: State(debounceDuration: duration))
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    /// Адаптивно обновляет интервал коалесценции событий ФС (например, при активной фоновой операции).
    public func setDebounceInterval(_ interval: TimeInterval) {
        let duration: Duration = .milliseconds(max(1, Int(interval * 1000)))
        state.withLock { $0.debounceDuration = duration }
    }

    /// Запускает наблюдение за файловой системой асинхронно на очереди наблюдателя, не блокируя главный поток.
    public func startAsync() {
        state.withLock { $0.isStopped = false }
        Self.sharedQueue.async { [weak self] in
            guard let self else { return }
            let stopped = self.state.withLock { $0.isStopped }
            guard !stopped else { return }
            try? self.start()
        }
    }

    /// Запускает наблюдение за файловой системой в целевой директории.
    public func start() throws {
        if state.withLock({ $0.isStopped }) {
            return
        }
        let path = directoryURL.path
        let fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else {
            throw VFSError.ioError(L10n.f("fs.err.watch_open_failed", "Не удалось открыть %@ для наблюдения: %@", path, String(cString: Darwin.strerror(errno))))
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib, .link],
            queue: Self.sharedQueue
        )

        // Закрываем O_EVTONLY строго в setCancelHandler.
        source.setCancelHandler {
            Darwin.close(fd)
        }

        source.setEventHandler { [weak self] in
            self?.scheduleDebouncedNotification()
        }

        let (previousSource, shouldAbort) = state.withLock { current -> ((any DispatchSourceFileSystemObject)?, Bool) in
            if current.isStopped {
                return (nil, true)
            }
            let prev = current.source
            current.source = source
            current.isStopped = false
            return (prev, false)
        }
        if shouldAbort {
            // Обязательно resume() после cancel(), иначе libdispatch не вызовет setCancelHandler на suspended-источнике.
            source.cancel()
            source.resume()
            return
        }
        previousSource?.cancel()
        source.resume()
    }

    /// Останавливает наблюдение и отменяет отложенные уведомления.
    public func stop() {
        let taskToCancel = state.withLock { current -> Task<Void, Never>? in
            current.isStopped = true
            current.source?.cancel()
            current.source = nil
            let task = current.debounceTask
            current.debounceTask = nil
            return task
        }
        taskToCancel?.cancel()
    }

    private func scheduleDebouncedNotification() {
        let delayOpt: Duration? = state.withLock { current in
            guard !current.isStopped, current.debounceTask == nil else {
                return nil
            }
            return current.debounceDuration
        }
        guard let delay = delayOpt else { return }

        let callback = onChange
        let newTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self else { return }
            let stopped = self.state.withLock { current -> Bool in
                current.debounceTask = nil
                return current.isStopped
            }
            if !stopped {
                callback()
            }
        }

        let shouldCancel = state.withLock { current -> Bool in
            if current.isStopped || current.debounceTask != nil {
                return true
            }
            current.debounceTask = newTask
            return false
        }
        if shouldCancel {
            newTask.cancel()
        }
    }
}
