@testable import Pennyworth
import XCTest

final class FuzzyMatcherTests: XCTestCase {
    private let safari = AppItem(name: "Safari", url: URL(fileURLWithPath: "/Applications/Safari.app"))
    private let activityMonitor = AppItem(
        name: "Activity Monitor",
        url: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
    )
    private let adobeAcrobat = AppItem(
        name: "Adobe Acrobat",
        url: URL(fileURLWithPath: "/Applications/Adobe Acrobat DC/Adobe Acrobat.app")
    )
    private let visualStudioCode = AppItem(
        name: "Visual Studio Code",
        url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
    )

    // MARK: - Basic matching

    func testExactNameMatches() {
        XCTAssertEqual(FuzzyMatcher.score(item: safari, query: "Safari"), 5000)
    }

    func testMatchIsCaseInsensitive() {
        XCTAssertEqual(FuzzyMatcher.score(item: safari, query: "safari"), 5000)
        XCTAssertEqual(FuzzyMatcher.score(item: safari, query: "SAFARI"), 5000)
    }

    func testNonMatchingQueryReturnsNil() {
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: "xyzzy"))
    }

    // MARK: - Strict Alfred word-boundary rules

    func testRejectsMidWordSubstringsAndScatteredSubsequences() {
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: "sfr"))
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: "a"))
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: "aa"))
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: "fsr"))
        XCTAssertNil(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome Canary", url: URL(fileURLWithPath: "/a.app")),
                query: "aa"
            )
        )
        XCTAssertNil(
            FuzzyMatcher.score(
                item: AppItem(name: "Antigravity", url: URL(fileURLWithPath: "/a.app")),
                query: "aa"
            )
        )
        XCTAssertNil(
            FuzzyMatcher.score(
                item: AppItem(name: "Xmonitor", url: URL(fileURLWithPath: "/a.app")),
                query: "mon"
            )
        )
        XCTAssertNil(
            FuzzyMatcher.score(
                item: AppItem(name: "IIFAA-专注可信认证", url: URL(fileURLWithPath: "/a.app")),
                query: "aa"
            )
        )
    }

    func testWordBoundaryFuzzyMatchesInitialsCamelCaseAndBoundarySegments() throws {
        XCTAssertNotNil(FuzzyMatcher.score(item: adobeAcrobat, query: "aa"))
        XCTAssertNotNil(FuzzyMatcher.score(item: activityMonitor, query: "am"))
        XCTAssertNotNil(FuzzyMatcher.score(item: activityMonitor, query: "actmon"))
        XCTAssertNotNil(FuzzyMatcher.score(item: visualStudioCode, query: "vsc"))
        XCTAssertNotNil(FuzzyMatcher.score(item: visualStudioCode, query: "vscode"))
        XCTAssertNotNil(
            FuzzyMatcher.score(
                item: AppItem(name: "KeepingYouAwake", url: URL(fileURLWithPath: "/a.app")),
                query: "kya"
            )
        )
        XCTAssertNotNil(
            FuzzyMatcher.score(
                item: AppItem(name: "XMLParser", url: URL(fileURLWithPath: "/a.app")),
                query: "xp"
            )
        )
        XCTAssertNotNil(
            FuzzyMatcher.score(
                item: AppItem(name: "XMLParser", url: URL(fileURLWithPath: "/a.app")),
                query: "parser"
            )
        )
        XCTAssertNotNil(
            FuzzyMatcher.score(
                item: AppItem(name: "iTerm2", url: URL(fileURLWithPath: "/a.app")),
                query: "it2"
            )
        )

        let tight = try XCTUnwrap(FuzzyMatcher.score(item: activityMonitor, query: "am"))
        let wide = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Another Redis Desktop Manager", url: URL(fileURLWithPath: "/b.app")),
                query: "am"
            )
        )
        XCTAssertGreaterThan(tight, wide)
    }

    func testFindsLaterWordStartEvenWhenEarlierMidWordSubstringExists() throws {
        let score = try XCTUnwrap(
            FuzzyMatcher.score(text: "xaa aa", query: "aa", mode: .wordStart)
        )
        XCTAssertGreaterThanOrEqual(score, 3500)
    }

    func testWordStartModeRejectsCrossWordInitialsForBookmarks() throws {
        XCTAssertNil(
            FuzzyMatcher.score(
                text: "Apple 操作系统中可用的根证书 - 官方 Apple 支持",
                query: "aa",
                mode: .wordStart
            )
        )
        XCTAssertNil(
            FuzzyMatcher.score(
                text: "AYITOJ - AYIT Online Judge",
                query: "aa",
                mode: .wordStart
            )
        )
        let exactWord = try XCTUnwrap(
            FuzzyMatcher.score(
                text: "Artificial Analysis | aa",
                query: "aa",
                mode: .wordStart
            )
        )
        XCTAssertGreaterThanOrEqual(exactWord, 3500)
        XCTAssertLessThan(exactWord, 4000)
    }

    func testMultiWordQueriesMatchInOrderAndOutOfOrder() throws {
        let inOrder = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome Canary", url: URL(fileURLWithPath: "/a.app")),
                query: "google can"
            )
        )
        let outOfOrder = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome Canary", url: URL(fileURLWithPath: "/a.app")),
                query: "can google"
            )
        )
        XCTAssertGreaterThan(inOrder, outOfOrder)
        XCTAssertNotNil(FuzzyMatcher.score(text: "Artificial Analysis | aa", query: "art ana", mode: .wordStart))
        XCTAssertNil(FuzzyMatcher.score(text: "Artificial Analysis | aa", query: "art missing", mode: .wordStart))
    }

    func testCJKSubstringsAndScriptBoundariesMatchCleanly() throws {
        let monitor = AppItem(
            name: "活动监视器",
            url: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
            aliases: ["Activity Monitor"]
        )
        XCTAssertNotNil(FuzzyMatcher.score(item: monitor, query: "活动"))
        XCTAssertNotNil(FuzzyMatcher.score(item: monitor, query: "监视"))
        XCTAssertNotNil(FuzzyMatcher.score(item: monitor, query: "监视器"))
        XCTAssertNotNil(FuzzyMatcher.score(text: "WaytoAGI-通往AGI之路", query: "agi", mode: .wordStart))
        XCTAssertNotNil(FuzzyMatcher.score(text: "【图灵课堂】Go编程挺进大厂实战营", query: "go 实战", mode: .wordStart))
    }

    // MARK: - Tier ordering and compactness

    func testTierOrderingAndBands() throws {
        let exact = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "Mail", url: URL(fileURLWithPath: "/a.app")), query: "Mail"))
        let prefix = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "Mailbox", url: URL(fileURLWithPath: "/b.app")), query: "Mail"))
        let exactWord = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "Activity Monitor", url: URL(fileURLWithPath: "/c.app")), query: "Monitor"))
        let wordStart = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "Activity Monitor", url: URL(fileURLWithPath: "/d.app")), query: "Mon"))
        let wordBoundary = try XCTUnwrap(FuzzyMatcher.score(item: adobeAcrobat, query: "aa"))

        XCTAssertEqual(exact, 5000)
        XCTAssertGreaterThanOrEqual(prefix, 4000)
        XCTAssertLessThan(prefix, 4350)
        XCTAssertGreaterThanOrEqual(exactWord, 3500)
        XCTAssertLessThan(exactWord, 3850)
        XCTAssertGreaterThanOrEqual(wordStart, 3000)
        XCTAssertLessThan(wordStart, 3350)
        XCTAssertGreaterThanOrEqual(wordBoundary, 2500)
        XCTAssertLessThan(wordBoundary, 2850)

        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, exactWord)
        XCTAssertGreaterThan(exactWord, wordStart)
        XCTAssertGreaterThan(wordStart, wordBoundary)
    }

    func testShorterTargetRanksHigherWithinSameTier() throws {
        let shortPrefix = try XCTUnwrap(FuzzyMatcher.score(item: safari, query: "saf"))
        let longPrefix = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Safari Technology Preview", url: URL(fileURLWithPath: "/b.app")),
                query: "saf"
            )
        )
        XCTAssertGreaterThan(shortPrefix, longPrefix)

        let shortChrome = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome", url: URL(fileURLWithPath: "/a.app")),
                query: "gc"
            )
        )
        let longChrome = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome Canary", url: URL(fileURLWithPath: "/b.app")),
                query: "gc"
            )
        )
        XCTAssertGreaterThan(shortChrome, longChrome)

        let chromeExactWord = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome", url: URL(fileURLWithPath: "/a.app")),
                query: "chrome"
            )
        )
        let chromeBetaExactWord = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome Beta", url: URL(fileURLWithPath: "/b.app")),
                query: "chrome"
            )
        )
        let chromeCanaryExactWord = try XCTUnwrap(
            FuzzyMatcher.score(
                item: AppItem(name: "Google Chrome Canary", url: URL(fileURLWithPath: "/c.app")),
                query: "chrome"
            )
        )
        XCTAssertGreaterThan(chromeExactWord, chromeBetaExactWord)
        XCTAssertGreaterThan(chromeBetaExactWord, chromeCanaryExactWord)
    }

    func testGlobalFrecencyBudgetCannotCrossTiers() throws {
        // Tier gap must exceed UsageStore's max global item bonus (120).
        let prefix = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "Safari Technology Preview", url: URL(fileURLWithPath: "/a.app")), query: "saf"))
        let exactWord = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "My Saf", url: URL(fileURLWithPath: "/b.app")), query: "saf"))
        let wordStart = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "Activity Safari", url: URL(fileURLWithPath: "/c.app")), query: "saf"))
        let wordBoundary = try XCTUnwrap(FuzzyMatcher.score(item: AppItem(name: "Super App Finder", url: URL(fileURLWithPath: "/d.app")), query: "saf"))

        XCTAssertGreaterThan(prefix, exactWord + 120)
        XCTAssertGreaterThan(exactWord, wordStart + 120)
        XCTAssertGreaterThan(wordStart, wordBoundary + 120)
    }

    // MARK: - Aliases

    func testAliasMatchesWhenDisplayNameDoesNot() throws {
        let localized = AppItem(
            name: "活动监视器",
            url: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
            aliases: ["Activity Monitor"]
        )
        XCTAssertNotNil(FuzzyMatcher.score(item: localized, query: "activity"))
        XCTAssertNotNil(FuzzyMatcher.score(item: localized, query: "am"))
        XCTAssertNotNil(FuzzyMatcher.score(item: localized, query: "活动"))
    }

    func testAliasDuplicateOfNameIsIgnored() {
        let item = AppItem(name: "Safari", url: URL(fileURLWithPath: "/a.app"), aliases: ["safari", "  ", "Safari"])
        XCTAssertEqual(item.aliases, [])
    }

    func testAliasesAreDeduplicated() {
        let item = AppItem(name: "Name", url: URL(fileURLWithPath: "/a.app"), aliases: ["Raw", "raw", "Other"])
        XCTAssertEqual(item.aliases, ["Raw", "Other"])
    }

    // MARK: - Input hygiene

    func testEmptyAndWhitespaceQueriesReturnNil() {
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: ""))
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: "   "))
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: "\n\t"))
    }

    func testQueryLongerThanLimitReturnsNil() {
        let longQuery = String(repeating: "a", count: FuzzyMatcher.maxQueryLength + 1)
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: longQuery))
    }

    func testQueryAtLimitIsScored() {
        let query = String(repeating: "a", count: FuzzyMatcher.maxQueryLength)
        XCTAssertNil(FuzzyMatcher.score(item: safari, query: query))

        let matchingItem = AppItem(name: query, url: URL(fileURLWithPath: "/a.app"))
        XCTAssertEqual(FuzzyMatcher.score(item: matchingItem, query: query), 5000)
    }

    func testUnicodeQueriesAreHandledSafely() {
        let item = AppItem(name: "微信", url: URL(fileURLWithPath: "/Applications/WeChat.app"))
        XCTAssertNotNil(FuzzyMatcher.score(item: item, query: "微信"))
        XCTAssertNil(FuzzyMatcher.score(item: item, query: "微博"))

        let decomposed = "We\u{0301}Chat"
        let composedItem = AppItem(name: decomposed, url: URL(fileURLWithPath: "/a.app"))
        XCTAssertEqual(FuzzyMatcher.score(item: composedItem, query: "WéChat"), 5000)
    }

    func testEmojiAndCombiningMarksDoNotCrash() {
        let item = AppItem(name: "💬 Messages 👨‍👩‍👧", url: URL(fileURLWithPath: "/a.app"))
        XCTAssertNotNil(FuzzyMatcher.score(item: item, query: "mes"))
        XCTAssertNil(FuzzyMatcher.score(item: item, query: "msg"))
    }
}
