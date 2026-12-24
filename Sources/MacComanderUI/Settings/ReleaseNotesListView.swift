import AppKit
import CoreModels
import SwiftUI

@MainActor
private final class HyperlinkHoverState: ObservableObject {
    @Published var isHovered = false
}

/// Гиперссылка для внешнего перехода в браузер (подчёркивание, стрелка, курсор руки).
struct BrowserHyperlinkView: View {
    let title: String
    let systemImage: String
    let url: URL
    let accentColor: Color
    var fontSize: CGFloat = 12
    @StateObject private var hoverState = HyperlinkHoverState()

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: max(10, fontSize - 1)))
                Text(title)
                    .underline()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: max(8, fontSize - 3), weight: .semibold))
                    .opacity(0.8)
            }
            .font(.system(size: fontSize))
            .foregroundStyle(hoverState.isHovered ? accentColor.opacity(0.82) : accentColor)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering && !hoverState.isHovered {
                hoverState.isHovered = true
                NSCursor.pointingHand.push()
            } else if !hovering && hoverState.isHovered {
                hoverState.isHovered = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if hoverState.isHovered {
                NSCursor.pop()
                hoverState.isHovered = false
            }
        }
    }
}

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
