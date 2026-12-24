import Foundation
@testable import MacComanderUI
import Testing

@Suite("About Settings Tests")
struct AboutSettingsTests {
    @Test("AboutAppInfo содержит корректные контакты, ссылки на GitHub и валидный mailto")
    func aboutInfoAndMailtoURL() throws {
        #expect(AboutAppInfo.appName == "MacComander")
        #expect(AboutAppInfo.contactEmail == "jofagoth@gmail.com")
        #expect(AboutAppInfo.githubRepoURL.absoluteString == "https://github.com/JoTesla/MacComander")
        #expect(AboutAppInfo.githubIssuesURL.absoluteString == "https://github.com/JoTesla/MacComander/issues/new")
        #expect(AboutAppInfo.githubReleasesURL.absoluteString == "https://github.com/JoTesla/MacComander/releases")
        #expect(AboutAppInfo.latestDMGDownloadURL.absoluteString == "https://github.com/JoTesla/MacComander/releases/latest/download/MacComander.dmg")

        let summary = AboutAppInfo.diagnosticSummary(
            appVersion: "1.3.3",
            osVersion: "Version 15.2",
            architecture: "arm64"
        )
        #expect(summary.contains("MacComander v1.3.3"))
        #expect(summary.contains("arm64"))
        #expect(summary.contains("Version 15.2"))

        let mailto = try #require(
            AboutAppInfo.mailtoURL(
                appVersion: "1.3.3",
                osVersion: "Version 15.2",
                architecture: "arm64"
            )
        )
        let components = try #require(URLComponents(url: mailto, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "mailto")
        #expect(components.path == "jofagoth@gmail.com")
        let subject = components.queryItems?.first(where: { $0.name == "subject" })?.value ?? ""
        let body = components.queryItems?.first(where: { $0.name == "body" })?.value ?? ""
        #expect(subject.contains("1.3.3"))
        #expect(body.contains("Version 15.2"))
        #expect(body.contains("arm64"))
    }

    @Test("SettingsTab включает вкладки «Кнопки тулбара» и «О программе»")
    func settingsTabIncludesAbout() {
        let all = SettingsTab.allCases
        #expect(all.count == 7)
        #expect(all.contains(.toolbar))
        #expect(SettingsTab.toolbar.rawValue == "Кнопки тулбара")
        #expect(SettingsTab.toolbar.symbolName == "menubar.rectangle")
        #expect(all.last == .about)
        #expect(SettingsTab.about.rawValue == "О программе")
        #expect(SettingsTab.about.symbolName == "info.circle")
    }
}
