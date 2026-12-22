import AppKit
import CoreModels
import CoreNetwork
import Foundation

/// ViewModel менеджера удалённых подключений (`Cmd+K`) для SMB/FTP/SFTP с хранением кредов в Keychain.
@MainActor
public final class RemoteConnectionsViewModel: ObservableObject {
    @Published public private(set) var profiles: [RemoteConnectionProfile] = []
    @Published public var selectedProfileID: UUID?
    @Published public var selectedDiscoveredServiceID: String?
    @Published public var quickAddress: String = ""
    @Published public var draftName: String = ""
    @Published public var draftProtocol: RemoteProtocol = .smb
    @Published public var draftHost: String = ""
    @Published public var draftPort: String = String(RemoteProtocol.smb.defaultPort)
    @Published public var draftUsername: String = ""
    @Published public var draftPassword: String = ""
    @Published public var draftInitialPath: String = "/"
    @Published public var draftUseAnonymous: Bool = false
    @Published public var isConnecting: Bool = false
    @Published public var errorMessage: String?
    @Published public var statusMessage: String?

    public let profilesStore: ConnectionProfilesStore
    public let credentialsStore: CredentialsStore
    private let networkProviderOverride: NetworkVFSProvider?
    private let smbMounter: any SMBMounting
    private var lastSyncedQuickAddress: String = ""

    public init(
        profilesStore: ConnectionProfilesStore = ConnectionProfilesStore(),
        credentialsStore: CredentialsStore = KeychainCredentialsStore(),
        networkProvider: NetworkVFSProvider? = nil,
        smbMounter: any SMBMounting = NetFSSMBMounter()
    ) {
        self.profilesStore = profilesStore
        self.credentialsStore = credentialsStore
        self.networkProviderOverride = networkProvider
        self.smbMounter = smbMounter
        loadProfiles()
    }

