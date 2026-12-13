import AppKit
import CoreModels
import CoreNetwork
import Foundation

/// ViewModel менеджера удалённых подключений (`Cmd+K`) с хранением кредов в Keychain / `CredentialsStore`.
@MainActor
public final class RemoteConnectionsViewModel: ObservableObject {
    @Published public private(set) var profiles: [RemoteConnectionProfile] = []
    @Published public var selectedProfileID: UUID?
    @Published public var draftName: String = ""
    @Published public var draftProtocol: RemoteProtocol = .sftp
    @Published public var draftHost: String = ""
    @Published public var draftPort: String = "22"
    @Published public var draftUsername: String = ""
    @Published public var draftPassword: String = ""
    @Published public var draftInitialPath: String = "/"
    @Published public var errorMessage: String?
    @Published public var statusMessage: String?

    public let profilesStore: ConnectionProfilesStore
    public let credentialsStore: CredentialsStore
    private let networkProviderOverride: NetworkVFSProvider?

    public init(
        profilesStore: ConnectionProfilesStore = ConnectionProfilesStore(),
        credentialsStore: CredentialsStore = KeychainCredentialsStore(),
        networkProvider: NetworkVFSProvider? = nil
    ) {
        self.profilesStore = profilesStore
        self.credentialsStore = credentialsStore
        self.networkProviderOverride = networkProvider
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
        draftName = ""
        draftProtocol = .sftp
        draftHost = ""
        draftPort = String(RemoteProtocol.sftp.defaultPort)
        draftUsername = ""
        draftPassword = ""
        draftInitialPath = "/"
        errorMessage = nil
        statusMessage = nil
    }

    public func selectProfile(_ profile: RemoteConnectionProfile) {
        selectedProfileID = profile.id
        draftName = profile.name
        draftProtocol = profile.protocolType
        draftHost = profile.host
        draftPort = String(profile.port)
        draftUsername = profile.username
        draftInitialPath = profile.initialPath
        let service = Self.keychainService(for: profile.id)
        draftPassword = (try? credentialsStore.readPassword(forAccount: profile.username, service: service)) ?? ""
        errorMessage = nil
        statusMessage = nil
    }

    @discardableResult
    public func saveDraft() -> RemoteConnectionProfile? {
        let host = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            errorMessage = "Укажите адрес сервера"
            return nil
        }
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(draftPort.trimmingCharacters(in: .whitespaces)) ?? draftProtocol.defaultPort
        let username = draftUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialPath = draftInitialPath.trimmingCharacters(in: .whitespacesAndNewlines)

        let profile = RemoteConnectionProfile(
            id: selectedProfileID ?? UUID(),
            name: name.isEmpty ? host : name,
            protocolType: draftProtocol,
            host: host,
            port: port,
            username: username,
            initialPath: initialPath.isEmpty ? "/" : initialPath
        )

        do {
            try profilesStore.upsert(profile)
            let service = Self.keychainService(for: profile.id)
            if !username.isEmpty && !draftPassword.isEmpty {
                try credentialsStore.savePassword(draftPassword, forAccount: username, service: service)
            } else if !username.isEmpty {
                try credentialsStore.deletePassword(forAccount: username, service: service)
            }
            profiles = try profilesStore.loadProfiles()
            selectedProfileID = profile.id
            errorMessage = nil
            statusMessage = "Профиль сохранён: \(profile.name)"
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
                try? credentialsStore.deletePassword(
                    forAccount: existing.username,
                    service: Self.keychainService(for: id)
                )
            }
            profiles = try profilesStore.loadProfiles()
            selectedProfileID = profiles.first?.id
            if let first = profiles.first {
                selectProfile(first)
            } else {
                startNewProfile()
            }
            statusMessage = "Профиль удалён"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Подключается к выбранному или текущему профилю и открывает его в указанной панели.
    @discardableResult
    public func connect(to pane: FilePaneViewModel) -> Bool {
        guard let profile = saveDraft() else { return false }
        if profile.protocolType == .smb {
            do {
                let shareURL = try SMBShareHelper().shareURL(for: profile)
                statusMessage = "SMB: \(shareURL.absoluteString)"
                NSWorkspace.shared.open(shareURL)
                return true
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
        let provider = networkProviderOverride ?? NetworkVFSProvider(
            profilesStore: profilesStore,
            credentialsStore: credentialsStore
        )
        pane.setNetworkProvider(provider)
        pane.openVFSLocation(.remote(profileID: profile.id, path: profile.initialPath))
        statusMessage = "Подключено: \(profile.name)"
        return true
    }

    public static func keychainService(for profileID: UUID) -> String {
        "com.maccommander.remote.\(profileID.uuidString)"
    }
}
