import CoreModels
import Darwin
import Foundation
import os

/// Наблюдатель за изменениями в директории на базе `DispatchSource` (`O_EVTONLY`).
public final class DirectoryWatcher: Sendable {
    private struct State: @unchecked Sendable {
        var source: (any DispatchSourceFileSystemObject)?
        var debounceTask: Task<Void, Never>?
        var isStopped: Bool = false
    }

    private let state = OSAllocatedUnfairLock<State>(initialState: State())
    private let queue: DispatchQueue
    private let debounceDuration: Duration
    private let onChange: @Sendable () -> Void

    public let directoryURL: URL

    public init(
        directoryURL: URL,
        debounceInterval: TimeInterval = 0.12,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.directoryURL = directoryURL.standardizedFileURL
        self.debounceDuration = .milliseconds(max(1, Int(debounceInterval * 1000)))
        self.onChange = onChange
        self.queue = DispatchQueue(label: "com.maccommander.directory-watcher.\(UUID().uuidString)")
    }

    deinit {
        stop()
    }

    /// Запускает наблюдение за файловой системой в целевой директории.
    public func start() throws {
        let path = directoryURL.path
        let fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else {
            throw VFSError.ioError("Не удалось открыть \(path) для наблюдения: \(String(cString: Darwin.strerror(errno)))")
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib, .link],
            queue: queue
        )

        // Закрываем O_EVTONLY строго в setCancelHandler.
        source.setCancelHandler {
            Darwin.close(fd)
        }

        source.setEventHandler { [weak self] in
            self?.scheduleDebouncedNotification()
        }

        let previousSource: (any DispatchSourceFileSystemObject)? = state.withLock { current in
            let prev = current.source
            current.source = source
            current.isStopped = false
            return prev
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
        let delay = debounceDuration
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

        let previousTask = state.withLock { current -> Task<Void, Never>? in
            if current.isStopped {
                return nil
            }
            let prev = current.debounceTask
            current.debounceTask = newTask
            return prev
        }
        previousTask?.cancel()

        if state.withLock({ $0.isStopped }) {
            newTask.cancel()
        }
    }
}
