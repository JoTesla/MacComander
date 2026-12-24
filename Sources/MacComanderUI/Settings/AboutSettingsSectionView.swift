import AppKit
import CoreModels
import Foundation
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case interface = "Интерфейс"
    case toolbar = "Кнопки тулбара"
    case shortcuts = "Горячие клавиши"
    case themes = "Цветовые схемы"
    case updates = "Обновления"
    case permissions = "Доступы"
    case about = "О программе"

    var id: String { rawValue }
    var localizedTitle: String {
        switch self {
        case .interface: return L10n.t("settings.tab.interface", "Интерфейс")
        case .toolbar: return L10n.t("settings.tab.toolbar", "Кнопки тулбара")
        case .shortcuts: return L10n.t("settings.tab.shortcuts", "Горячие клавиши")
        case .themes: return L10n.t("settings.tab.themes", "Цветовые схемы")
        case .updates: return L10n.t("settings.tab.updates", "Обновления")
        case .permissions: return L10n.t("settings.tab.permissions", "Доступы")
        case .about: return L10n.t("settings.tab.about", "О программе")
        }
    }
    var symbolName: String {
        switch self {
        case .interface: return "slider.horizontal.3"
        case .toolbar: return "menubar.rectangle"
        case .shortcuts: return "keyboard"
        case .themes: return "paintpalette"
        case .updates: return "arrow.down.circle"
        case .permissions: return "lock.shield"
        case .about: return "info.circle"
        }
    }
}

/// Справочная информация о приложении, авторе и способах обратной связи.
public struct AboutAppInfo: Sendable {
    public static let appName = "MacComander"
    public static let authorDisplay = "Joe Tamarovsky (JoTesla)"
    public static let contactEmail = "jofagoth@gmail.com"
    public static let licenseName = "MIT License"
    public static let githubRepoURL = URL(string: "https://github.com/JoTesla/MacComander")!
    public static let githubIssuesURL = URL(string: "https://github.com/JoTesla/MacComander/issues/new")!
    public static let githubReleasesURL = URL(string: "https://github.com/JoTesla/MacComander/releases")!
    public static let latestDMGDownloadURL = URL(string: "https://github.com/JoTesla/MacComander/releases/latest/download/MacComander.dmg")!

    public static func currentArchitecture() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    public static func currentOSVersionString() -> String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    public static func diagnosticSummary(
        appVersion: String,
        osVersion: String = currentOSVersionString(),
        architecture: String = currentArchitecture()
    ) -> String {
        "\(appName) v\(appVersion) (\(architecture)) • macOS \(osVersion)"
    }

    public static func mailtoURL(
        appVersion: String,
        osVersion: String = currentOSVersionString(),
        architecture: String = currentArchitecture()
    ) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = contactEmail
        let summary = diagnosticSummary(appVersion: appVersion, osVersion: osVersion, architecture: architecture)
        let body = """
        \(L10n.t("about.email_body_prompt", "Опишите проблему или предложение:"))


        ---
        \(summary)
        """
        components.queryItems = [
            URLQueryItem(name: "subject", value: "\(appName) v\(appVersion) — \(L10n.t("about.email_subject", "Обратная связь"))"),
            URLQueryItem(name: "body", value: body)
        ]
        return components.url
    }
}

@MainActor
private final class AboutCopyFeedbackState: ObservableObject {
    @Published var copiedMessage: String?
    private var clearTask: Task<Void, Never>?

    func copyToPasteboard(_ value: String, feedback: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedMessage = feedback
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.copiedMessage = nil
        }
    }
}

/// Вкладка «О программе»: версия, автор, контакты и быстрая отправка баг-репорта.
struct AboutSettingsSectionView: View {
    @ObservedObject var updater: AppUpdateCoordinator
    let theme: AppColorTheme
    @Environment(\.interfaceScale) private var interfaceScale
    @StateObject private var feedback = AboutCopyFeedbackState()

