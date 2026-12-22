import Foundation
import os

/// Описание доступного языкового пакета (встроенного или пользовательского `.lang`).
public struct LanguagePackInfo: Identifiable, Hashable, Sendable {
    public let code: String
    public let displayName: String
    public let englishName: String
    public let isUserProvided: Bool
    public let fileURL: URL

    public var id: String { code }

    public init(code: String, displayName: String, englishName: String, isUserProvided: Bool, fileURL: URL) {
        self.code = code
        self.displayName = displayName
        self.englishName = englishName
        self.isUserProvided = isUserProvided
        self.fileURL = fileURL
    }
}

/// Ошибки импорта и экспорта внешних языковых файлов.
public enum LocalizationError: LocalizedError, Sendable {
    case emptyLanguageFile(String)
    case missingLanguagePack(String)

    public var errorDescription: String? {
        switch self {
        case .emptyLanguageFile(let name):
            return L10n.f("lang.error.empty_file", "Language file \"%@\" contains no translation keys.", name)
        case .missingLanguagePack(let code):
            return L10n.f("lang.error.missing_pack", "Language pack \"%@\" was not found.", code)
        }
    }
}

/// Потокобезопасный менеджер внешней локализации MacComander на базе `.lang` файлов.
public final class LocalizationManager: @unchecked Sendable {
    public static let shared = LocalizationManager()
    public static let didChangeNotification = Notification.Name("com.maccomander.localization.didChange")

    private struct State: Sendable {
        var currentCode: String = "ru"
        var packs: [String: LanguagePackInfo] = [:]
        var builtinTables: [String: [String: String]] = [:]
        var userTables: [String: [String: String]] = [:]
        var effectiveTables: [String: [String: String]] = [:]
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let builtinDirectoryURL: URL?
    public let userLanguagesDirectoryURL: URL

    public init(builtinDirectoryURL: URL? = nil, userDirectoryURL: URL? = nil) {
        self.builtinDirectoryURL = builtinDirectoryURL ?? Self.discoverBuiltinLanguagesDirectory()
        self.userLanguagesDirectoryURL = userDirectoryURL ?? Self.defaultUserLanguagesDirectory()
        reloadLanguages()
    }

    public var currentLanguageCode: String {
        lock.withLock { $0.currentCode }
    }

