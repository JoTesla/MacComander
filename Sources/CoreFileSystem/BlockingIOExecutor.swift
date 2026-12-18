import Foundation
import os

/// Ограниченный пул очередей для блокирующих операций ФС вне кооперативного пула Swift Concurrency.
private final class BlockingIOPool: @unchecked Sendable {
    static let shared = BlockingIOPool()
    let queue: OperationQueue

    private init() {
        let queue = OperationQueue()
        queue.name = "com.maccomander.fs.blocking-io"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = max(4, min(6, ProcessInfo.processInfo.activeProcessorCount))
        self.queue = queue
    }
}

/// Исполнитель потенциально зависающих системных операций ФС на выделенном пуле очередей вне Swift Concurrency.
public enum BlockingIOExecutor {
    /// Запускает блокирующую работу в ограниченном пуле и немедленно завершает ожидание при отмене `Task`.
    public static func run<T: Sendable>(
        label: String,
        qos: DispatchQoS = .userInitiated,
        _ work: @escaping @Sendable (_ isCancelled: @Sendable () -> Bool) throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let continuationBox = OSAllocatedUnfairLock<CheckedContinuation<T, Error>?>(initialState: nil)
        let cancelledBox = OSAllocatedUnfairLock<Bool>(initialState: false)
        let operationBox = OSAllocatedUnfairLock<Operation?>(initialState: nil)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let shouldAbort = cancelledBox.withLock { isCancelled -> Bool in
                    if isCancelled { return true }
                    continuationBox.withLock { $0 = continuation }
                    return false
                }
                if shouldAbort {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                let operation = BlockOperation {
                    let result: Result<T, Error>
                    if cancelledBox.withLock({ $0 }) {
                        result = .failure(CancellationError())
                    } else {
                        result = autoreleasepool {
                            Result { try work { cancelledBox.withLock { $0 } } }
                        }
                    }
                    let pending = continuationBox.withLock { cont -> CheckedContinuation<T, Error>? in
                        let current = cont
                        cont = nil
                        return current
                    }
                    operationBox.withLock { $0 = nil }
                    pending?.resume(with: result)
                }
                operation.name = label
                operation.qualityOfService = mapQoS(qos)
                operationBox.withLock { $0 = operation }

                if cancelledBox.withLock({ $0 }) {
                    operation.cancel()
                    let pending = continuationBox.withLock { cont -> CheckedContinuation<T, Error>? in
                        let current = cont
                        cont = nil
                        return current
                    }
                    operationBox.withLock { $0 = nil }
                    pending?.resume(throwing: CancellationError())
                    return
                }
                BlockingIOPool.shared.queue.addOperation(operation)
            }
        } onCancel: {
            let (pending, operation) = cancelledBox.withLock { flag -> (CheckedContinuation<T, Error>?, Operation?) in
                flag = true
                let cont = continuationBox.withLock { box -> CheckedContinuation<T, Error>? in
                    let current = box
                    box = nil
                    return current
                }
                let op = operationBox.withLock { box -> Operation? in
                    let current = box
                    box = nil
                    return current
                }
                return (cont, op)
            }
            operation?.cancel()
            pending?.resume(throwing: CancellationError())
        }
    }

    private static func mapQoS(_ qos: DispatchQoS) -> QualityOfService {
        switch qos.qosClass {
        case .userInteractive:
            return .userInteractive
        case .userInitiated:
            return .userInitiated
        case .utility:
            return .utility
        case .background:
            return .background
        default:
            return .default
        }
    }
}
