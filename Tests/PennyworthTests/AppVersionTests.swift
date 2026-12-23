@testable import Pennyworth
import AppKit
import XCTest

final class AppVersionTests: XCTestCase {
    func testInfoDictionaryParsingAndNormalization() {
        let info: [String: Any] = [
            "CFBundleDisplayName": "Pennyworth",
            "CFBundleName": "IgnoredName",
            "CFBundleShortVersionString": " v0.3.0 ",
            "CFBundleVersion": "42",
        ]
        let version = AppVersion(infoDictionary: info)
        XCTAssertEqual(version.appName, "Pennyworth")
        XCTAssertEqual(version.shortVersion, "v0.3.0")
        XCTAssertEqual(version.displayVersion, "v0.3.0")
        XCTAssertEqual(version.cliDescription, "Pennyworth 0.3.0")

        let blank = AppVersion(infoDictionary: [
            "CFBundleName": "   ",
            "CFBundleShortVersionString": "   ",
        ])
        XCTAssertEqual(blank.appName, "Pennyworth")
        XCTAssertNil(blank.shortVersion)
        XCTAssertEqual(blank.cliDescription, "Pennyworth dev")
    }

    func testCurrentIgnoresNonPennyworthHostBundle() {
        // Under `swift test`, Bundle.main is xctest rather than Pennyworth.app.
        XCTAssertNotEqual(Bundle.main.bundleIdentifier, AppVersion.bundleIdentifier)
        XCTAssertEqual(AppVersion.current, AppVersion(shortVersion: nil))
    }

    func testLocalizedPresentationForReleaseAndDevelopmentBuilds() {
        defer { AppLocalization.configure(language: .system) }

        let release = AppVersion(shortVersion: "0.3.0")
        let dev = AppVersion(shortVersion: nil)

        AppLocalization.configure(language: .simplifiedChinese)
        XCTAssertEqual(release.displayVersion, "v0.3.0")
        XCTAssertEqual(release.statusToolTip, "Pennyworth v0.3.0")
        XCTAssertEqual(release.aboutMenuTitle, "关于 Pennyworth（v0.3.0）")
        XCTAssertEqual(dev.displayVersion, "开发版")
        XCTAssertEqual(dev.statusToolTip, "Pennyworth 开发版")
        XCTAssertEqual(dev.aboutMenuTitle, "关于 Pennyworth（开发版）")

        AppLocalization.configure(language: .english)
        XCTAssertEqual(release.aboutMenuTitle, "About Pennyworth (v0.3.0)")
        XCTAssertEqual(dev.displayVersion, "Dev")
        XCTAssertEqual(dev.statusToolTip, "Pennyworth Dev")
        XCTAssertEqual(dev.aboutMenuTitle, "About Pennyworth (Dev)")
    }

    func testCLIArgumentDetection() {
        XCTAssertTrue(AppVersion.shouldPrintVersionAndExit(arguments: ["Pennyworth", "--version"]))
        XCTAssertTrue(AppVersion.shouldPrintVersionAndExit(arguments: ["Pennyworth", "-v"]))
        XCTAssertTrue(AppVersion.shouldPrintVersionAndExit(arguments: ["Pennyworth", "--show", "--version"]))
        XCTAssertFalse(AppVersion.shouldPrintVersionAndExit(arguments: ["Pennyworth", "--show"]))
        XCTAssertFalse(AppVersion.shouldPrintVersionAndExit(arguments: ["--version"]))
    }

    @MainActor func testSidebarAboutPageDisplaysVersionCopiesVersionAndOpensGitHubLinks() throws {
        _ = NSApplication.shared
        defer { AppLocalization.configure(language: .system) }
        AppLocalization.configure(language: .simplifiedChinese)

        let name = "AppVersionSettings.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)

        let version = AppVersion(shortVersion: "0.3.0")
        var copiedText: String?
        var openedURLs: [URL] = []
        var openShouldSucceed = true
        let controller = SettingsWindowController(
            store: store,
            usage: UsageStore(defaults: defaults),
            appVersion: version,
            copyToPasteboard: { copiedText = $0 },
            openURL: { url in
                openedURLs.append(url)
                return openShouldSucceed
            }
        ) { try store.save($0) }
        controller.window?.animationBehavior = .none
        controller.showWindow(nil)
        defer { controller.close() }

        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)
        window.setContentSize(SettingsStyle.windowMinSize)
        content.layoutSubtreeIfNeeded()

        let views = descendants(content)
        let aboutButton = try XCTUnwrap(views.compactMap { $0 as? SettingsSidebarItemView }.first {
            $0.accessibilityIdentifier() == "settings.sidebar.about"
        })
        XCTAssertEqual(aboutButton.title, "关于")

        // Ensure pinned About sidebar button sits below all grouped sidebar items without overlap at min height.
        let otherNavButtons = views.compactMap { $0 as? SettingsSidebarItemView }.filter { $0 !== aboutButton }
        XCTAssertFalse(otherNavButtons.isEmpty)
        let aboutFrame = aboutButton.convert(aboutButton.bounds, to: content)
        for button in otherNavButtons {
            let buttonFrame = button.convert(button.bounds, to: content)
            XCTAssertFalse(
                buttonFrame.intersects(aboutFrame),
                "Sidebar About button should not overlap navigation button \(button.title)"
            )
            XCTAssertGreaterThan(
                buttonFrame.minY,
                aboutFrame.maxY,
                "Sidebar About button should sit below \(button.title)"
            )
        }

        // Clicking About in the sidebar navigates to the dedicated About page.
        aboutButton.performClick(nil)
        XCTAssertEqual(controller.selectedPageTitle, "关于")
        XCTAssertEqual(aboutButton.state, .on)

        let heroBadge = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "settings.about.version_badge" })
        XCTAssertTrue(descendants(heroBadge).compactMap { ($0 as? NSTextField)?.stringValue }.contains("v0.3.0"))

        let allTexts = views.compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(allTexts.contains(AppVersion.repositoryURL.absoluteString))
        XCTAssertFalse(allTexts.contains { $0.contains("构建号") })

        // Copy version updates pasteboard closure and shows banner feedback.
        let copyButton = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "settings.about.copy_version"
        })
        copyButton.performClick(nil)
        XCTAssertEqual(copiedText, "Pennyworth v0.3.0")
        XCTAssertTrue(views.compactMap { ($0 as? NSTextField)?.stringValue }.contains("已复制版本号到剪贴板。"))

        // GitHub link buttons route to the expected repository, releases, and issues URLs.
        let repoButton = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "settings.about.open_github"
        })
        let releasesButton = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "settings.about.open_releases"
        })
        let issuesButton = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "settings.about.open_issues"
        })
        repoButton.performClick(nil)
        releasesButton.performClick(nil)
        issuesButton.performClick(nil)
        XCTAssertEqual(openedURLs, [AppVersion.repositoryURL, AppVersion.releasesURL, AppVersion.issuesURL])

        // Failure to open URL surfaces an error banner.
        openShouldSucceed = false
        repoButton.performClick(nil)
        XCTAssertTrue(views.compactMap { ($0 as? NSTextField)?.stringValue }.contains("无法打开此网址。"))
    }

    @MainActor private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
