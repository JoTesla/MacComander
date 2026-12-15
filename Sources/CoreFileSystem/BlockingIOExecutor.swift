import Foundation
import os

/// Исполнитель потенциально зависающих системных операций ФС на выделенных GCD-очередях вне пула Swift Concurrency.
public enum BlockingIOExecutor {
    /// Запускает блокирующую работу на отдельной очереди и немедленно завершает ожидание при отмене `Task`.
    public static func run<T: Sendable>(
        label: String,
        qos: DispatchQoS = .userInitiated,
        _ work: @escaping @Sendable (_ isCancelled: @Sendable () -> Bool) throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let continuationBox = OSAllocatedUnfairLock<CheckedContinuation<T, Error>?>(initialState: nil)
        let cancelledBox = OSAllocatedUnfairLock<Bool>(initialState: false)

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
                let queue = DispatchQueue(label: label, qos: qos)
                queue.async {
                    let result: Result<T, Error>
                    if cancelledBox.withLock({ $0 }) {
                        result = .failure(CancellationError())
                    } else {
                        result = Result { try work { cancelledBox.withLock { $0 } } }
                    }
                    let pending = continuationBox.withLock { cont -> CheckedContinuation<T, Error>? in
                        let current = cont
                        cont = nil
                        return current
                    }
                    pending?.resume(with: result)
                }
            }
        } onCancel: {
            let pending = cancelledBox.withLock { flag -> CheckedContinuation<T, Error>? in
                flag = true
                return continuationBox.withLock { cont in
                    let current = cont
                    cont = nil
                    return current
                }
            }
            pending?.resume(throwing: CancellationError())
        }
    }
}
