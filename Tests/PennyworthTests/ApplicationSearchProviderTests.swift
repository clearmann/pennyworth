@testable import Pennyworth
import XCTest

final class ApplicationSearchProviderTests: XCTestCase {
    func testShortQueryMatchesOnlyWordBoundariesLikeAlfred() throws {
        let items = [
            AppItem(name: "Google Chrome Canary", url: URL(fileURLWithPath: "/Applications/Google Chrome Canary.app")),
            AppItem(name: "Stocks", url: URL(fileURLWithPath: "/System/Applications/Stocks.app")),
            AppItem(name: "Adobe Acrobat", url: URL(fileURLWithPath: "/Applications/Adobe Acrobat.app")),
            AppItem(
                name: "Artificial Analysis",
                url: URL(fileURLWithPath: "/Applications/Artificial Analysis.app"),
                aliases: ["aa"]
            ),
            AppItem(name: "Clock", url: URL(fileURLWithPath: "/System/Applications/Clock.app")),
            AppItem(name: "Safari", url: URL(fileURLWithPath: "/Applications/Safari.app")),
        ]
        let suiteName = "ApplicationSearchProviderTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let results = ApplicationSearchProvider.results(
            items: items,
            query: "aa",
            usage: UsageStore(defaults: defaults),
            enabled: false
        )

        XCTAssertEqual(
            results.map(\.title),
            ["Artificial Analysis", "Adobe Acrobat"]
        )
    }

    func testMixedRankingAndAlfredQueryLatchingForAppsAndBookmarks() throws {
        let suiteName = "ApplicationSearchProviderTests.Mixed.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var now = Date(timeIntervalSince1970: 1_000_000)
        let usage = UsageStore(defaults: defaults, now: { now })

        let apps = [
            AppItem(name: "Adobe Acrobat", url: URL(fileURLWithPath: "/Applications/Adobe Acrobat DC/Adobe Acrobat.app")),
            AppItem(name: "Google Chrome Canary", url: URL(fileURLWithPath: "/Applications/Google Chrome Canary.app")),
            AppItem(name: "股市", url: URL(fileURLWithPath: "/System/Applications/Stocks.app"), aliases: ["Stocks"]),
        ]
        let bookmarks = [
            BookmarkEntry(
                id: "1",
                title: "Artificial Analysis | aa",
                url: URL(string: "https://artificialanalysis.ai/zh/models")!,
                folderPath: "暂时",
                sourceID: "default",
                sourceName: "工作单位"
            ),
            BookmarkEntry(
                id: "2",
                title: "IIFAA-专注可信认证",
                url: URL(string: "https://example.com/a/b/a")!,
                folderPath: "认证",
                sourceID: "default",
                sourceName: "工作单位"
            ),
        ]

        let candidates = ApplicationSearchProvider.scoredResults(items: apps, query: "aa")
            + BookmarkSearchProvider.scoredResults(
                entries: bookmarks,
                query: "aa",
                preferences: BookmarkPreferences(enabled: true)
            )

        let initial = SearchRanker.rank(candidates, query: "aa", usage: usage, rememberUsage: true, limit: 50)
        XCTAssertEqual(initial.map(\.title), ["Artificial Analysis | aa", "Adobe Acrobat"])

        // Picking Adobe Acrobat for "aa" latches it to #1 for "aa".
        try usage.record(
            itemKey: UsageStore.applicationKey(for: apps[0].url),
            query: "aa"
        )
        let afterAppPick = SearchRanker.rank(candidates, query: "aa", usage: usage, rememberUsage: true, limit: 50)
        XCTAssertEqual(afterAppPick.map(\.title), ["Adobe Acrobat", "Artificial Analysis | aa"])

        // Disabling usage learning falls back to pure match quality.
        let withoutLearning = SearchRanker.rank(candidates, query: "aa", usage: usage, rememberUsage: false, limit: 50)
        XCTAssertEqual(withoutLearning.map(\.title), ["Artificial Analysis | aa", "Adobe Acrobat"])

        // Picking the bookmark more recently with equal count restores it to #1.
        now = now.addingTimeInterval(60)
        try usage.record(
            itemKey: UsageStore.bookmarkKey(for: bookmarks[0].url),
            query: "aa"
        )
        let afterBookmarkPick = SearchRanker.rank(candidates, query: "aa", usage: usage, rememberUsage: true, limit: 50)
        XCTAssertEqual(afterBookmarkPick.map(\.title), ["Artificial Analysis | aa", "Adobe Acrobat"])

        // Reloading UsageStore preserves latched history; clear() wipes it.
        let reloaded = UsageStore(defaults: defaults, now: { now })
        XCTAssertGreaterThan(reloaded.queryWeight(for: UsageStore.bookmarkKey(for: bookmarks[0].url), query: "aa"), 0)
        reloaded.clear()
        XCTAssertEqual(reloaded.queryWeight(for: UsageStore.bookmarkKey(for: bookmarks[0].url), query: "aa"), 0)
        XCTAssertEqual(reloaded.bonus(for: apps[0].url), 0)
    }

    func testGlobalFrecencyCanPromoteFrequentlyUsedAppWithinSameTier() throws {
        let suiteName = "ApplicationSearchProviderTests.Frecency.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let usage = UsageStore(defaults: defaults, now: { Date(timeIntervalSince1970: 1_000_000) })
        let audioMIDI = AppItem(name: "Audio MIDI Setup", url: URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app"))
        let activityMonitor = AppItem(name: "Activity Monitor", url: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))

        for _ in 0..<5 {
            try usage.record(activityMonitor.url)
        }
        let results = ApplicationSearchProvider.results(
            items: [audioMIDI, activityMonitor],
            query: "am",
            usage: usage,
            enabled: true
        )
        XCTAssertEqual(results.first?.title, "Activity Monitor")
    }
}
