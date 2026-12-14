import CoreModels
import Foundation
import os
import Security

/// Контракт безопасного хранилища паролей удалённых подключений.
public protocol CredentialsStore: Sendable {
    func savePassword(_ password: String, forAccount account: String, service: String) throws
    func readPassword(forAccount account: String, service: String) throws -> String?
    func deletePassword(forAccount account: String, service: String) throws
}

/// Реализация хранилища паролей на базе macOS Keychain (`Security.framework`).
public struct KeychainCredentialsStore: CredentialsStore, Sendable {
    public init() {}

    public func savePassword(_ password: String, forAccount account: String, service: String) throws {
        let data = Data(password.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw VFSError.authenticationFailed("Keychain add error: \(addStatus)")
            }
        } else if status != errSecSuccess {
            throw VFSError.authenticationFailed("Keychain update error: \(status)")
        }
    }

    public func readPassword(forAccount account: String, service: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw VFSError.authenticationFailed("Keychain read error: \(status)")
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func deletePassword(forAccount account: String, service: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VFSError.authenticationFailed("Keychain delete error: \(status)")
        }
    }
}

/// Потокобезопасное хранилище паролей в памяти для юнит-тестов (без диалогов Keychain).
public final class InMemoryCredentialsStore: CredentialsStore, Sendable {
    private let storage = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    public init() {}

    public func savePassword(_ password: String, forAccount account: String, service: String) throws {
        let key = "\(service)::\(account)"
        storage.withLock { $0[key] = password }
    }

    public func readPassword(forAccount account: String, service: String) throws -> String? {
        let key = "\(service)::\(account)"
        return storage.withLock { $0[key] }
    }

    public func deletePassword(forAccount account: String, service: String) throws {
        let key = "\(service)::\(account)"
        storage.withLock { _ = $0.removeValue(forKey: key) }
    }
}

/// JSON-хранилище профилей подключений (без паролей в открытом виде).
public struct ConnectionProfilesStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL.standardizedFileURL
        } else {
            let appSupport = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first ?? FileManager.default.temporaryDirectory
            let targetURL = appSupport.appendingPathComponent("MacComander").appendingPathComponent("connections.json")
            let legacyURL = appSupport.appendingPathComponent("MacCommander").appendingPathComponent("connections.json")
            let fm = FileManager.default
            if !fm.fileExists(atPath: targetURL.path), fm.fileExists(atPath: legacyURL.path) {
                try? fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: legacyURL, to: targetURL)
            }
            self.fileURL = targetURL
        }
    }

    public func loadProfiles() throws -> [RemoteConnectionProfile] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([RemoteConnectionProfile].self, from: data)
    }

    public func saveProfiles(_ profiles: [RemoteConnectionProfile]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profiles)
        try data.write(to: fileURL, options: .atomic)
    }

    public func upsert(_ profile: RemoteConnectionProfile) throws {
        var list = try loadProfiles()
        if let idx = list.firstIndex(where: { $0.id == profile.id }) {
            list[idx] = profile
        } else {
            list.append(profile)
        }
        try saveProfiles(list)
    }

    public func delete(profileID: UUID) throws {
        let filtered = try loadProfiles().filter { $0.id != profileID }
        try saveProfiles(filtered)
    }
}
