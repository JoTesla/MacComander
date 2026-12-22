import AppKit
import CoreModels
import CoreOperations
import Foundation

/// Диалог запроса пароля администратора для выполнения `sudo` с сохранением Full Disk Access от MacComander.
public enum AdminPasswordPrompt {
    public static func register() {
        PrivilegedFileDeleter.configurePasswordPrompt { prompt in
            requestPassword(prompt: prompt)
        }
    }

    private static func requestPassword(prompt: String) -> String? {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { showAlert(prompt: prompt) }
        }
        return DispatchQueue.main.sync { showAlert(prompt: prompt) }
    }

    @MainActor
    private static func showAlert(prompt: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if let icon = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil) {
            alert.icon = icon
        }
        alert.messageText = L10n.t("privileged.delete.auth_title", "Требуются права администратора")
        alert.informativeText = prompt
        alert.addButton(withTitle: L10n.t("privileged.delete.confirm_button", "Подтвердить"))
        alert.addButton(withTitle: L10n.t("analyzer.cancel", "Отмена"))

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let password = field.stringValue
        return password.isEmpty ? nil : password
    }
}