    public var availableLanguages: [LanguagePackInfo] {
        lock.withLock { state in
            state.packs.values.sorted { lhs, rhs in
                if lhs.isUserProvided != rhs.isUserProvided {
                    return !lhs.isUserProvided
                }
                if lhs.code == "ru" { return true }
                if rhs.code == "ru" { return false }
                if lhs.code == "en" { return true }
                if rhs.code == "en" { return false }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
        }
    }

    public func setLanguage(_ code: String) {
        let normalized = LangFileParser.normalizedCode(code)
        let changed = lock.withLock { state -> Bool in
            let target = state.packs[normalized] != nil ? normalized : (state.packs["ru"] != nil ? "ru" : (state.packs["en"] != nil ? "en" : normalized))
            guard state.currentCode != target else { return false }
            state.currentCode = target
            return true
        }
        if changed {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public func reloadLanguages() {
        let builtin = Self.loadPacks(from: builtinDirectoryURL, isUserProvided: false)
        let user = Self.loadPacks(from: userLanguagesDirectoryURL, isUserProvided: true)

        var packs: [String: LanguagePackInfo] = [:]
        var builtinTables: [String: [String: String]] = [:]
        var userTables: [String: [String: String]] = [:]
        var effectiveTables: [String: [String: String]] = [:]

        for entry in builtin {
            packs[entry.info.code] = entry.info
            builtinTables[entry.info.code] = entry.strings
            effectiveTables[entry.info.code] = entry.strings
        }
        for entry in user {
            let code = entry.info.code
            userTables[code] = entry.strings
            if var merged = effectiveTables[code] {
                for (key, value) in entry.strings {
                    merged[key] = value
                }
                effectiveTables[code] = merged
            } else {
                effectiveTables[code] = entry.strings
            }
            packs[code] = entry.info
        }

        let finalPacks = packs
        let finalBuiltin = builtinTables
        let finalUser = userTables
        let finalEffective = effectiveTables
        lock.withLock { state in
            state.packs = finalPacks
            state.builtinTables = finalBuiltin
            state.userTables = finalUser
            state.effectiveTables = finalEffective
            if state.packs[state.currentCode] == nil {
                state.currentCode = state.packs["ru"] != nil ? "ru" : (state.packs["en"] != nil ? "en" : state.currentCode)
            }
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func text(_ key: String, fallback: String? = nil) -> String {
        lock.withLock { state in
            if let value = state.effectiveTables[state.currentCode]?[key], !value.isEmpty {
                return value
            }
            if let enValue = state.builtinTables["en"]?[key], !enValue.isEmpty {
                return enValue
            }
            if let ruValue = state.builtinTables["ru"]?[key], !ruValue.isEmpty {
                return ruValue
            }
            return fallback ?? key
        }
    }

    public func allKeys(for languageCode: String) -> Set<String> {
        let code = LangFileParser.normalizedCode(languageCode)
        return lock.withLock { state in
            Set(state.effectiveTables[code]?.keys ?? [:].keys)
        }
    }

    public func importLanguageFile(from sourceURL: URL) throws -> LanguagePackInfo {
        let content = try String(contentsOf: sourceURL, encoding: .utf8)
        let fallbackCode = sourceURL.deletingPathExtension().lastPathComponent
        let parsed = LangFileParser.parse(content, fallbackCode: fallbackCode)
        guard !parsed.strings.isEmpty else {
            throw LocalizationError.emptyLanguageFile(sourceURL.lastPathComponent)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: userLanguagesDirectoryURL, withIntermediateDirectories: true)
        let destination = userLanguagesDirectoryURL.appendingPathComponent("\(parsed.code).lang")
        if sourceURL.standardizedFileURL != destination.standardizedFileURL {
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: sourceURL, to: destination)
        }
        reloadLanguages()
        guard let imported = lock.withLock({ $0.packs[parsed.code] }) else {
            throw LocalizationError.missingLanguagePack(parsed.code)
        }
        return imported
    }

    public func exportTemplate(languageCode: String, to destinationURL: URL) throws {
        let code = LangFileParser.normalizedCode(languageCode)
        let snapshot: (info: LanguagePackInfo, strings: [String: String])? = lock.withLock { state in
            guard let info = state.packs[code], let table = state.effectiveTables[code] else { return nil }
            return (info, table)
        }
        guard let snapshot else {
            throw LocalizationError.missingLanguagePack(code)
        }
        let serialized = LangFileParser.serialize(
            metaCode: snapshot.info.code,
            displayName: snapshot.info.displayName,
            englishName: snapshot.info.englishName,
            strings: snapshot.strings
        )
        try serialized.write(to: destinationURL, atomically: true, encoding: .utf8)
    }

    public static func defaultUserLanguagesDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("MacComander", isDirectory: true)
            .appendingPathComponent("Languages", isDirectory: true)
    }

    static func discoverBuiltinLanguagesDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let mainRes = Bundle.main.resourceURL {
            candidates.append(mainRes.appendingPathComponent("Languages", isDirectory: true))
            candidates.append(mainRes.appendingPathComponent("MacComander_CoreModels.bundle/Languages", isDirectory: true))
        }
        if let moduleRes = Bundle.module.resourceURL {
            candidates.append(moduleRes.appendingPathComponent("Languages", isDirectory: true))
        }
        return candidates.first { url in
            fm.fileExists(atPath: url.appendingPathComponent("ru.lang").path)
                || fm.fileExists(atPath: url.appendingPathComponent("en.lang").path)
        }
    }

    private struct LoadedPack {
        let info: LanguagePackInfo
        let strings: [String: String]
    }

    private static func loadPacks(from directory: URL?, isUserProvided: Bool) -> [LoadedPack] {
        guard let directory,
              let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        return entries
            .filter { $0.pathExtension.lowercased() == "lang" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let parsed = LangFileParser.parse(content, fallbackCode: url.deletingPathExtension().lastPathComponent)
                guard !parsed.strings.isEmpty else { return nil }
                let info = LanguagePackInfo(
                    code: parsed.code,
                    displayName: parsed.displayName,
                    englishName: parsed.englishName,
                    isUserProvided: isUserProvided,
                    fileURL: url
                )
                return LoadedPack(info: info, strings: parsed.strings)
            }
    }
}

/// Короткий фасад для получения локализованных строк MacComander.
public enum L10n {
    public static func t(_ key: String, _ fallback: String? = nil) -> String {
        LocalizationManager.shared.text(key, fallback: fallback)
    }

    public static func f(_ key: String, _ fallback: String? = nil, _ args: CVarArg...) -> String {
        let template = LocalizationManager.shared.text(key, fallback: fallback)
        return String(format: template, arguments: args)
    }

    /// Форматирует размер в десятичных единицах (1000) с единицами выбранного языка интерфейса.
    public static func formatBytes(_ bytes: Int64) -> String {
        let value = max(0, bytes)
        if value < 1_000 { return "\(value) \(t("unit.bytes", "Б"))" }
        if value < 1_000_000 {
            let kb = Double(value) / 1_000.0
            return "\(formatDecimal(kb, digits: kb < 10 ? 1 : 0)) \(t("unit.kb", "КБ"))"
        }
        if value < 1_000_000_000 {
            let mb = Double(value) / 1_000_000.0
            return "\(formatDecimal(mb, digits: mb < 100 ? 1 : 0)) \(t("unit.mb", "МБ"))"
        }
        if value < 1_000_000_000_000 {
            let gb = Double(value) / 1_000_000_000.0
            return "\(formatDecimal(gb, digits: 2)) \(t("unit.gb", "ГБ"))"
        }
        let tb = Double(value) / 1_000_000_000_000.0
        return "\(formatDecimal(tb, digits: 2)) \(t("unit.tb", "ТБ"))"
    }

    private static func formatDecimal(_ value: Double, digits: Int) -> String {
        let raw = String(format: "%.\(digits)f", value)
        guard digits > 0, raw.contains(".") else { return raw }
        return raw.replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }
}
