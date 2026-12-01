import Foundation

/// Ranks search results using strict Alfred-style word-boundary matching.
///
/// Scoring is stateless: it inspects only target text and query.
/// Frecency and query latching are applied externally by `SearchRanker`.
enum FuzzyMatcher {
    enum MatchMode {
        /// Applications: allows word-boundary fuzzy jumps (initials, camelCase,
        /// and boundary-anchored segments like `aa` -> `Adobe Acrobat`,
        /// `vscode` -> `Visual Studio Code`, `actmon` -> `Activity Monitor`).
        case wordBoundary
        /// Bookmark titles & folders: requires each query token to match
        /// contiguously from a word boundary (or CJK character boundary),
        /// avoiding noisy initials hits across long webpage titles.
        case wordStart
        /// Bookmark URLs: like `wordStart`, but only non-alphanumeric delimiters
        /// and CJK boundaries start words — preventing hex IDs (`9aa1`) or
        /// base64 query tokens (`eyJhbGci`) from creating false word starts.
        case urlWordStart

        var usesCamelAndDigitBoundaries: Bool {
            self != .urlWordStart
        }
    }

    /// Adjacent tier bases are separated by at least 500 points and quality
    /// rewards stay within `0...300`, leaving a guaranteed 200-point gap so
    /// global frecency (`0...120`) can reorder within a tier without breaking
    /// stronger text-match tiers.
    enum Tier {
        static let exact: Double = 5000
        static let prefix: Double = 4000
        static let exactWord: Double = 3500
        static let wordStart: Double = 3000
        static let wordBoundary: Double = 2500
        static let maxQualityReward: Double = 300
    }

    /// Longest query that is scored. Longer input is not a meaningful query
    /// and would only burn CPU on a per-keystroke path.
    static let maxQueryLength = 512

    private struct Match {
        let base: Double
        let quality: Double
        let startIndex: Int
        let isContiguous: Bool

        var totalScore: Double {
            base + min(max(quality, 0), 1) * Tier.maxQualityReward
        }
    }

    private struct PreparedText {
        let chars: [Character]
        let lowered: [String]
        let wordStarts: [Bool]

        init(_ text: String, usesCamelAndDigitBoundaries: Bool) {
            let chars = Array(text.precomposedStringWithCanonicalMapping)
            self.chars = chars
            self.lowered = chars.map { $0.lowercased() }
            self.wordStarts = FuzzyMatcher.computeWordStarts(
                for: chars,
                usesCamelAndDigitBoundaries: usesCamelAndDigitBoundaries
            )
        }

        func endsWord(at lastIndex: Int) -> Bool {
            let nextIndex = lastIndex + 1
            guard nextIndex < chars.count else { return true }
            let next = chars[nextIndex]
            return (!next.isLetter && !next.isNumber) || wordStarts[nextIndex]
        }
    }

    /// Scores how well `item` matches `query` (best of display name and aliases).
    static func score(item: AppItem, query: String) -> Double? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxQueryLength else { return nil }

