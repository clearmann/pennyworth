import Foundation

/// A candidate search result with a unified relevance score across providers.
struct ScoredSearchResult: Equatable {
    let result: SearchResult
    let score: Double
    let usageKey: String?
    let isApplication: Bool
}

/// Combines and ranks scored candidates from applications and bookmarks using
/// Alfred-style query latching, within-tier frecency, and deterministic ties.
enum SearchRanker {
    static func rank(
        _ candidates: [ScoredSearchResult],
        query: String,
        usage: UsageStore,
        rememberUsage: Bool,
        limit: Int
    ) -> [SearchResult] {
        guard limit > 0, !candidates.isEmpty else { return [] }

        let decorated = candidates.map { candidate -> DecoratedCandidate in
            guard rememberUsage, let key = candidate.usageKey else {
                return DecoratedCandidate(
                    candidate: candidate,
                    queryWeight: 0,
                    effectiveScore: candidate.score
                )
            }
            let latchWeight = query.isEmpty ? 0 : usage.queryWeight(for: key, query: query)
            let frecency = usage.itemBonus(for: key)
            return DecoratedCandidate(
                candidate: candidate,
                queryWeight: latchWeight,
                effectiveScore: candidate.score + frecency
            )
        }

        return decorated
            .sorted(by: comesBefore)
            .prefix(limit)
            .map(\.candidate.result)
    }

    private struct DecoratedCandidate {
        let candidate: ScoredSearchResult
        let queryWeight: Double
        let effectiveScore: Double
    }

    private static func comesBefore(_ lhs: DecoratedCandidate, _ rhs: DecoratedCandidate) -> Bool {
        if lhs.queryWeight != rhs.queryWeight {
            return lhs.queryWeight > rhs.queryWeight
        }
        if lhs.effectiveScore != rhs.effectiveScore {
            return lhs.effectiveScore > rhs.effectiveScore
        }
        if lhs.candidate.isApplication != rhs.candidate.isApplication {
            return lhs.candidate.isApplication
        }
        let titleOrder = lhs.candidate.result.title.localizedStandardCompare(rhs.candidate.result.title)
        if titleOrder != .orderedSame {
            return titleOrder == .orderedAscending
        }
        return lhs.candidate.result.id < rhs.candidate.result.id
    }
}
