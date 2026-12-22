import CoreModels
import Darwin
import Foundation
import os

/// Протокол удалённого транспорта (для тестируемости без сети).
public protocol RemoteTransport: Sendable {
    func listEntries(profile: RemoteConnectionProfile, password: String?, path: String) async throws -> [RemoteEntry]
    func download(profile: RemoteConnectionProfile, password: String?, remotePath: String, to localURL: URL) async throws
    func upload(profile: RemoteConnectionProfile, password: String?, from localURL: URL, to remotePath: String) async throws
    func makeDirectory(profile: RemoteConnectionProfile, password: String?, path: String) async throws
    func delete(profile: RemoteConnectionProfile, password: String?, path: String) async throws
}

/// Реализация транспорта для SFTP/FTP через `/usr/bin/curl --config -` (`stdin` pipe).
public struct CurlRemoteTransport: RemoteTransport, Sendable {
    private static let curlPath = "/usr/bin/curl"

    public init() {}

    public func listEntries(profile: RemoteConnectionProfile, password: String?, path: String) async throws -> [RemoteEntry] {
        let urlString = try buildURL(profile: profile, path: path, trailingSlash: true)
        let config = try buildConfig(urlString: urlString, profile: profile, password: password)
        let data = try await runCurl(arguments: ["--silent", "--show-error", "--config", "-"], configData: config)
        return RemoteListingParser.parseUnixListing(String(decoding: data, as: UTF8.self))
    }

    public func download(profile: RemoteConnectionProfile, password: String?, remotePath: String, to localURL: URL) async throws {
        let urlString = try buildURL(profile: profile, path: remotePath, trailingSlash: false)
        let config = try buildConfig(urlString: urlString, profile: profile, password: password)
        _ = try await runCurl(arguments: ["--silent", "--show-error", "-o", localURL.path, "--config", "-"], configData: config)
    }

    public func upload(profile: RemoteConnectionProfile, password: String?, from localURL: URL, to remotePath: String) async throws {
        let urlString = try buildURL(profile: profile, path: remotePath, trailingSlash: false)
        let config = try buildConfig(urlString: urlString, profile: profile, password: password)
        _ = try await runCurl(arguments: ["--silent", "--show-error", "-T", localURL.path, "--config", "-"], configData: config)
    }

    public func makeDirectory(profile: RemoteConnectionProfile, password: String?, path: String) async throws {
        try CurlConfigSanitizer.validateField(path, fieldName: "path")
        let urlString = try buildURL(profile: profile, path: "/", trailingSlash: true)
        let config = try buildConfig(urlString: urlString, profile: profile, password: password)
        _ = try await runCurl(arguments: ["--silent", "--show-error", "-Q", "MKD \(path)", "--config", "-"], configData: config)
    }

    public func delete(profile: RemoteConnectionProfile, password: String?, path: String) async throws {
        try CurlConfigSanitizer.validateField(path, fieldName: "path")
        let urlString = try buildURL(profile: profile, path: "/", trailingSlash: true)
        let cmd = profile.protocolType == .sftp ? "rm \(path)" : "DELE \(path)"
        let config = try buildConfig(urlString: urlString, profile: profile, password: password)
        _ = try await runCurl(arguments: ["--silent", "--show-error", "-Q", cmd, "--config", "-"], configData: config)
    }

    private func buildConfig(urlString: String, profile: RemoteConnectionProfile, password: String?) throws -> Data {
        let user = profile.useAnonymous ? "" : profile.username
        let pass = profile.useAnonymous ? nil : password
        return try CurlConfigSanitizer.buildConfig(urlString: urlString, username: user, password: pass)
    }

    private func buildURL(profile: RemoteConnectionProfile, path: String, trailingSlash: Bool) throws -> String {
        try CurlConfigSanitizer.validateField(profile.host, fieldName: "host")
        try CurlConfigSanitizer.validateField(path, fieldName: "path")
        let scheme = profile.protocolType == .sftp ? "sftp" : "ftp"
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        let suffix = trailingSlash && !normalizedPath.hasSuffix("/") ? "/" : ""
        return "\(scheme)://\(profile.host):\(profile.port)\(normalizedPath)\(suffix)"
    }