    public func loadProfiles() {
        do {
            profiles = try profilesStore.loadProfiles()
            if selectedProfileID == nil, let first = profiles.first {
                selectProfile(first)
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func startNewProfile() {
        selectedProfileID = nil
        selectedDiscoveredServiceID = nil
        quickAddress = ""
        lastSyncedQuickAddress = ""
        draftName = ""
        draftProtocol = .smb
        draftHost = ""
        draftPort = String(RemoteProtocol.smb.defaultPort)
        draftUsername = ""
        draftPassword = ""
        draftInitialPath = "/"
        draftUseAnonymous = false
        errorMessage = nil
        statusMessage = nil
    }

    public func setProtocol(_ proto: RemoteProtocol) {
        draftProtocol = proto
        draftPort = String(proto.defaultPort)
    }

    public func selectProfile(_ profile: RemoteConnectionProfile) {
        selectedProfileID = profile.id
        selectedDiscoveredServiceID = nil
        draftName = profile.name
        draftProtocol = profile.protocolType
        draftHost = profile.host
        draftPort = String(profile.port)
        draftUsername = profile.username
        draftInitialPath = profile.initialPath
        draftUseAnonymous = profile.useAnonymous
        let formatted = QuickServerURLParser.formatAddress(for: profile)
        quickAddress = formatted
        lastSyncedQuickAddress = formatted
        draftPassword = profile.useAnonymous ? "" : ((try? readPasswordWithLegacyFallback(for: profile)) ?? "")
        errorMessage = nil
        statusMessage = nil
    }

    /// Разбирает строку быстрого адреса (`smb://192.168.1.1/usb`, `192.168.1.1`, `ftp://...`) в поля формы.
    @discardableResult
    public func applyQuickAddress() -> Bool {
        let trimmed = quickAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do {
            let parsed = try QuickServerURLParser.parse(trimmed, fallbackProtocol: draftProtocol)
            draftProtocol = parsed.protocolType
            draftHost = parsed.host
            draftPort = String(parsed.port)
            draftInitialPath = parsed.initialPath
            if parsed.useAnonymous {
                draftUseAnonymous = true
                draftUsername = ""
                draftPassword = ""
            } else if !parsed.username.isEmpty {
                draftUseAnonymous = false
                draftUsername = parsed.username
                if let pass = parsed.password { draftPassword = pass }
            }
            if draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draftName = parsed.suggestedName
            }
            lastSyncedQuickAddress = quickAddress
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Мгновенно выделяет обнаруженное Bonjour-устройство до завершения резолва адреса.
    public func markDiscoveredServiceSelected(_ service: DiscoveredNetworkService) {
        selectedProfileID = nil
        selectedDiscoveredServiceID = service.id
        errorMessage = nil
        statusMessage = L10n.f("remote.resolving_host", "Определение адреса: %@...", service.displayName)
    }

    /// Подставляет устройство, найденное по Bonjour в локальной сети.
    public func applyDiscoveredService(_ service: DiscoveredNetworkService, host: String, port: Int?) {
        selectedProfileID = nil
        selectedDiscoveredServiceID = service.id
        draftProtocol = service.protocolType
        draftHost = host
        draftPort = String(port ?? service.protocolType.defaultPort)
        draftInitialPath = "/"
        draftName = "\(service.protocolType.displayName) · \(service.displayName)"
        let formatted = "\(service.protocolType.rawValue)://\(host)"
        quickAddress = formatted
        lastSyncedQuickAddress = formatted
        errorMessage = nil
        statusMessage = L10n.f("remote.device_selected", "Выбрано устройство: %@", service.displayName)
    }

    private func applyQuickAddressIfNeeded() -> Bool {
        let rawQuick = quickAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostEmpty = draftHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !rawQuick.isEmpty && (quickAddress != lastSyncedQuickAddress || hostEmpty) {
            return applyQuickAddress()
        }
        return true
    }

    @discardableResult
    public func saveDraft() -> RemoteConnectionProfile? {
        guard applyQuickAddressIfNeeded() else { return nil }
        let host = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            errorMessage = L10n.t("remote.enter_host", "Укажите адрес сервера (например, smb://192.168.1.1/usb)")
            return nil
        }
        let targetID = selectedProfileID ?? UUID()
        let previousUsername = profiles.first(where: { $0.id == targetID })?.username
        let cleanPath = draftInitialPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPath = cleanPath.isEmpty ? "/" : (cleanPath.hasPrefix("/") ? cleanPath : "/\(cleanPath)")
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(draftPort.trimmingCharacters(in: .whitespaces)) ?? draftProtocol.defaultPort
        let username = draftUseAnonymous ? "" : draftUsername.trimmingCharacters(in: .whitespacesAndNewlines)

        let autoTitle = normalizedPath == "/"
            ? "\(draftProtocol.displayName) · \(host)"
            : "\(draftProtocol.displayName) · \(host)\(normalizedPath)"
        let profile = RemoteConnectionProfile(
            id: targetID,
            name: name.isEmpty ? autoTitle : name,
            protocolType: draftProtocol,
            host: host,
            port: port,
            username: username,
            initialPath: normalizedPath,
            useAnonymous: draftUseAnonymous
        )

        do {
            try profilesStore.upsert(profile)
            let service = Self.keychainService(for: profile.id)
            if let prev = previousUsername, !prev.isEmpty, (draftUseAnonymous || prev != username) {
                try? credentialsStore.deletePassword(forAccount: prev, service: service)
            }
            if !draftUseAnonymous && !username.isEmpty && !draftPassword.isEmpty {
                try credentialsStore.savePassword(draftPassword, forAccount: username, service: service)
            } else if !draftUseAnonymous && !username.isEmpty {
                try credentialsStore.deletePassword(forAccount: username, service: service)
            }
            profiles = try profilesStore.loadProfiles()
            selectedProfileID = profile.id
            errorMessage = nil
            statusMessage = L10n.f("remote.saved_profile", "Сохранено: %@", profile.name)
            return profile
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    public func deleteSelectedProfile() {
        guard let id = selectedProfileID else { return }
        let existing = profiles.first(where: { $0.id == id })
        do {
            try profilesStore.delete(profileID: id)
            if let existing, !existing.username.isEmpty {
                try? credentialsStore.deletePassword(forAccount: existing.username, service: Self.keychainService(for: id))
            }
            profiles = try profilesStore.loadProfiles()
            selectedProfileID = profiles.first?.id
            if let first = profiles.first {
                selectProfile(first)
            } else {
                startNewProfile()
            }
            statusMessage = L10n.t("remote.profile_deleted", "Профиль удалён")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Синхронное подключение для FTP/SFTP (и совместимости с существующими тестами).
    @discardableResult
    public func connect(to pane: FilePaneViewModel) -> Bool {
        guard applyQuickAddressIfNeeded(), let profile = saveDraft() else { return false }
        if profile.protocolType == .smb {
            statusMessage = L10n.t("remote.starting_smb", "Запуск подключения SMB...")
            return true
        }
        openRemoteVFS(profile: profile, in: pane)
        return true
    }

    /// Асинхронное подключение к SMB (нативно через `NetFS` в панель MacComander) и FTP/SFTP.
    @discardableResult
    public func connectAsync(to pane: FilePaneViewModel, onVolumesChanged: (() -> Void)? = nil) async -> Bool {
        guard applyQuickAddressIfNeeded(), let profile = saveDraft() else { return false }
        let overridePass = draftPassword.isEmpty ? nil : draftPassword
        return await connectSavedProfile(profile, passwordOverride: overridePass, to: pane, onVolumesChanged: onVolumesChanged)
    }

    /// Быстрое подключение сохранённого профиля из избранного.
    @discardableResult
    public func connectSavedProfile(
        _ profile: RemoteConnectionProfile,
        passwordOverride: String? = nil,
        to pane: FilePaneViewModel,
        onVolumesChanged: (() -> Void)? = nil
    ) async -> Bool {
        if profile.protocolType != .smb {
            openRemoteVFS(profile: profile, in: pane)
            return true
        }
        isConnecting = true
        errorMessage = nil
        statusMessage = L10n.f("remote.connecting_to", "Подключение к %@...", profile.host)
        defer { isConnecting = false }

        let storedPass = profile.useAnonymous
            ? nil
            : (passwordOverride ?? (try? readPasswordWithLegacyFallback(for: profile)))
        do {
            let result = try await smbMounter.mount(profile: profile, password: storedPass)
            onVolumesChanged?()
            _ = pane.navigate(to: result.targetDirectoryURL)
            statusMessage = L10n.f("remote.connected_to", "Подключено: %@", result.targetDirectoryURL.lastPathComponent)
            return true
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
            return false
        }
    }

    private func openRemoteVFS(profile: RemoteConnectionProfile, in pane: FilePaneViewModel) {
        let provider = networkProviderOverride ?? NetworkVFSProvider(profilesStore: profilesStore, credentialsStore: credentialsStore)
        pane.setNetworkProvider(provider)
        pane.openVFSLocation(.remote(profileID: profile.id, path: profile.initialPath))
        statusMessage = L10n.f("remote.connected_to", "Подключено: %@", profile.name)
    }

    public static func keychainService(for profileID: UUID) -> String { "com.maccomander.remote.\(profileID.uuidString)" }
    private func readPasswordWithLegacyFallback(for profile: RemoteConnectionProfile) throws -> String? {
        try credentialsStore.readPassword(forAccount: profile.username, service: Self.keychainService(for: profile.id))
            ?? credentialsStore.readPassword(forAccount: profile.username, service: "com.maccommander.remote.\(profile.id.uuidString)")
    }
}
