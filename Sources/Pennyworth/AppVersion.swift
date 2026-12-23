import Foundation

/// Centralized application version metadata and presentation formatting.
struct AppVersion: Equatable, Sendable {
    static let bundleIdentifier = "com.clearmann.pennyworth"
    static let repositoryURL = URL(string: "https://github.com/clearmann/pennyworth")!
    static let releasesURL = URL(string: "https://github.com/clearmann/pennyworth/releases")!
    static let issuesURL = URL(string: "https://github.com/clearmann/pennyworth/issues")!

    let appName: String
    let shortVersion: String?

    init(appName: String = "Pennyworth", shortVersion: String?) {
        let trimmedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appName = trimmedName.isEmpty ? "Pennyworth" : trimmedName
        self.shortVersion = Self.normalized(shortVersion)
    }

    init(infoDictionary: [String: Any]?) {
        let name = (infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (infoDictionary?["CFBundleName"] as? String)
            ?? "Pennyworth"
        self.init(
            appName: name,
            shortVersion: infoDictionary?["CFBundleShortVersionString"] as? String
        )
    }

    static func from(bundle: Bundle) -> AppVersion {
        guard bundle.bundleIdentifier == bundleIdentifier else {
            return AppVersion(shortVersion: nil)
        }
        return AppVersion(infoDictionary: bundle.infoDictionary)
    }

    static var current: AppVersion {
        from(bundle: .main)
    }

    static func shouldPrintVersionAndExit(arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0 == "--version" || $0 == "-v" }
    }

    /// Compact version label, e.g. `v0.3.0` or localized development label.
    var displayVersion: String {
        guard let shortVersion else { return L10n.tr("version.development") }
        return Self.prefixedVersion(shortVersion)
    }

    /// Status bar tooltip and copyable version label, e.g. `Pennyworth v0.3.0`.
    var statusToolTip: String {
        "\(appName) \(displayVersion)"
    }

    /// Status bar menu item title, e.g. `About Pennyworth (v0.3.0)`.
    var aboutMenuTitle: String {
        L10n.format("menu.about_version", displayVersion)
    }

    /// Language-independent CLI output for `--version` / `-v`.
    var cliDescription: String {
        guard let shortVersion else { return "\(appName) dev" }
        return "\(appName) \(Self.unprefixedVersion(shortVersion))"
    }

    private static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func prefixedVersion(_ raw: String) -> String {
        "v" + unprefixedVersion(raw)
    }

    private static func unprefixedVersion(_ raw: String) -> String {
        guard raw.count >= 2,
              let first = raw.first,
              (first == "v" || first == "V"),
              raw[raw.index(after: raw.startIndex)].isNumber else {
            return raw
        }
        return String(raw.dropFirst())
    }
}