        return ([item.name] + item.aliases)
            .compactMap { score(text: $0, query: trimmed, mode: .wordBoundary) }
            .max()
    }

    /// Scores how well `text` matches `query` under the given strictness `mode`.
    static func score(text: String, query: String, mode: MatchMode = .wordBoundary) -> Double? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxQueryLength else { return nil }

        let target = PreparedText(text, usesCamelAndDigitBoundaries: mode.usesCamelAndDigitBoundaries)
        guard !target.chars.isEmpty else { return nil }

        let singleMatch = matchSingleSegment(in: target, query: trimmed, mode: mode)
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count > 1 else {
            return singleMatch?.totalScore
        }

        let multiMatch = matchMultiToken(in: target, tokens: tokens, mode: mode)
        switch (singleMatch, multiMatch) {
        case let (lhs?, rhs?): return max(lhs.totalScore, rhs.totalScore)
        case let (lhs?, nil): return lhs.totalScore
        case let (nil, rhs?): return rhs.totalScore
        case (nil, nil): return nil
        }
    }

    // MARK: - Single-segment matching

    private static func matchSingleSegment(
        in target: PreparedText,
        query: String,
        mode: MatchMode
    ) -> Match? {
        let needle = Array(query.precomposedStringWithCanonicalMapping).map { $0.lowercased() }
        guard !needle.isEmpty, needle.count <= target.lowered.count else { return nil }

        if target.lowered.count == needle.count, target.lowered == needle {
            return Match(base: Tier.exact, quality: 0, startIndex: 0, isContiguous: true)
        }

        if let contiguous = bestContiguousWordStartMatch(in: target, needle: needle) {
            return contiguous
        }

        guard mode == .wordBoundary, needle.count >= 2 else { return nil }
        return bestWordBoundaryMatch(in: target, needle: needle)
    }

    private static func bestContiguousWordStartMatch(
        in target: PreparedText,
        needle: [String]
    ) -> Match? {
        let lastStart = target.lowered.count - needle.count
        var best: Match?

        for start in 0...lastStart where target.wordStarts[start] {
            guard matchesContiguously(in: target.lowered, needle: needle, at: start) else { continue }
            let endIndex = start + needle.count - 1
            let completeWord = target.endsWord(at: endIndex)

            if start == 0 {
                let lenRatio = Double(needle.count) / Double(target.lowered.count)
                let quality = (completeWord ? 0.4 : 0.0) + 0.6 * lenRatio
                return Match(base: Tier.prefix, quality: quality, startIndex: 0, isContiguous: true)
            }

            let base = completeWord ? Tier.exactWord : Tier.wordStart
            let posScore = 1.0 / (1.0 + Double(start) / 8.0)
            let lenScore = Double(needle.count) / Double(target.lowered.count)
            let candidate = Match(
                base: base,
                quality: 0.4 * posScore + 0.6 * lenScore,
                startIndex: start,
                isContiguous: true
            )
            if best == nil || candidate.totalScore > best!.totalScore {
                best = candidate
            }
        }
        return best
    }

    private static func matchesContiguously(
        in haystack: [String],
        needle: [String],
        at start: Int
    ) -> Bool {
        for offset in 0..<needle.count where haystack[start + offset] != needle[offset] {
            return false
        }
        return true
    }

    // MARK: - Word-boundary fuzzy DP

    private struct BoundaryState {
        let firstPos: Int
        let jumps: Int
    }

    /// Finds the highest-quality sequence matching `needle` where the first
    /// character lands on a word boundary and every subsequent character either
    /// continues contiguously or jumps to a later word boundary. Runs in O(m*n).
    private static func bestWordBoundaryMatch(
        in target: PreparedText,
        needle: [String]
    ) -> Match? {
        let n = target.lowered.count
        var prev = [BoundaryState?](repeating: nil, count: n)
        var anyActive = false

        for i in 0..<n where target.wordStarts[i] && target.lowered[i] == needle[0] {
            prev[i] = BoundaryState(firstPos: i, jumps: 0)
            anyActive = true
        }
        guard anyActive else { return nil }

        for qi in 1..<needle.count {
            var next = [BoundaryState?](repeating: nil, count: n)
            var runningBest: BoundaryState?
            anyActive = false

            for i in 0..<n {
                if target.lowered[i] == needle[qi] {
                    let cont = i > 0 ? prev[i - 1] : nil
                    let jumped = target.wordStarts[i] ? runningBest.map {
                        BoundaryState(firstPos: $0.firstPos, jumps: $0.jumps + 1)
                    } : nil
                    if let chosen = betterState(cont, jumped) {
                        next[i] = chosen
                        anyActive = true
                    }
                }
                if let candidate = prev[i] {
                    runningBest = betterState(runningBest, candidate)
                }
            }
            guard anyActive else { return nil }
            prev = next
        }

        return bestMatchFromFinalStates(prev, targetLength: n, needleLength: needle.count)
    }

    private static func betterState(
        _ lhs: BoundaryState?,
        _ rhs: BoundaryState?
    ) -> BoundaryState? {
        switch (lhs, rhs) {
        case let (a?, b?):
            let aStartsZero = a.firstPos == 0
            let bStartsZero = b.firstPos == 0
            if aStartsZero != bStartsZero { return aStartsZero ? a : b }
            if a.jumps != b.jumps { return a.jumps < b.jumps ? a : b }
            return a.firstPos >= b.firstPos ? a : b
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    private static func bestMatchFromFinalStates(
        _ states: [BoundaryState?],
        targetLength: Int,
        needleLength: Int
    ) -> Match? {
        var best: Match?
        for (endPos, state) in states.enumerated() {
            guard let state else { continue }
            let span = endPos - state.firstPos + 1
            let startsZeroScore = state.firstPos == 0 ? 0.30 : 0.0
            let spanScore = 0.35 * (Double(needleLength) / Double(span))
            let lengthScore = 0.25 * (Double(needleLength) / Double(targetLength))
            let continuityScore = 0.10 * (1.0 - Double(state.jumps) / Double(max(1, needleLength - 1)))
            let candidate = Match(
                base: Tier.wordBoundary,
                quality: startsZeroScore + spanScore + lengthScore + continuityScore,
                startIndex: state.firstPos,
                isContiguous: false
            )
            if best == nil || candidate.totalScore > best!.totalScore {
                best = candidate
            }
        }
        return best
    }

    // MARK: - Multi-token matching

    private static func matchMultiToken(
        in target: PreparedText,
        tokens: [String],
        mode: MatchMode
    ) -> Match? {
        var matches: [Match] = []
        matches.reserveCapacity(tokens.count)

        for token in tokens {
            guard let tokenMatch = matchSingleSegment(in: target, query: token, mode: mode) else {
                return nil
            }
            matches.append(tokenMatch)
        }

        let allContiguous = matches.allSatisfy(\.isContiguous)
        var ordered = true
        for index in 1..<matches.count where matches[index].startIndex <= matches[index - 1].startIndex {
            ordered = false
            break
        }

        let averageQuality = matches.reduce(0.0) { $0 + $1.quality } / Double(matches.count)
        let startsZeroBonus = matches.first?.startIndex == 0 ? 0.15 : 0.0
        let base = (allContiguous && ordered) ? Tier.wordStart : Tier.wordBoundary
        return Match(
            base: base,
            quality: min(1.0, averageQuality * 0.85 + startsZeroBonus),
            startIndex: matches.first?.startIndex ?? 0,
            isContiguous: false
        )
    }

    // MARK: - Word boundaries

    private static func computeWordStarts(
        for chars: [Character],
        usesCamelAndDigitBoundaries: Bool
    ) -> [Bool] {
        var starts = [Bool](repeating: false, count: chars.count)
        for index in chars.indices {
            starts[index] = isWordStart(
                in: chars,
                at: index,
                usesCamelAndDigitBoundaries: usesCamelAndDigitBoundaries
            )
        }
        return starts
    }

    private static func isWordStart(
        in chars: [Character],
        at index: Int,
        usesCamelAndDigitBoundaries: Bool
    ) -> Bool {
        guard index > 0 else { return true }
        let current = chars[index]
        let previous = chars[index - 1]

        if isCJK(current) || isCJK(previous) { return true }
        if !previous.isLetter && !previous.isNumber { return true }
        guard usesCamelAndDigitBoundaries else { return false }
        if previous.isNumber != current.isNumber { return true }
        if previous.isLowercase && current.isUppercase { return true }
        if previous.isUppercase && current.isUppercase,
           index + 1 < chars.count,
           chars[index + 1].isLowercase {
            return true
        }
        return false
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2A6DF:
            return true
        default:
            return false
        }
    }
}