    var body: some View {
        let appVersion = updater.currentVersion.description
        let summary = AboutAppInfo.diagnosticSummary(appVersion: appVersion)

        Form {
            Section {
                HStack(spacing: 14) {
                    let iconSize = round(56 * interfaceScale.scaleFactor)
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: iconSize, height: iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: round(12 * interfaceScale.scaleFactor), style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(AboutAppInfo.appName)
                                .font(.system(size: round(16 * interfaceScale.scaleFactor), weight: .semibold))
                                .foregroundStyle(theme.resolvedPrimaryText)
                            Text(L10n.f("about.version_label", "Версия %@", appVersion))
                                .font(.system(size: interfaceScale.fontSize))
                                .foregroundStyle(theme.resolvedSecondaryText)
                        }
                        Text(L10n.t("about.tagline", "Двухпанельный файловый менеджер для macOS в стиле Pearcleaner и Total Commander."))
                            .font(.system(size: interfaceScale.captionFontSize))
                            .foregroundStyle(theme.resolvedSecondaryText)
                        Text(AboutAppInfo.licenseName)
                            .font(.system(size: max(9, interfaceScale.captionFontSize - 1)))
                            .foregroundStyle(theme.resolvedSecondaryText)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            Section(L10n.t("about.author_section", "Автор и обратная связь")) {
                LabeledContent(L10n.t("about.author_label", "Автор")) {
                    Text(AboutAppInfo.authorDisplay)
                        .foregroundStyle(theme.resolvedPrimaryText)
                        .textSelection(.enabled)
                }

                LabeledContent(L10n.t("about.email_label", "Email для связи")) {
                    HStack(spacing: 8) {
                        Text(AboutAppInfo.contactEmail)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(theme.resolvedAccentColor)
                            .textSelection(.enabled)
                        Button(L10n.t("about.copy_email", "Скопировать email")) {
                            feedback.copyToPasteboard(AboutAppInfo.contactEmail, feedback: L10n.t("about.email_copied", "Email скопирован"))
                        }
                    }
                }

                Text(L10n.t("about.feedback_hint", "Нашли ошибку или хотите предложить улучшение? Можно создать заявку на GitHub или написать напрямую на email без регистрации."))
                    .font(.system(size: interfaceScale.captionFontSize))
                    .foregroundStyle(theme.resolvedSecondaryText)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Button {
                            if let url = AboutAppInfo.mailtoURL(appVersion: appVersion) {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Label(L10n.t("about.write_email", "Написать на email"), systemImage: "envelope")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.resolvedAccentColor)

                        Button {
                            NSWorkspace.shared.open(AboutAppInfo.githubIssuesURL)
                        } label: {
                            Label(L10n.t("about.report_issue", "Сообщить об ошибке на GitHub"), systemImage: "exclamationmark.bubble")
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label(L10n.t("about.browser_links_title", "Откроется в браузере"), systemImage: "globe")
                            .font(.system(size: interfaceScale.captionFontSize))
                            .foregroundStyle(theme.resolvedSecondaryText)

                        HStack(spacing: 16) {
                            BrowserHyperlinkView(
                                title: L10n.t("about.open_github", "Открыть GitHub"),
                                systemImage: "chevron.left.forwardslash.chevron.right",
                                url: AboutAppInfo.githubRepoURL,
                                accentColor: theme.resolvedAccentColor,
                                fontSize: interfaceScale.captionFontSize
                            )
                            BrowserHyperlinkView(
                                title: L10n.t("about.open_releases", "Релизы на GitHub"),
                                systemImage: "tag",
                                url: AboutAppInfo.githubReleasesURL,
                                accentColor: theme.resolvedAccentColor,
                                fontSize: interfaceScale.captionFontSize
                            )
                            BrowserHyperlinkView(
                                title: L10n.t("about.download_latest_dmg", "Скачать последний DMG"),
                                systemImage: "arrow.down.circle",
                                url: AboutAppInfo.latestDMGDownloadURL,
                                accentColor: theme.resolvedAccentColor,
                                fontSize: interfaceScale.captionFontSize
                            )
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.resolvedSecondaryText.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(theme.isAdaptiveSystemDefault ? Color(nsColor: .separatorColor) : theme.borderColor.swiftUIColor, lineWidth: 1)
                    )
                }

                if let msg = feedback.copiedMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(theme.resolvedAccentColor)
                }
            }

            Section(L10n.t("about.system_info_section", "Информация о системе")) {
                HStack(spacing: 10) {
                    Text(summary)
                        .font(.system(size: interfaceScale.captionFontSize, design: .monospaced))
                        .foregroundStyle(theme.resolvedSecondaryText)
                        .textSelection(.enabled)
                    Spacer()
                    Button(L10n.t("about.copy_diag", "Скопировать диагностику")) {
                        feedback.copyToPasteboard(summary, feedback: L10n.t("about.diag_copied", "Скопировано"))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(theme.isAdaptiveSystemDefault ? .automatic : .hidden)
        .background(theme.isAdaptiveSystemDefault ? Color.clear : theme.cardBackground.swiftUIColor)
    }
}
