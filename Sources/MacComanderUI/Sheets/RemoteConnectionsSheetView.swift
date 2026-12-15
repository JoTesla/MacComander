import CoreModels
import CoreNetwork
import SwiftUI

@MainActor
private final class DiscoveredResolveState: ObservableObject {
    var resolveTask: Task<Void, Never>?
    var lastRequestedDiscoveredID: String?
}

/// Окно простого подключения к сетевым дискам и серверам SMB / FTP / SFTP (`Cmd+K`).
public struct RemoteConnectionsSheetView: View {
    @StateObject private var viewModel = RemoteConnectionsViewModel()
    @StateObject private var discovery = LocalNetworkDiscovery()
    @StateObject private var resolveState = DiscoveredResolveState()
    @Environment(\.appTheme) private var appTheme
    private let targetPane: FilePaneViewModel
    private let onVolumesChanged: () -> Void
    private let onClose: () -> Void

    public init(
        targetPane: FilePaneViewModel,
        onVolumesChanged: @escaping () -> Void = {},
        onClose: @escaping () -> Void
    ) {
        self.targetPane = targetPane
        self.onVolumesChanged = onVolumesChanged
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Подключение к серверу или роутеру", systemImage: "externaldrive.connected.to.line.below")
                    .font(.headline)
                Spacer()
                Button("Закрыть") {
                    viewModel.draftPassword = ""
                    onClose()
                }
                .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            }

            HStack(spacing: 12) {
                sidebarColumn
                ThemedSheetDivider(theme: appTheme)
                connectionEditorColumn
            }
            .frame(minHeight: 330)

