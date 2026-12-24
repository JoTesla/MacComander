import CoreModels
import SwiftUI

/// Форматирует заметки о релизе GitHub Releases для компактного показа пользователю.
public enum ReleaseNotesFormatter {
    public static func cleanedLines(from rawNotes: String) -> [String] {
        rawNotes
            .components(separatedBy: .newlines)
            .compactMap { rawLine in
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
                for prefix in ["- ", "* ", "• "] where trimmed.hasPrefix(prefix) {
                    let body = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    return body.isEmpty ? nil : body
                }
                return trimmed
            }
    }

    public static func alertMessage(for release: AppReleaseInfo) -> String {
        let lines = cleanedLines(from: release.notes)
        let version = release.version.description
        guard !lines.isEmpty else {
            return L10n.f("settings.updates.alert_no_notes", "Обнаружено новое обновление MacComander v%@. Хотите установить его сейчас?", version)
        }
        let bulletList = lines.prefix(8).map { "• \($0)" }.joined(separator: "\n")
        return L10n.f("settings.updates.alert_with_notes", "Что нового в MacComander v%@:\n%@\n\nУстановить обновление сейчас?", version, bulletList)
    }
}

struct ReleaseNotesListView: View {
    let notes: String
    let theme: AppColorTheme
    var maxHeight: CGFloat = 180
    var fontSize: CGFloat = 12
    var selectable: Bool = true

    var body: some View {
        let lines = ReleaseNotesFormatter.cleanedLines(from: notes)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("settings.updates.whats_new", "Что нового"))
                    .font(.system(size: max(11, fontSize - 0.5), weight: .semibold))
                    .foregroundStyle(theme.resolvedPrimaryText)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            bulletText(line)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: maxHeight)
            }
        }
    }

    @ViewBuilder
    private func bulletText(_ line: String) -> some View {
        let base = Text("• \(line)")
            .font(.system(size: fontSize))
            .foregroundStyle(theme.resolvedSecondaryText)
            .fixedSize(horizontal: false, vertical: true)
        if selectable {
            base.textSelection(.enabled)
        } else {
            base
        }
    }
}
