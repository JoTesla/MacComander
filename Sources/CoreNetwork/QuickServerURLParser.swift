import CoreModels
import Foundation

/// Результат разбора строки быстрого подключения к серверу или сетевой папке.
public struct ParsedServerInput: Sendable, Equatable {
    public let protocolType: RemoteProtocol
    public let host: String
    public let port: Int
    public let username: String
    public let password: String?
    public let initialPath: String
    public let useAnonymous: Bool
    public let suggestedName: String

    public init(
        protocolType: RemoteProtocol,
        host: String,
        port: Int,
        username: String,
        password: String?,
        initialPath: String,
        useAnonymous: Bool,
        suggestedName: String
    ) {
        self.protocolType = protocolType
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.initialPath = initialPath
        self.useAnonymous = useAnonymous
        self.suggestedName = suggestedName
    }
}

/// Ошибки разбора адреса быстрого подключения.
public enum QuickServerURLParseError: Error, LocalizedError, Sendable, Equatable {
    case emptyInput
    case invalidHost

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return L10n.t("remote.err.empty_address", "Введите адрес сервера или сетевого диска (например, smb://192.168.1.1/usb)")
        case .invalidHost:
            return L10n.t("remote.err.invalid_host", "Не удалось распознать имя сервера или IP-адрес")
        }
    }
}

/// Парсер адресов вида `smb://192.168.1.1/usb`, `\\192.168.1.1\disk`, `ftp://user@host/dir` и голых IP.
public enum QuickServerURLParser {
    public static func parse(_ raw: String, fallbackProtocol: RemoteProtocol = .smb) throws -> ParsedServerInput {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw QuickServerURLParseError.emptyInput }

        let normalized = normalizeInput(trimmed, fallbackProtocol: fallbackProtocol)
        guard let components = URLComponents(string: normalized.urlString),
              let rawHost = components.host,
              !rawHost.isEmpty else {
            throw QuickServerURLParseError.invalidHost
        }

        let host = rawHost
        let proto = normalized.protocolType
        let port = components.port ?? proto.defaultPort
        let decodedUser = components.user ?? ""
        let decodedPass = components.password
        let lowerUser = decodedUser.lowercased()
        let isGuest = (lowerUser == "guest" || lowerUser == "anonymous") && (decodedPass?.isEmpty ?? true)
        let username = isGuest ? "" : decodedUser
        let password = (decodedPass?.isEmpty ?? true) ? nil : decodedPass

        let rawPath = components.path
        let initialPath = rawPath.isEmpty ? "/" : rawPath
        let cleanShare = initialPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let nameSuffix = cleanShare.isEmpty ? host : "\(host)/\(cleanShare.split(separator: "/").first.map(String.init) ?? cleanShare)"
        let suggestedName = "\(proto.displayName) · \(nameSuffix)"

        return ParsedServerInput(
            protocolType: proto,
            host: host,
            port: port,
            username: username,
            password: password,
            initialPath: initialPath,
            useAnonymous: isGuest,
            suggestedName: suggestedName
        )
    }

    /// Формирует корректно экранированный URL-адрес для отображения в поле быстрого ввода.
    public static func formatAddress(for profile: RemoteConnectionProfile) -> String {
        var components = URLComponents()
        components.scheme = profile.protocolType.rawValue
        components.host = profile.host
        if profile.port != profile.protocolType.defaultPort {
            components.port = profile.port
        }
        if !profile.useAnonymous && !profile.username.isEmpty {
            components.user = profile.username
        }
        let normalizedPath = profile.initialPath.hasPrefix("/") ? profile.initialPath : "/\(profile.initialPath)"
        if normalizedPath != "/" {
            components.path = normalizedPath
        }
        return components.string ?? "\(profile.protocolType.rawValue)://\(profile.host)"
    }

    private static func normalizeInput(
        _ input: String,
        fallbackProtocol: RemoteProtocol
    ) -> (protocolType: RemoteProtocol, urlString: String) {
        if input.hasPrefix("\\\\") {
            let slashed = input.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
            return (.smb, encodePercentPath("smb://\(slashed)"))
        }
        if input.hasPrefix("//") {
            return (.smb, encodePercentPath("smb:\(input)"))
        }
        let lower = input.lowercased()
        if lower.hasPrefix("smb://") || lower.hasPrefix("cifs://") {
            let body = input.dropFirst(lower.hasPrefix("cifs://") ? 7 : 6)
            return (.smb, encodePercentPath("smb://\(body)"))
        }
        if lower.hasPrefix("ftp://") || lower.hasPrefix("ftps://") {
            let body = input.dropFirst(lower.hasPrefix("ftps://") ? 7 : 6)
            return (.ftp, encodePercentPath("ftp://\(body)"))
        }
        if lower.hasPrefix("sftp://") || lower.hasPrefix("ssh://") {
            let body = input.dropFirst(lower.hasPrefix("sftp://") ? 7 : 6)
            return (.sftp, encodePercentPath("sftp://\(body)"))
        }
        let replaced = input.replacingOccurrences(of: "\\", with: "/")
        return (fallbackProtocol, encodePercentPath("\(fallbackProtocol.rawValue)://\(replaced)"))
    }

    private static func encodePercentPath(_ candidate: String) -> String {
        guard let schemeEnd = candidate.range(of: "://") else { return candidate }
        let afterScheme = candidate[schemeEnd.upperBound...]
        guard let slashIdx = afterScheme.firstIndex(of: "/") else { return candidate }
        let authority = candidate[..<slashIdx]
        let pathPart = String(candidate[slashIdx...])
        let decodedPath = pathPart.removingPercentEncoding ?? pathPart
        let encodedPath = decodedPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? pathPart
        return "\(authority)\(encodedPath)"
    }
}
