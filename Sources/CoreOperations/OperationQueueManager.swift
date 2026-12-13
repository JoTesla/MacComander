import Foundation

/// Последовательный планировщик фоновых файловых операций с поддержкой отмены и ожидания.
public actor OperationQueueManager {
    private struct QueuedJob {
        let request: FileOperationRequest
        let resolver: ConflictResolver
    }

    private let worker: FileOperationsWorker
    private let store: OperationProgressStore
    private var queue: [QueuedJob] = []
    private var currentTask: Task<Void, Never>?
    private var currentID: UUID?
    private var cancelledIDs = Set<UUID>()
    private var finishedStatuses: [UUID: OperationStatus] = [:]
    private var waiters: [UUID: [CheckedContinuation<OperationStatus, Never>]] = [:]
    private var isProcessing = false

    public init(
        worker: FileOperationsWorker = FileOperationsWorker(),
        store: OperationProgressStore
    ) {
        self.worker = worker
        self.store = store
    }

    /// Ставит операцию в очередь и запускает обработку, если воркер свободен.
    @discardableResult
    public func enqueue(
        _ request: FileOperationRequest,
        conflictResolver: @escaping ConflictResolver = { _ in .replace }
    ) -> UUID {
        let initial = OperationProgressSnapshot(
            id: request.id,
            kind: request.kind,
            title: request.title,
            status: .queued
        )
        Task { @MainActor [store] in
            store.upsert(initial)
        }

        queue.append(QueuedJob(request: request, resolver: conflictResolver))
        startNextIfNeeded()
        return request.id
    }

    /// Ожидает завершения операции по идентификатору без поллинга.
    public func waitForOperation(id: UUID) async -> OperationStatus {
        if let status = finishedStatuses[id] {
            return status
        }
        return await withCheckedContinuation { continuation in
            waiters[id, default: []].append(continuation)
        }
    }

    /// Отменяет конкретную операцию в очереди или текущую выполняемую задачу.
    public func cancel(operationID: UUID) {
        cancelledIDs.insert(operationID)
        if currentID == operationID {
            currentTask?.cancel()
            return
        }
        if let idx = queue.firstIndex(where: { $0.request.id == operationID }) {
            let job = queue.remove(at: idx)
            let snapshot = OperationProgressSnapshot(
                id: job.request.id,
                kind: job.request.kind,
                title: job.request.title,
                status: .cancelled
            )
            Task { @MainActor [store] in
                store.upsert(snapshot)
            }
            recordCompletion(id: job.request.id, status: .cancelled)
        }
    }

    /// Отменяет текущую выполняемую операцию.
    public func cancelCurrent() {
        if let currentID {
            cancel(operationID: currentID)
        }
    }

    private func startNextIfNeeded() {
        guard !isProcessing, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        isProcessing = true
        currentID = job.request.id

        let worker = self.worker
        let store = self.store
        let request = job.request
        let resolver = job.resolver

        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let startTime = Date()
            var snapshot = OperationProgressSnapshot(
                id: request.id,
                kind: request.kind,
                title: request.title,
                status: .running
            )
            await MainActor.run {
                store.upsert(snapshot)
            }

            let finalStatus: OperationStatus
            do {
                let policy = ConflictPolicySession(resolver: resolver)
                let progressHandler: @Sendable (OperationProgressUpdate) -> Void = { update in
                    let elapsed = max(0.001, Date().timeIntervalSince(startTime))
                    let speed = Double(update.processedBytes) / elapsed
                    let remainingBytes = max(0, update.totalBytes - update.processedBytes)
                    let eta: Double? = speed > 0 ? Double(remainingBytes) / speed : nil
                    let updated = OperationProgressSnapshot(
                        id: request.id,
                        kind: request.kind,
                        title: request.title,
                        currentFileName: update.currentFileName,
                        processedFiles: update.processedFiles,
                        totalFiles: update.totalFiles,
                        processedBytes: update.processedBytes,
                        totalBytes: update.totalBytes,
                        bytesPerSecond: speed,
                        estimatedRemainingSeconds: eta,
                        status: .running
                    )
                    Task { @MainActor in
                        store.upsert(updated)
                    }
                }

                switch request.kind {
                case .copy:
                    guard let destination = request.destinationDirectory else { break }
                    try await worker.copyItems(
                        request.sources,
                        to: destination,
                        mask: request.mask,
                        conflictPolicy: policy,
                        onProgress: progressHandler
                    )
                case .move:
                    guard let destination = request.destinationDirectory else { break }
                    try await worker.moveItems(
                        request.sources,
                        to: destination,
                        mask: request.mask,
                        conflictPolicy: policy,
                        onProgress: progressHandler
                    )
                case .createDirectory:
                    if let destination = request.destinationDirectory, let name = request.newName {
                        try worker.createDirectory(named: name, in: destination)
                    }
                case .delete:
                    try worker.deleteItems(request.sources, moveToTrash: false)
                case .trash:
                    try worker.deleteItems(request.sources, moveToTrash: true)
                case .rename:
                    if let first = request.sources.first, let name = request.newName {
                        try worker.renameItem(at: first, toNewName: name)
                    }
                }

                finalStatus = .completed
            } catch is CancellationError {
                finalStatus = .cancelled
            } catch {
                finalStatus = .failed(error.localizedDescription)
            }

            snapshot.status = finalStatus
            await MainActor.run { store.upsert(snapshot) }
            await self?.finishCurrentJob(id: request.id, status: finalStatus)
        }
        currentTask = task
    }

    private func finishCurrentJob(id: UUID, status: OperationStatus) {
        currentTask = nil
        currentID = nil
        isProcessing = false
        recordCompletion(id: id, status: status)
        startNextIfNeeded()
    }

    private func recordCompletion(id: UUID, status: OperationStatus) {
        finishedStatuses[id] = status
        if let pending = waiters.removeValue(forKey: id) {
            for continuation in pending {
                continuation.resume(returning: status)
            }
        }
    }
}
