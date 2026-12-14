import CoreModels
import Foundation
import Network

/// Устройство или сервер, найденные в локальной сети через Bonjour / mDNS.
public struct DiscoveredNetworkService: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let displayName: String
    public let protocolType: RemoteProtocol
    public let endpoint: NWEndpoint
}

/// Поиск локальных SMB / FTP / SFTP устройств (роутеры, NAS, Mac) через Bonjour `NWBrowser`.
@MainActor
public final class LocalNetworkDiscovery: ObservableObject {
    @Published public private(set) var services: [DiscoveredNetworkService] = []
    private var browsers: [NWBrowser] = []
    private var itemsByServiceType: [RemoteProtocol: [DiscoveredNetworkService]] = [:]

    public init() {}

    public func start() {
        stop()
        let descriptors: [(String, RemoteProtocol)] = [("_smb._tcp", .smb), ("_ftp._tcp", .ftp), ("_sftp-ssh._tcp", .sftp)]
        for (bonjourType, proto) in descriptors {
            let browser = NWBrowser(for: .bonjour(type: bonjourType, domain: "local."), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let mapped: [DiscoveredNetworkService] = results.compactMap { result in
                    guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                    return DiscoveredNetworkService(
                        id: "\(proto.rawValue)::\(name)",
                        displayName: name,
                        protocolType: proto,
                        endpoint: result.endpoint
                    )
                }
                Task { @MainActor [weak self] in
                    self?.itemsByServiceType[proto] = mapped
                    self?.rebuildSortedList()
                }
            }
            browser.start(queue: DispatchQueue.global(qos: .utility))
            browsers.append(browser)
        }
    }

    public func stop() {
        for browser in browsers { browser.cancel() }
        browsers.removeAll()
        itemsByServiceType.removeAll()
        services = []
    }

    /// Разрешает Bonjour endpoint в IP-адрес или `<name>.local` с поддержкой отмены Task.
    public func resolveHost(for service: DiscoveredNetworkService) async -> (host: String, port: Int?) {
        let fallbackHost = "\(service.displayName.replacingOccurrences(of: " ", with: "-")).local"
        let conn = NWConnection(to: service.endpoint, using: .tcp)
        let box = ResolveOnceBox()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.setContinuation(continuation)
                let queue = DispatchQueue(label: "com.maccommander.bonjour.resolve", qos: .userInitiated)
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if let remote = conn.currentPath?.remoteEndpoint,
                           case .hostPort(let host, let port) = remote {
                            let clean = Self.cleanHostString("\(host)")
                            conn.cancel()
                            box.claim()?.resume(returning: (clean, Int(port.rawValue)))
                        } else {
                            conn.cancel()
                            box.claim()?.resume(returning: (fallbackHost, nil))
                        }
                    case .failed, .cancelled:
                        conn.cancel()
                        box.claim()?.resume(returning: (fallbackHost, nil))
                    default:
                        break
                    }
                }
                conn.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 2.0) {
                    conn.cancel()
                    box.claim()?.resume(returning: (fallbackHost, nil))
                }
            }
        } onCancel: {
            conn.cancel()
            box.claim()?.resume(returning: (fallbackHost, nil))
        }
    }

    private func rebuildSortedList() {
        services = itemsByServiceType.values
            .flatMap { $0 }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private nonisolated static func cleanHostString(_ raw: String) -> String {
        if let pct = raw.firstIndex(of: "%") { return String(raw[..<pct]) }
        return raw
    }
}

private final class ResolveOnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var continuation: CheckedContinuation<(host: String, port: Int?), Never>?
    func setContinuation(_ cont: CheckedContinuation<(host: String, port: Int?), Never>) {
        lock.lock(); defer { lock.unlock() }
        if done { cont.resume(returning: ("", nil)); return }
        continuation = cont
    }
    func claim() -> CheckedContinuation<(host: String, port: Int?), Never>? {
        lock.lock(); defer { lock.unlock() }
        if done { return nil }
        done = true
        let cont = continuation; continuation = nil
        return cont
    }
}