    private func runCurl(arguments: [String], configData: Data) async throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.curlPath)
        process.arguments = arguments

        let stdinPipe = Pipe(), stdoutPipe = Pipe(), stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let buffers = OSAllocatedUnfairLock<(out: Data, err: Data)>(initialState: (Data(), Data()))
                let outDone = DispatchGroup()

                outDone.enter()
                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        outDone.leave()
                    } else {
                        buffers.withLock { $0.out.append(chunk) }
                    }
                }

                outDone.enter()
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        outDone.leave()
                    } else {
                        buffers.withLock { $0.err.append(chunk) }
                    }
                }

                process.terminationHandler = { finished in
                    outDone.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        let data = buffers.withLock { $0 }
                        if finished.terminationStatus == 0 {
                            continuation.resume(returning: data.out)
                        } else {
                            let msg = String(decoding: data.err, as: UTF8.self)
                            continuation.resume(throwing: VFSError.connectionFailed(msg.isEmpty ? "curl exit \(finished.terminationStatus)" : msg))
                        }
                    }
                }

                do {
                    try process.run()
                    DispatchQueue.global(qos: .userInitiated).async {
                        try? stdinPipe.fileHandleForWriting.write(contentsOf: configData)
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}

/// Помощник формирования SMB-URL для монтирования через macOS.
public struct SMBShareHelper: Sendable {
    public init() {}

    public func shareURL(for profile: RemoteConnectionProfile) throws -> URL {
        try CurlConfigSanitizer.validateField(profile.host, fieldName: "host")
        try CurlConfigSanitizer.validateField(profile.initialPath, fieldName: "initialPath")
        let sharePath = profile.initialPath.hasPrefix("/") ? profile.initialPath : "/\(profile.initialPath)"
        guard let url = URL(string: "smb://\(profile.host):\(profile.port)\(sharePath)") else {
            throw VFSError.invalidLocation(L10n.t("smb.err.invalid_url", "Некорректный SMB URL"))
        }
        return url
    }
}

/// Сетевой VFS-провайдер для SFTP/FTP/SMB с хранением паролей в `CredentialsStore`.
public struct NetworkVFSProvider: VFSProvider, Sendable {
    private let profilesStore: ConnectionProfilesStore
    private let credentialsStore: any CredentialsStore
    private let transport: any RemoteTransport
    private static let keychainService = "com.maccomander.remote"
    private static let legacyKeychainService = "com.maccommander.remote"

    public init(
        profilesStore: ConnectionProfilesStore = ConnectionProfilesStore(),
        credentialsStore: any CredentialsStore = KeychainCredentialsStore(),
        transport: any RemoteTransport = CurlRemoteTransport()
    ) {
        self.profilesStore = profilesStore
        self.credentialsStore = credentialsStore
        self.transport = transport
    }

    public func listDirectory(at location: VFSLocation, includeHidden: Bool) async throws -> [FileItem] {
        guard case .remote(let profileID, let path) = location else {
            throw VFSError.invalidLocation(location.displayPath)
        }
        let (profile, password) = try loadProfileAndPassword(id: profileID)
        let entries = try await transport.listEntries(profile: profile, password: password, path: path)
        let normalized = path.hasSuffix("/") ? String(path.dropLast()) : path
        var items: [FileItem] = []
        if !normalized.isEmpty && normalized != "/" {
            let parentPath = (normalized as NSString).deletingLastPathComponent
            items.append(FileItem.parentEntry(at: .remote(profileID: profileID, path: parentPath)))
        }
        for entry in entries {
            if !includeHidden && entry.name.hasPrefix(".") { continue }
            let childPath = normalized.isEmpty ? "/\(entry.name)" : "\(normalized)/\(entry.name)"
            items.append(FileItem(
                name: entry.name,
                isDirectory: entry.isDirectory,
                isSymlink: entry.isSymlink,
                isHidden: entry.name.hasPrefix("."),
                size: entry.size,
                modificationDate: entry.modificationDate,
                permissions: FilePermissions(mode: entry.isDirectory ? 0o040755 : (entry.isSymlink ? 0o120777 : 0o100644)),
                location: .remote(profileID: profileID, path: childPath)
            ))
        }
        return items
    }

    public func metadata(for location: VFSLocation) async throws -> FileItem {
        guard case .remote(let profileID, let path) = location else {
            throw VFSError.invalidLocation(location.displayPath)
        }
        let name = (path as NSString).lastPathComponent
        return FileItem(name: name, isDirectory: false, location: .remote(profileID: profileID, path: path))
    }

    public func copyOut(item: FileItem, to localURL: URL, overwrite: Bool = false) async throws {
        guard case .remote(let profileID, let path) = item.location else {
            throw VFSError.invalidLocation(item.location.displayPath)
        }
        let dstURL = localURL.standardizedFileURL
        var st = stat()
        if !overwrite && Darwin.lstat(dstURL.path, &st) == 0 {
            throw VFSError.alreadyExists(dstURL.path)
        }
        let parentDir = dstURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let tmpURL = parentDir.appendingPathComponent(".mc_dl_tmp_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let (profile, password) = try loadProfileAndPassword(id: profileID)
        try await transport.download(profile: profile, password: password, remotePath: path, to: tmpURL)

        let status = overwrite
            ? Darwin.rename(tmpURL.path, dstURL.path)
            : Darwin.renamex_np(tmpURL.path, dstURL.path, UInt32(RENAME_EXCL))
        if status != 0 {
            if errno == EEXIST { throw VFSError.alreadyExists(dstURL.path) }
            throw VFSError.ioError(String(cString: strerror(errno)))
        }
    }

    public func copyIn(localURL: URL, to location: VFSLocation, overwrite: Bool = false) async throws {
        guard case .remote(let profileID, let path) = location else {
            throw VFSError.invalidLocation(location.displayPath)
        }
        if !overwrite {
            if await exists(at: location) {
                throw VFSError.alreadyExists(location.displayPath)
            }
        }
        let (profile, password) = try loadProfileAndPassword(id: profileID)
        try await transport.upload(profile: profile, password: password, from: localURL, to: path)
    }

    public func createDirectory(named name: String, in parent: VFSLocation) async throws -> VFSLocation {
        guard case .remote(let profileID, let path) = parent else {
            throw VFSError.invalidLocation(parent.displayPath)
        }
        let (profile, password) = try loadProfileAndPassword(id: profileID)
        let targetPath = (path.hasSuffix("/") ? path : "\(path)/") + name
        try await transport.makeDirectory(profile: profile, password: password, path: targetPath)
        return .remote(profileID: profileID, path: targetPath)
    }

    public func deleteItem(at location: VFSLocation) async throws {
        guard case .remote(let profileID, let path) = location else {
            throw VFSError.invalidLocation(location.displayPath)
        }
        let (profile, password) = try loadProfileAndPassword(id: profileID)
        try await transport.delete(profile: profile, password: password, path: path)
    }

    public func renameItem(at location: VFSLocation, to newName: String) async throws -> VFSLocation {
        throw VFSError.unsupportedOperation(L10n.t("remote.err.rename_unsupported", "Переименование на удалённом сервере не поддерживается этим транспортом"))
    }

    public func exists(at location: VFSLocation) async -> Bool {
        guard case .remote(let profileID, let path) = location,
              let (profile, password) = try? loadProfileAndPassword(id: profileID) else { return false }
        let parent = (path as NSString).deletingLastPathComponent
        let target = (path as NSString).lastPathComponent
        let entries = (try? await transport.listEntries(profile: profile, password: password, path: parent)) ?? []
        return entries.contains(where: { $0.name == target })
    }

    private func loadProfileAndPassword(id: UUID) throws -> (RemoteConnectionProfile, String?) {
        let profiles = try profilesStore.loadProfiles()
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw VFSError.notFound(L10n.f("remote.err.profile_not_found", "Профиль подключения %@", id.uuidString))
        }
        let password: String?
        if profile.useAnonymous {
            password = nil
        } else {
            password = try credentialsStore.readPassword(forAccount: profile.username, service: "\(Self.keychainService).\(id.uuidString)")
                ?? (try credentialsStore.readPassword(forAccount: profile.username, service: "\(Self.legacyKeychainService).\(id.uuidString)"))
        }
        return (profile, password)
    }
}
