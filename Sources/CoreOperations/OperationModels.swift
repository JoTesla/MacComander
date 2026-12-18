import Foundation

/// Тип фоновой файловой операции.
public enum OperationKind: String, Codable, Sendable {
    case copy
    case move
    case createDirectory
    case delete
    case trash
    case rename
}

/// Статус выполнения фоновой операции.
public enum OperationStatus: Equatable, Sendable {
    case queued, running, completed, cancelled, failed(String)
}

/// Запрос на выполнение файловой операции в очереди.
public struct FileOperationRequest: Identifiable, Sendable {
    public let id: UUID
    public let kind: OperationKind
    public let title: String
    public let sources: [URL]
    public let destinationDirectory: URL?
    public let newName: String?
    public let mask: String?

    public init(
        id: UUID = UUID(),
        kind: OperationKind,
        title: String,
        sources: [URL] = [],
        destinationDirectory: URL? = nil,
        newName: String? = nil,
        mask: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.sources = sources
        self.destinationDirectory = destinationDirectory
        self.newName = newName
        self.mask = mask
    }
}

/// Снимок прогресса операции для отображения в UI-баре и истории.
public struct OperationProgressSnapshot: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: OperationKind
    public let title: String
    public var currentFileName: String
    public var processedFiles: Int
    public var totalFiles: Int
    public var processedBytes: Int64
    public var totalBytes: Int64
    public var bytesPerSecond: Double
    public var estimatedRemainingSeconds: Double?
    public var status: OperationStatus

    public var fractionCompleted: Double {
        if status == .completed { return 1.0 }
        guard totalBytes > 0 else {
            return totalFiles > 0 ? min(1.0, Double(processedFiles) / Double(totalFiles)) : 0
        }
        return min(1.0, Double(processedBytes) / Double(totalBytes))
    }

    public init(
        id: UUID,
        kind: OperationKind,
        title: String,
        currentFileName: String = "",
        processedFiles: Int = 0,
        totalFiles: Int = 0,
        processedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        bytesPerSecond: Double = 0,
        estimatedRemainingSeconds: Double? = nil,
        status: OperationStatus = .queued
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.currentFileName = currentFileName
        self.processedFiles = processedFiles
        self.totalFiles = totalFiles
        self.processedBytes = processedBytes
        self.totalBytes = totalBytes
        self.bytesPerSecond = bytesPerSecond
        self.estimatedRemainingSeconds = estimatedRemainingSeconds
        self.status = status
    }
}

/// Реактивное хранилище прогресса операций для SwiftUI (без `@Observable`).
@MainActor
public final class OperationProgressStore: ObservableObject {
    @Published public var activeSnapshots: [OperationProgressSnapshot] = []
    @Published public var isMinimized: Bool = false

    public init() {}

    public func upsert(_ snapshot: OperationProgressSnapshot) {
        if let idx = activeSnapshots.firstIndex(where: { $0.id == snapshot.id }) {
            activeSnapshots[idx] = snapshot
        } else {
            activeSnapshots.append(snapshot)
        }
        trimFinishedSnapshots(limit: 20)
    }

    private func trimFinishedSnapshots(limit: Int) {
        var finishedIndices: [Int] = []
        for (index, item) in activeSnapshots.enumerated() {
            switch item.status {
            case .completed, .cancelled, .failed:
                finishedIndices.append(index)
            case .queued, .running:
                continue
            }
        }
        let excess = finishedIndices.count - limit
        guard excess > 0 else { return }
        for idx in finishedIndices.prefix(excess).reversed() {
            activeSnapshots.remove(at: idx)
        }
    }

    public func clearFinished() {
        activeSnapshots.removeAll { snapshot in
            switch snapshot.status {
            case .completed, .cancelled, .failed:
                return true
            case .queued, .running:
                return false
            }
        }
    }
}
