import Foundation

enum BookmarkSearchProvider {
    /// Unified offsets aligned with `FuzzyMatcher.Tier` so bookmarks rank
    /// fairly alongside applications while keeping same-tier apps slightly
    /// preferred and prioritizing title > URL > folder matches.
    private enum FieldOffset {
        static let title: Double = -50
        static let url: Double = -1100
        static let folder: Double = -1500
    }

    static func scoredResults(
        entries: [BookmarkEntry],
        query: String,
        preferences: BookmarkPreferences
    ) -> [ScoredSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = Dictionary(
            grouping: entries.filter { ActionExecutor.isAllowedWebURL($0.url) },
            by: { $0.url.absoluteString }
        )

        return groups.values.compactMap { group in
            let scored = group.compactMap { entry -> (BookmarkEntry, Double)? in
                if trimmed.isEmpty { return (entry, 0) }
                guard let score = score(entry: entry, query: trimmed, preferences: preferences) else {
                    return nil
                }
                return (entry, score)
            }.sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0.title.localizedStandardCompare(rhs.0.title) == .orderedAscending
            }
            guard let best = scored.first else { return nil }
            let sources = Set(
                group.map { "Chrome／" + $0.sourceName + ($0.folderPath.isEmpty ? "" : " · " + $0.folderPath) }
            ).sorted()
            let result = SearchResult(
                id: "bookmark:" + best.0.url.absoluteString,
                title: best.0.title,
                subtitle: ([best.0.url.host ?? best.0.url.absoluteString] + sources).joined(separator: " · "),
                symbol: "bookmark",
                action: .openURL(best.0.url)
            )
            return ScoredSearchResult(
                result: result,
                score: best.1,
                usageKey: UsageStore.bookmarkKey(for: best.0.url),
                isApplication: false
            )
        }
    }

    static func results(
        entries: [BookmarkEntry],
        query: String,
        preferences: BookmarkPreferences,
        usage: UsageStore? = nil,
        rememberUsage: Bool = false,
        limit: Int = 50
    ) -> [SearchResult] {
        guard limit > 0 else { return [] }
        let candidates = scoredResults(entries: entries, query: query, preferences: preferences)
        if let usage {
            return SearchRanker.rank(candidates, query: query, usage: usage, rememberUsage: rememberUsage, limit: limit)
        }
        return candidates
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                let titleOrder = lhs.result.title.localizedStandardCompare(rhs.result.title)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                return lhs.result.id < rhs.result.id
            }
            .prefix(limit)
            .map(\.result)
    }

    // MARK: - Field scoring

    private static func score(
        entry: BookmarkEntry,
        query: String,
        preferences: BookmarkPreferences
    ) -> Double? {
        let fields = searchableFields(for: entry, query: query, preferences: preferences)
        guard !fields.isEmpty else { return nil }

        let singleFieldBest = fields
            .compactMap { field -> Double? in
                guard let base = FuzzyMatcher.score(text: field.text, query: query, mode: field.mode) else {
                    return nil
                }
                return base + field.offset
            }
            .max()

        if let singleFieldBest {
            return singleFieldBest
        }

        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count > 1 else { return nil }
        return crossFieldScore(fields: fields, tokens: tokens)
    }

    private struct SearchableField {
        let text: String
        let offset: Double
        let mode: FuzzyMatcher.MatchMode
    }

    private static func searchableFields(
        for entry: BookmarkEntry,
        query: String,
        preferences: BookmarkPreferences
    ) -> [SearchableField] {
        var fields: [SearchableField] = []
        if preferences.matchTitle, !entry.title.isEmpty {
            fields.append(SearchableField(text: entry.title, offset: FieldOffset.title, mode: .wordStart))
        }
        if preferences.matchURL {
            for candidate in searchableURLForms(entry.url.absoluteString, query: query) {
                fields.append(SearchableField(text: candidate, offset: FieldOffset.url, mode: .urlWordStart))
            }
        }
        if preferences.matchFolders, !entry.folderPath.isEmpty {
            fields.append(SearchableField(text: entry.folderPath, offset: FieldOffset.folder, mode: .wordStart))
        }
        return fields
    }

    /// Strips `http://` / `https://` unless the user explicitly typed a scheme,
    /// and includes a `www.`-stripped variant so hostnames match at prefix level.
    private static func searchableURLForms(_ rawURL: String, query: String) -> [String] {
        let decoded = rawURL.removingPercentEncoding ?? rawURL
        let loweredQuery = query.lowercased()
        if loweredQuery.hasPrefix("http://") || loweredQuery.hasPrefix("https://") {
            return [decoded]
        }

        let withoutScheme: String
        let lowered = decoded.lowercased()
        if lowered.hasPrefix("https://") {
            withoutScheme = String(decoded.dropFirst(8))
        } else if lowered.hasPrefix("http://") {
            withoutScheme = String(decoded.dropFirst(7))
        } else {
            withoutScheme = decoded
        }

        var forms = [withoutScheme]
        if withoutScheme.lowercased().hasPrefix("www.") {
            forms.append(String(withoutScheme.dropFirst(4)))
        }
        return forms
    }

    private static func crossFieldScore(
        fields: [SearchableField],
        tokens: [String]
    ) -> Double? {
        var normalizedScores: [Double] = []
        normalizedScores.reserveCapacity(tokens.count)
        var worstOffset = FieldOffset.title

        for token in tokens {
            var bestAdjusted: Double?
            var bestRaw: Double = 0
            var bestOffset = FieldOffset.title
            for field in fields {
                guard let score = FuzzyMatcher.score(text: field.text, query: token, mode: field.mode) else {
                    continue
                }
                let adjusted = score + field.offset
                if bestAdjusted == nil || adjusted > bestAdjusted! {
                    bestAdjusted = adjusted
                    bestRaw = score
                    bestOffset = field.offset
                }
            }
            guard bestAdjusted != nil else { return nil }
            normalizedScores.append(min(1.0, bestRaw / FuzzyMatcher.Tier.exact))
            worstOffset = min(worstOffset, bestOffset)
        }

        let avgQuality = normalizedScores.reduce(0, +) / Double(normalizedScores.count)
        // Cross-field combinations rank cleanly below single-field matches while
        // preserving relative token-match quality within the cross-field band.
        return FuzzyMatcher.Tier.wordBoundary
            + avgQuality * FuzzyMatcher.Tier.maxQualityReward
            + worstOffset
    }
}
