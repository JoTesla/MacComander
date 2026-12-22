import CoreModels
import Foundation
import NetFS

/// Результат успешного монтирования SMB-ресурса через macOS NetFS.
public struct SMBMountResult: Sendable, Equatable {
    public let mountedVolumeURL: URL
    public let targetDirectoryURL: URL

    public init(mountedVolumeURL: URL, targetDirectoryURL: URL) {
        self.mountedVolumeURL = mountedVolumeURL
        self.targetDirectoryURL = targetDirectoryURL
    }
}

/// Ошибки нативного монтирования SMB-шар.
public enum SMBMountError: Error, LocalizedError, Sendable, Equatable {
    case invalidAddress
    case cancelled
    case authenticationFailed
    case guestNotSupported
    case noSharesAvailable
    case mountFailed(code: Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return L10n.t("smb.err.invalid_address", "Некорректный SMB-адрес сервера")
        case .cancelled: return L10n.t("smb.err.cancelled", "Подключение к SMB отменено")
        case .authenticationFailed: return L10n.t("smb.err.auth_failed", "Неверный логин или пароль для сетевого диска")
        case .guestNotSupported: return L10n.t("smb.err.guest_not_supported", "Сервер отключил гостевой вход — укажите логин и пароль")
        case .noSharesAvailable: return L10n.t("smb.err.no_shares", "На сервере не найдено доступных общих папок")
        case .mountFailed(let code): return L10n.f("smb.err.mount_failed", "Не удалось подключить SMB-диск (код %d)", code)
        }
    }
}

/// Абстракция монтирования SMB-дисков (для подмены в юнит-тестах).
public protocol SMBMounting: Sendable {
    func mount(profile: RemoteConnectionProfile, password: String?) async throws -> SMBMountResult
}

private final class NetFSMountCoordinatorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var requestID: AsyncRequestID?
    private var continuation: CheckedContinuation<SMBMountResult, Error>?
    private var finished = false
    private var cancelled = false

    func attach(continuation cont: CheckedContinuation<SMBMountResult, Error>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled || finished {
            finished = true
            return true
        }
        continuation = cont
        return false
    }

    func storeRequest(_ id: AsyncRequestID?) -> (AsyncRequestID?, CheckedContinuation<SMBMountResult, Error>?) {
        lock.lock()
        defer { lock.unlock() }
        requestID = id
        if cancelled && !finished {
            finished = true
            let cont = continuation
            continuation = nil
            return (id, cont)
        }
        return (nil, nil)
    }

    func cancel() -> (AsyncRequestID?, CheckedContinuation<SMBMountResult, Error>?) {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        guard !finished else { return (nil, nil) }
        finished = true
        let id = requestID
        let cont = continuation
        continuation = nil
        return (id, cont)
    }

    func claimCompletion() -> CheckedContinuation<SMBMountResult, Error>? {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return nil }
        finished = true
        let cont = continuation
        continuation = nil
        return cont
    }
}

/// Нативный монтировщик SMB-дисков через системный `NetFS.framework` без открытия Finder.
public struct NetFSSMBMounter: SMBMounting, Sendable {
    public init() {}

    public func mount(profile: RemoteConnectionProfile, password: String?) async throws -> SMBMountResult {
        try Task.checkCancellation()
        let parts = Self.splitShareAndSubpath(profile.initialPath)
        let hostPart = (profile.host.contains(":") && !profile.host.hasPrefix("["))
            ? "[\(profile.host)]"
            : profile.host
        let urlString = parts.share.isEmpty
            ? "smb://\(hostPart):\(profile.port)"
            : "smb://\(hostPart):\(profile.port)/\(parts.share)"
        guard let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? Optional(urlString),
              let cfURL = URL(string: encoded) as CFURL? else {
            throw SMBMountError.invalidAddress
        }

        let openOptions = NSMutableDictionary()
        openOptions[kNAUIOptionKey as String] = kNAUIOptionAllowUI as String
        if profile.useAnonymous {
            openOptions[kNetFSUseGuestKey as String] = true
        }

        let mountOptions = NSMutableDictionary()
        mountOptions[kNetFSAllowSubMountsKey as String] = true
        mountOptions[kNetFSSoftMountKey as String] = true

        let userCF: CFString? = (!profile.useAnonymous && !profile.username.isEmpty) ? (profile.username as CFString) : nil
        let passCF: CFString? = (!profile.useAnonymous && !(password ?? "").isEmpty) ? (password! as CFString) : nil

        let box = NetFSMountCoordinatorBox()
        let queue = DispatchQueue(label: "com.maccomander.netfs.mount", qos: .userInitiated)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if box.attach(continuation: continuation) {
                    continuation.resume(throwing: SMBMountError.cancelled)
                    return
                }
                var reqID: AsyncRequestID?
                let startStatus = NetFSMountURLAsync(
                    cfURL,
                    nil,
                    userCF,
                    passCF,
                    openOptions,
                    mountOptions,
                    &reqID,
                    queue
                ) { status, _, mountpoints in
                    guard let cont = box.claimCompletion() else { return }
                    if status != 0 {
                        cont.resume(throwing: Self.mapError(status))
                        return
                    }
                    let paths = (mountpoints as? [String]) ?? []
                    guard let firstPath = paths.first, !firstPath.isEmpty else {
                        cont.resume(throwing: SMBMountError.noSharesAvailable)
                        return
                    }
                    let volumeURL = URL(fileURLWithPath: firstPath).standardizedFileURL
                    var targetURL = volumeURL
                    if !parts.subpath.isEmpty {
                        let candidate = volumeURL.appendingPathComponent(parts.subpath).standardizedFileURL
                        let volPath = volumeURL.path
                        let candPath = candidate.path
                        let insideRoot = candPath == volPath || candPath.hasPrefix(volPath == "/" ? "/" : volPath + "/")
                        if insideRoot && FileManager.default.fileExists(atPath: candPath) {
                            targetURL = candidate
                        }
                    }
                    cont.resume(returning: SMBMountResult(mountedVolumeURL: volumeURL, targetDirectoryURL: targetURL))
                }

                if startStatus != 0 {
                    box.claimCompletion()?.resume(throwing: Self.mapError(startStatus))
                } else {
                    let (cancelID, cancelCont) = box.storeRequest(reqID)
                    if let cancelID { NetFSMountURLCancel(cancelID) }
                    cancelCont?.resume(throwing: SMBMountError.cancelled)
                }
            }
        } onCancel: {
            let (cancelID, cancelCont) = box.cancel()
            if let cancelID { NetFSMountURLCancel(cancelID) }
            cancelCont?.resume(throwing: SMBMountError.cancelled)
        }
    }

    static func splitShareAndSubpath(_ rawPath: String) -> (share: String, subpath: String) {
        let trimmed = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return ("", "") }
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let first = segments.first else { return ("", "") }
        return (first, segments.dropFirst().joined(separator: "/"))
    }

    private static func mapError(_ status: Int32) -> SMBMountError {
        switch status {
        case -128: return .cancelled
        case Int32(EACCES), Int32(EAUTH), Int32(EPERM), -5000, -5023: return .authenticationFailed
        case -6004: return .guestNotSupported
        case -5998, -6003: return .noSharesAvailable
        default: return .mountFailed(code: status)
        }
    }
}
