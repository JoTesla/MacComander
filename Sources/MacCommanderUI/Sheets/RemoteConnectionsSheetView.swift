import CoreModels
import SwiftUI

/// Окно менеджера удалённых подключений SFTP/FTP/SMB (`Cmd+K`).
public struct RemoteConnectionsSheetView: View {
    @StateObject private var viewModel = RemoteConnectionsViewModel()
    private let targetPane: FilePaneViewModel
    private let onClose: () -> Void

    public init(targetPane: FilePaneViewModel, onClose: @escaping () -> Void) {
        self.targetPane = targetPane
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Удалённые подключения", systemImage: "network")
                    .font(.headline)
                Spacer()
                Button("Закрыть") {
                    viewModel.draftPassword = ""
                    onClose()
                }
            }

            HStack(spacing: 12) {
                profileSidebar
                Divider()
                profileEditor
            }
            .frame(minHeight: 280)

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let status = viewModel.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Spacer()
                Button("Сохранить") {
                    _ = viewModel.saveDraft()
                }
                Button("Подключиться") {
                    if viewModel.connect(to: targetPane) {
                        viewModel.draftPassword = ""
                        onClose()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 640)
    }

    private var profileSidebar: some View {
        VStack(spacing: 8) {
            List(viewModel.profiles, selection: $viewModel.selectedProfileID) { profile in
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: 13, weight: .medium))
                    Text("\(profile.protocolType.displayName) · \(profile.host)")
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                }
                .tag(profile.id)
                .contentShape(Rectangle())
                .onTapGesture { viewModel.selectProfile(profile) }
            }
            .frame(width: 210)
            .listStyle(.bordered)

            HStack(spacing: 6) {
                Button {
                    viewModel.startNewProfile()
                } label: {
                    Image(systemName: "plus")
                }
                .help("Новый профиль")

                Button {
                    viewModel.deleteSelectedProfile()
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(viewModel.selectedProfileID == nil)
                .help("Удалить профиль")

                Spacer()
            }
        }
    }

    private var profileEditor: some View {
        Form {
            TextField("Имя профиля", text: $viewModel.draftName)
            Picker("Протокол", selection: $viewModel.draftProtocol) {
                ForEach(RemoteProtocol.allCases, id: \.self) { proto in
                    Text(proto.displayName).tag(proto)
                }
            }
            .onChange(of: viewModel.draftProtocol) { _, newValue in
                viewModel.draftPort = String(newValue.defaultPort)
            }
            TextField("Сервер (host)", text: $viewModel.draftHost)
            TextField("Порт", text: $viewModel.draftPort)
            TextField("Пользователь", text: $viewModel.draftUsername)
            SecureField("Пароль (Keychain)", text: $viewModel.draftPassword)
            TextField("Начальный путь", text: $viewModel.draftInitialPath)
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity)
    }
}
