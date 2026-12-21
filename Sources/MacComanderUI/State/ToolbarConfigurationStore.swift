import CoreModels
import Foundation
import SwiftUI

/// Сериализуемый снимок конфигурации верхнего тулбара.
private struct ToolbarConfigurationPayload: Codable {
    var enabledItemIDs: [String]
    var orderedItemIDs: [String]?
    var knownItemIDs: [String]?
}

/// Хранилище порядка и видимости кнопок верхнего тулбара в `UserDefaults` (JSON).
@MainActor
public final class ToolbarConfigurationStore: ObservableObject {
    public static let defaultStorageKey = "com.maccomander.toolbar.v1"

    /// Изолированное несохраняемое хранилище для превью и вызовов без явного `AppSettingsStore`.
    static let ephemeralDefault = ToolbarConfigurationStore(
        defaults: UserDefaults(suiteName: "com.maccomander.toolbar.ephemeral") ?? .standard,
        storageKey: "com.maccomander.toolbar.ephemeral",
        persistChanges: false
    )

    @Published public private(set) var enabledItems: [ToolbarItemID]
    @Published public private(set) var orderedItems: [ToolbarItemID]

    private let defaults: UserDefaults
    private let storageKey: String
    private let persistChanges: Bool

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = ToolbarConfigurationStore.defaultStorageKey,
        persistChanges: Bool = true
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.persistChanges = persistChanges
        self.enabledItems = ToolbarItemID.defaultEnabledItems
        self.orderedItems = ToolbarItemID.allCases
        if persistChanges {
            load()
        }
    }

    public func isEnabled(_ id: ToolbarItemID) -> Bool {
        enabledItems.contains(id)
    }

    public func setEnabled(_ id: ToolbarItemID, _ enabled: Bool) {
        var enabledSet = Set(enabledItems)
        if enabled {
            enabledSet.insert(id)
        } else {
            enabledSet.remove(id)
        }
        if !orderedItems.contains(id) {
            orderedItems.append(id)
        }
        enabledItems = orderedItems.filter { enabledSet.contains($0) }
        save()
    }

    public func setEnabledItems(_ items: [ToolbarItemID]) {
        let deduplicated = Self.deduplicate(items)
        let enabledSet = Set(deduplicated)
        let tail = orderedItems.filter { !enabledSet.contains($0) }
        orderedItems = Self.appendMissingCases(to: deduplicated + tail)
        enabledItems = deduplicated
        save()
    }

    public func moveItems(fromOffsets: IndexSet, toOffset: Int) {
        guard !fromOffsets.isEmpty else { return }
        var updated = orderedItems
        updated.move(fromOffsets: fromOffsets, toOffset: toOffset)
        let enabledSet = Set(enabledItems)
        orderedItems = updated
        enabledItems = updated.filter { enabledSet.contains($0) }
        save()
    }

    public func moveItem(id: ToolbarItemID, toIndex: Int) {
        guard let currentIndex = orderedItems.firstIndex(of: id) else { return }
        let target = min(max(toIndex, 0), orderedItems.count - 1)
        guard currentIndex != target else { return }
        var updated = orderedItems
        let moved = updated.remove(at: currentIndex)
        updated.insert(moved, at: target)
        let enabledSet = Set(enabledItems)
        orderedItems = updated
        enabledItems = updated.filter { enabledSet.contains($0) }
        save()
    }

    public func resetToDefaults() {
        orderedItems = ToolbarItemID.allCases
        enabledItems = ToolbarItemID.defaultEnabledItems
        save()
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else {
            orderedItems = ToolbarItemID.allCases
            enabledItems = ToolbarItemID.defaultEnabledItems
            return
        }

        if let payload = try? JSONDecoder().decode(ToolbarConfigurationPayload.self, from: data) {
            applyLoaded(
                enabledRawIDs: payload.enabledItemIDs,
                orderedRawIDs: payload.orderedItemIDs,
                knownRawIDs: payload.knownItemIDs
            )
            return
        }

        if let rawArray = try? JSONDecoder().decode([String].self, from: data) {
            applyLoaded(enabledRawIDs: rawArray, orderedRawIDs: rawArray, knownRawIDs: nil)
            return
        }

        orderedItems = ToolbarItemID.allCases
        enabledItems = ToolbarItemID.defaultEnabledItems
    }

    private func applyLoaded(
        enabledRawIDs: [String],
        orderedRawIDs: [String]?,
        knownRawIDs: [String]?
    ) {
        var enabledSet = Set(enabledRawIDs.compactMap(ToolbarItemID.init(rawValue:)))
        let decodedOrder = Self.deduplicate((orderedRawIDs ?? enabledRawIDs).compactMap(ToolbarItemID.init(rawValue:)))
        let fullOrder = Self.appendMissingCases(to: decodedOrder)

        if let knownRawIDs {
            let knownSet = Set(knownRawIDs)
            for item in ToolbarItemID.allCases where !knownSet.contains(item.rawValue) && item.isEnabledByDefault {
                enabledSet.insert(item)
            }
        }

        orderedItems = fullOrder
        enabledItems = fullOrder.filter { enabledSet.contains($0) }
    }

    private func save() {
        guard persistChanges else { return }
        let payload = ToolbarConfigurationPayload(
            enabledItemIDs: enabledItems.map(\.rawValue),
            orderedItemIDs: orderedItems.map(\.rawValue),
            knownItemIDs: ToolbarItemID.allCases.map(\.rawValue)
        )
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private static func deduplicate(_ items: [ToolbarItemID]) -> [ToolbarItemID] {
        var seen = Set<ToolbarItemID>()
        var result: [ToolbarItemID] = []
        for item in items where seen.insert(item).inserted {
            result.append(item)
        }
        return result
    }

    private static func appendMissingCases(to items: [ToolbarItemID]) -> [ToolbarItemID] {
        var result = deduplicate(items)
        let existing = Set(result)
        for item in ToolbarItemID.allCases where !existing.contains(item) {
            result.append(item)
        }
        return result
    }
}
