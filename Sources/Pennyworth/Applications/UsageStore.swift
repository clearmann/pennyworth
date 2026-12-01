import Foundation
import os

final class UsageStore {
    private struct Entry: Codable {
        let count: Int
        let lastUsed: Date
    }

    private static let itemKeyStorage = "launcher.usage.v1"
    private static let queryKeyStorage = "launcher.query_usage.v1"
    private static let maxTrackedQueries = 500
    private static let maxItemsPerQuery = 10
    private static let maxGlobalBonus: Double = 120
    private static let latchHalfLifeSeconds: TimeInterval = 14 * 86400

    private let defaults: UserDefaults
    private let now: () -> Date
    private var entries: [String: Entry]
    private var queryEntries: [String: [String: Entry]]

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        self.entries = Self.decode([String: Entry].self, forKey: Self.itemKeyStorage, from: defaults, label: "使用记录")
        self.queryEntries = Self.decode([String: [String: Entry]].self, forKey: Self.queryKeyStorage, from: defaults, label: "关键词学习记录")
    }

    static func applicationKey(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    static func bookmarkKey(for url: URL) -> String {
        "bookmark:\(url.absoluteString)"
    }

    static func normalizedQuery(_ query: String) -> String {
        query
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    func record(_ url: URL) throws {
        try record(itemKey: Self.applicationKey(for: url), query: nil)
    }

    func record(itemKey: String, query: String? = nil) throws {
        let timestamp = now()
        let nextCount = min(entries[itemKey]?.count ?? 0, 9999) + 1
        let updatedEntries = entries.merging([itemKey: Entry(count: nextCount, lastUsed: timestamp)]) { _, new in new }
        let encodedEntries = try JSONEncoder().encode(updatedEntries)

        var updatedQueries = queryEntries
        var encodedQueries: Data?
        if let rawQuery = query {
            let normalized = Self.normalizedQuery(rawQuery)
            if !normalized.isEmpty {
                updatedQueries = Self.updatingQueryEntries(
                    queryEntries,
                    query: normalized,
                    itemKey: itemKey,
                    timestamp: timestamp
                )
                encodedQueries = try JSONEncoder().encode(updatedQueries)
            }
        }

        defaults.set(encodedEntries, forKey: Self.itemKeyStorage)
        entries = updatedEntries
        if let encodedQueries {
            defaults.set(encodedQueries, forKey: Self.queryKeyStorage)
            queryEntries = updatedQueries
        }
    }

    func bonus(for url: URL) -> Double {
        itemBonus(for: Self.applicationKey(for: url))
    }

    /// Global frecency bonus in `0...120`, strictly below the 200-point gap
    /// between match tiers so frequent items can reorder within the same tier
    /// without overtaking a stronger match tier on unrelated queries.
    func itemBonus(for itemKey: String) -> Double {
        guard let entry = entries[itemKey], entry.count > 0 else { return 0 }
        let days = max(0, now().timeIntervalSince(entry.lastUsed) / 86400)
        let frequency = Double(entry.count) / Double(entry.count + 4)
        let recency = 1.0 / (1.0 + days / 7.0)
        return min(Self.maxGlobalBonus, frequency * 75 + recency * 45)
    }

    /// Decayed Alfred-style query-latching weight for a specific typed query.
    /// Returns `0` if this item has never been chosen for `query`.
    func queryWeight(for itemKey: String, query: String) -> Double {
        let normalized = Self.normalizedQuery(query)
        guard !normalized.isEmpty,
              let entry = queryEntries[normalized]?[itemKey],
              entry.count > 0 else { return 0 }
        let elapsed = max(0, now().timeIntervalSince(entry.lastUsed))
        return Double(entry.count) * pow(0.5, elapsed / Self.latchHalfLifeSeconds)
    }

    func clear() {
        defaults.removeObject(forKey: Self.itemKeyStorage)
        defaults.removeObject(forKey: Self.queryKeyStorage)
        entries = [:]
        queryEntries = [:]
    }

    // MARK: - Persistence helpers

    private static func decode<T: Decodable>(
        _ type: T.Type,
        forKey key: String,
        from defaults: UserDefaults,
        label: String
    ) -> T where T: ExpressibleByDictionaryLiteral {
        do {
            return try defaults.data(forKey: key).map {
                try JSONDecoder().decode(T.self, from: $0)
            } ?? [:]
        } catch {
            Logger(subsystem: "com.clearmann.pennyworth", category: "Usage").error("\(label)损坏，已忽略")
            return [:]
        }
    }

    private static func updatingQueryEntries(
        _ existing: [String: [String: Entry]],
        query: String,
        itemKey: String,
        timestamp: Date
    ) -> [String: [String: Entry]] {
        let currentMap = existing[query] ?? [:]
        let nextCount = min(currentMap[itemKey]?.count ?? 0, 9999) + 1
        var updatedMap = currentMap.merging([itemKey: Entry(count: nextCount, lastUsed: timestamp)]) { _, new in new }

        if updatedMap.count > maxItemsPerQuery {
            let kept = updatedMap
                .sorted { $0.value.lastUsed > $1.value.lastUsed }
                .prefix(maxItemsPerQuery)
            updatedMap = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }

        var updated = existing.merging([query: updatedMap]) { _, new in new }
        if updated.count > maxTrackedQueries {
            let kept = updated
                .sorted { latestDate(in: $0.value) > latestDate(in: $1.value) }
                .prefix(maxTrackedQueries)
            updated = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        return updated
    }

    private static func latestDate(in map: [String: Entry]) -> Date {
        map.values.map(\.lastUsed).max() ?? .distantPast
    }
}

enum ApplicationSearchProvider {
    static func scoredResults(items: [AppItem], query: String) -> [ScoredSearchResult] {
        items.compactMap { item in
            guard let score = query.isEmpty ? 0 : FuzzyMatcher.score(item: item, query: query) else {
                return nil
            }
            return ScoredSearchResult(
                result: SearchResult(
                    id: "app:\(item.url.path)",
                    title: item.name,
                    subtitle: item.url.path,
                    symbol: "app",
                    action: .openApplication(item.url)
                ),
                score: score,
                usageKey: UsageStore.applicationKey(for: item.url),
                isApplication: true
            )
        }
    }

    static func results(items: [AppItem], query: String, usage: UsageStore, enabled: Bool) -> [SearchResult] {
        let candidates = scoredResults(items: items, query: query)
        return SearchRanker.rank(candidates, query: query, usage: usage, rememberUsage: enabled, limit: 49)
    }
}