            footerBar
        }
        .padding(16)
        .frame(width: 700)
        .onAppear { discovery.start() }
        .onDisappear {
            resolveState.resolveTask?.cancel()
            discovery.stop()
        }
    }

    private var sidebarColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Избранные")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                Spacer()
                Button {
                    viewModel.startNewProfile()
                } label: {
                    Label("Новое", systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }

            List(viewModel.profiles, selection: $viewModel.selectedProfileID) { profile in
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(profile.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Text("\(profile.protocolType.displayName) · \(profile.host)")
                            .font(.caption2)
                            .foregroundStyle(appTheme.resolvedSecondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        connectProfile(profile)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(appTheme.resolvedAccentColor)
                    }
                    .buttonStyle(.borderless)
                    .fastTooltip("Подключиться")
                }
                .listRowBackground(viewModel.selectedProfileID == profile.id && !appTheme.isAdaptiveSystemDefault ? appTheme.selectionBackground.swiftUIColor.opacity(0.45) : Color.clear)
                .tag(profile.id)
                .contentShape(Rectangle())
                .onTapGesture { viewModel.selectProfile(profile) }
            }
            .listStyle(.inset)
            .themedSheetSurface(appTheme)
            .frame(height: 155)

            HStack {
                Text("В локальной сети (Bonjour)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                Spacer()
                if let _ = viewModel.selectedProfileID {
                    Button("Удалить") {
                        viewModel.deleteSelectedProfile()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.red)
                }
            }

            List(selection: $viewModel.selectedDiscoveredServiceID) {
                if discovery.services.isEmpty {
                    Text("Поиск устройств SMB/FTP в сети...")
                        .font(.caption)
                        .foregroundStyle(appTheme.resolvedSecondaryText)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(discovery.services) { service in
                        HStack(spacing: 6) {
                            Image(systemName: service.protocolType == .smb ? "externaldrive.connected.to.line.below" : "network")
                                .foregroundStyle(viewModel.selectedDiscoveredServiceID == service.id ? appTheme.resolvedPrimaryText : appTheme.resolvedAccentColor)
                            Text(service.displayName)
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Spacer()
                            Text(service.protocolType.displayName)
                                .font(.caption2)
                                .foregroundStyle(appTheme.resolvedSecondaryText)
                        }
                        .listRowBackground(viewModel.selectedDiscoveredServiceID == service.id && !appTheme.isAdaptiveSystemDefault ? appTheme.selectionBackground.swiftUIColor.opacity(0.45) : Color.clear)
                        .tag(service.id)
                        .contentShape(Rectangle())
                        .onTapGesture { selectDiscovered(service) }
                    }
                }
            }
            .listStyle(.inset)
            .themedSheetSurface(appTheme)
            .onChange(of: viewModel.selectedDiscoveredServiceID) { _, newID in
                guard let newID else {
                    resolveState.lastRequestedDiscoveredID = nil
                    return
                }
                guard resolveState.lastRequestedDiscoveredID != newID,
                      let service = discovery.services.first(where: { $0.id == newID }) else { return }
                selectDiscovered(service)
            }
        }
        .frame(width: 245)
    }

    private var connectionEditorColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Быстрый адрес (вставьте ссылку или IP роутера)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                HStack(spacing: 6) {
                    TextField("smb://192.168.1.1/usb или 192.168.1.1", text: $viewModel.quickAddress)
                        .themedSheetField(appTheme)
                        .onSubmit { triggerConnect() }
                    Button("Разобрать") {
                        _ = viewModel.applyQuickAddress()
                    }
                    .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
                }
                Text("Примеры: smb://192.168.1.1/usb, \\\\192.168.1.1\\disk, ftp://192.168.1.1")
                    .font(.caption2)
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }

            Form {
                Picker("Протокол", selection: Binding(
                    get: { viewModel.draftProtocol },
                    set: { viewModel.setProtocol($0) }
                )) {
                    Text("SMB (Роутер / Mac / NAS)").tag(RemoteProtocol.smb)
                    Text("FTP").tag(RemoteProtocol.ftp)
                    Text("SFTP").tag(RemoteProtocol.sftp)
                }

                Toggle("Гость / Без пароля (анонимный вход)", isOn: $viewModel.draftUseAnonymous)

                TextField("Сервер (IP или имя)", text: $viewModel.draftHost)
                TextField("Папка / шара", text: $viewModel.draftInitialPath)
                if !viewModel.draftUseAnonymous {
                    TextField("Логин", text: $viewModel.draftUsername)
                    SecureField("Пароль (Keychain)", text: $viewModel.draftPassword)
                }
                TextField("Порт", text: $viewModel.draftPort)
                TextField("Название в избранном (необязательно)", text: $viewModel.draftName)
            }
            .formStyle(.grouped)
            .themedSheetSurface(appTheme)

            if viewModel.draftProtocol == .smb {
                Text("Если оставить папку «/», macOS покажет список всех общих дисков на роутере.")
                    .font(.caption2)
                    .foregroundStyle(appTheme.resolvedSecondaryText)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            if viewModel.isConnecting {
                ProgressView().controlSize(.small)
            }
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.red)
                    .lineLimit(2)
            } else if let status = viewModel.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(appTheme.resolvedSecondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Button("В избранное") {
                _ = viewModel.saveDraft()
            }
            .buttonStyle(ThemedSheetButtonStyle(variant: .secondary, theme: appTheme))
            .disabled(viewModel.isConnecting)

            Button(viewModel.isConnecting ? "Подключение..." : "Подключиться") {
                triggerConnect()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(ThemedSheetButtonStyle(variant: .primary, theme: appTheme))
            .disabled(viewModel.isConnecting)
        }
    }

    private func selectDiscovered(_ service: DiscoveredNetworkService) {
        resolveState.lastRequestedDiscoveredID = service.id
        viewModel.markDiscoveredServiceSelected(service)
        resolveState.resolveTask?.cancel()
        resolveState.resolveTask = Task {
            let resolved = await discovery.resolveHost(for: service)
            guard !Task.isCancelled, viewModel.selectedDiscoveredServiceID == service.id else { return }
            viewModel.applyDiscoveredService(service, host: resolved.host, port: resolved.port)
        }
    }

    private func connectProfile(_ profile: RemoteConnectionProfile) {
        Task {
            if await viewModel.connectSavedProfile(profile, to: targetPane, onVolumesChanged: onVolumesChanged) {
                viewModel.draftPassword = ""
                onClose()
            }
        }
    }

    private func triggerConnect() {
        Task {
            if await viewModel.connectAsync(to: targetPane, onVolumesChanged: onVolumesChanged) {
                viewModel.draftPassword = ""
                onClose()
            }
        }
    }
}
