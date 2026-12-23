import Foundation
import XCTest

final class AppBundleSigningTests: XCTestCase {
    func testBuildSignsCompleteBundleWithBundleIdentifier() throws {
        let directory = try makeFixture()
        let build = try run("/bin/bash", ["build.sh"], in: directory)
        XCTAssertEqual(build.status, 0, build.output)

        let bundle = directory.appendingPathComponent("Pennyworth.app").path
        let verification = try run("/usr/bin/codesign", ["--verify", "--strict", bundle], in: directory)
        XCTAssertEqual(verification.status, 0, verification.output)

        let signature = try run("/usr/bin/codesign", ["--display", "--verbose=4", bundle], in: directory)
        XCTAssertEqual(signature.status, 0, signature.output)
        XCTAssertTrue(signature.output.contains("\nIdentifier=com.clearmann.pennyworth\n"), signature.output)
        XCTAssertTrue(signature.output.contains("Signature=adhoc"), signature.output)
    }

    func testInvalidExplicitIdentityFailsWithoutAdHocFallback() throws {
        let directory = try makeFixture()
        let build = try run(
            "/bin/bash", ["build.sh"], in: directory,
            environment: ["CODE_SIGN_IDENTITY": "Pennyworth Missing Identity \(UUID().uuidString)"]
        )
        XCTAssertNotEqual(build.status, 0, build.output)
        XCTAssertFalse(build.output.contains("Done"), build.output)
    }

    func testCustomOutputLeavesDefaultBundleUntouched() throws {
        let directory = try makeFixture()
        let existing = directory.appendingPathComponent("Pennyworth.app")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        let marker = existing.appendingPathComponent("keep.txt")
        try Data("keep existing app".utf8).write(to: marker)

        let output = ".build/signing output/Pennyworth.app"
        let build = try run("/bin/bash", ["build.sh"], in: directory, environment: ["APP_BUNDLE": output])
        XCTAssertEqual(build.status, 0, build.output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        let verification = try run(
            "/usr/bin/codesign", ["--verify", "--strict", directory.appendingPathComponent(output).path], in: directory
        )
        XCTAssertEqual(verification.status, 0, verification.output)
    }

    func testRefusesNonAppAndUnrelatedExistingOutputDirectories() throws {
        for output in [".build", "Unrelated.app"] {
            let directory = try makeFixture()
            let existing = directory.appendingPathComponent(output)
            try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
            let marker = existing.appendingPathComponent("keep.txt")
            try Data("keep existing files".utf8).write(to: marker)

            let build = try run("/bin/bash", ["build.sh"], in: directory, environment: ["APP_BUNDLE": output])
            XCTAssertNotEqual(build.status, 0, build.output)
            XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        }
    }

    func testRefusesSymlinkOutput() throws {
        let directory = try makeFixture()
        let initial = try run("/bin/bash", ["build.sh"], in: directory)
        XCTAssertEqual(initial.status, 0, initial.output)
        let link = directory.appendingPathComponent(".build/linked.app")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: directory.appendingPathComponent("Pennyworth.app")
        )

        let build = try run("/bin/bash", ["build.sh"], in: directory, environment: ["APP_BUNDLE": link.path])
        XCTAssertNotEqual(build.status, 0, build.output)
        XCTAssertEqual(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink, true)
    }

    func testExplicitAdHocIdentitySupportsRebuildingAbsoluteOutput() throws {
        let directory = try makeFixture()
        let bundle = directory.appendingPathComponent(".build/absolute output/Pennyworth.app").path
        for _ in 0..<2 {
            let build = try run(
                "/bin/bash", ["build.sh"], in: directory,
                environment: ["APP_BUNDLE": bundle, "CODE_SIGN_IDENTITY": "-"]
            )
            XCTAssertEqual(build.status, 0, build.output)
        }
        let verification = try run("/usr/bin/codesign", ["--verify", "--strict", bundle], in: directory)
        XCTAssertEqual(verification.status, 0, verification.output)
    }

    func testVersionAndUniversalArchsOverrideBundledInfoPlistOnly() throws {
        let directory = try makeFixture()
        let universalRelease = directory.appendingPathComponent(".build/apple/Products/Release")
        let universalResources = universalRelease.appendingPathComponent("Pennyworth_Pennyworth.bundle")
        try FileManager.default.createDirectory(at: universalResources, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            atPath: "/usr/bin/true",
            toPath: universalRelease.appendingPathComponent("Pennyworth").path
        )
        try Data("universal resource\n".utf8).write(
            to: universalResources.appendingPathComponent("fixture.txt")
        )

        let argsLog = directory.appendingPathComponent("swift-args.log")
        let fakeSwift = """
        #!/bin/sh
        printf '%s\\n' "$*" >> "\(argsLog.path)"
        for arg in "$@"; do
            if [ "$arg" = "--show-bin-path" ]; then
                printf '%s\\n' "\(universalRelease.path)"
                exit 0
            fi
        done
        exit 0
        """
        let swiftPath = directory.appendingPathComponent("bin/swift")
        try Data(fakeSwift.utf8).write(to: swiftPath)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swiftPath.path)

        let build = try run(
            "/bin/bash", ["build.sh"], in: directory,
            environment: [
                "ARCHS": "arm64 x86_64",
                "APP_VERSION": "1.2.3",
                "APP_BUILD": "42",
            ]
        )
        XCTAssertEqual(build.status, 0, build.output)

        let recordedArgs = try String(contentsOf: argsLog, encoding: .utf8)
        XCTAssertTrue(recordedArgs.contains("build -c release --arch arm64 --arch x86_64"), recordedArgs)

        let bundledPlist = directory.appendingPathComponent("Pennyworth.app/Contents/Info.plist").path
        let bundledVersion = try run(
            "/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleShortVersionString", bundledPlist], in: directory
        )
        XCTAssertEqual(bundledVersion.output.trimmingCharacters(in: .whitespacesAndNewlines), "1.2.3")
        let bundledBuild = try run(
            "/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleVersion", bundledPlist], in: directory
        )
        XCTAssertEqual(bundledBuild.output.trimmingCharacters(in: .whitespacesAndNewlines), "42")

        let sourcePlist = directory.appendingPathComponent("Info.plist").path
        let sourceVersion = try run(
            "/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleShortVersionString", sourcePlist], in: directory
        )
        XCTAssertEqual(sourceVersion.output.trimmingCharacters(in: .whitespacesAndNewlines), "0.1.0")
    }

    func testLocalBuildAutoResolvesVersionAndBuildFromGitTagsWithoutMutatingSourcePlist() throws {
        let directory = try makeFixture()
        XCTAssertEqual(try run("/usr/bin/git", ["init"], in: directory).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["config", "user.email", "test@example.com"], in: directory).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["config", "user.name", "Test"], in: directory).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["add", "Info.plist", "build.sh"], in: directory).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["commit", "-m", "initial"], in: directory).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["tag", "v0.3.0"], in: directory).status, 0)

        let bundledPlist = directory.appendingPathComponent("Pennyworth.app/Contents/Info.plist").path
        let sourcePlist = directory.appendingPathComponent("Info.plist").path

        // Exact tag build uses stripped tag version and commit count automatically.
        let taggedBuild = try run("/bin/bash", ["build.sh"], in: directory)
        XCTAssertEqual(taggedBuild.status, 0, taggedBuild.output)
        XCTAssertEqual(
            try run("/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleShortVersionString", bundledPlist], in: directory)
                .output.trimmingCharacters(in: .whitespacesAndNewlines),
            "0.3.0"
        )
        XCTAssertEqual(
            try run("/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleVersion", bundledPlist], in: directory)
                .output.trimmingCharacters(in: .whitespacesAndNewlines),
            "1"
        )

        // Commit ahead of tag resolves to git-describe string and incremented commit count.
        try Data("change\n".utf8).write(to: directory.appendingPathComponent("note.txt"))
        XCTAssertEqual(try run("/usr/bin/git", ["add", "note.txt"], in: directory).status, 0)
        XCTAssertEqual(try run("/usr/bin/git", ["commit", "-m", "post-tag"], in: directory).status, 0)

        let devBuild = try run("/bin/bash", ["build.sh"], in: directory)
        XCTAssertEqual(devBuild.status, 0, devBuild.output)
        let devVersion = try run(
            "/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleShortVersionString", bundledPlist], in: directory
        ).output.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(devVersion.hasPrefix("0.3.0-1-g"), devVersion)
        XCTAssertEqual(
            try run("/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleVersion", bundledPlist], in: directory)
                .output.trimmingCharacters(in: .whitespacesAndNewlines),
            "2"
        )

        // Explicit env vars override git metadata.
        let overrideBuild = try run(
            "/bin/bash", ["build.sh"], in: directory,
            environment: ["APP_VERSION": "9.9.9", "APP_BUILD": "99"]
        )
        XCTAssertEqual(overrideBuild.status, 0, overrideBuild.output)
        XCTAssertEqual(
            try run("/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleShortVersionString", bundledPlist], in: directory)
                .output.trimmingCharacters(in: .whitespacesAndNewlines),
            "9.9.9"
        )
        XCTAssertEqual(
            try run("/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleVersion", bundledPlist], in: directory)
                .output.trimmingCharacters(in: .whitespacesAndNewlines),
            "99"
        )

        // Source Info.plist remains untouched throughout.
        XCTAssertEqual(
            try run("/usr/libexec/PlistBuddy", ["-c", "Print :CFBundleShortVersionString", sourcePlist], in: directory)
                .output.trimmingCharacters(in: .whitespacesAndNewlines),
            "0.1.0"
        )
    }

    private func makeFixture() throws -> URL {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("PennyworthSigningTests-\(UUID().uuidString)")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try manager.removeItem(at: directory) }

        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["build.sh", "Info.plist"] {
            try manager.copyItem(at: repository.appendingPathComponent(name), to: directory.appendingPathComponent(name))
        }
        let release = directory.appendingPathComponent(".build/release")
        let resources = release.appendingPathComponent("Pennyworth_Pennyworth.bundle")
        try manager.createDirectory(at: resources, withIntermediateDirectories: true)
        try manager.copyItem(atPath: "/usr/bin/true", toPath: release.appendingPathComponent("Pennyworth").path)
        try Data("fixture resource\n".utf8).write(to: resources.appendingPathComponent("fixture.txt"))

        let bin = directory.appendingPathComponent("bin")
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        let swift = bin.appendingPathComponent("swift")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: swift)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swift.path)
        return directory
    }

    private func run(
        _ executable: String,
        _ arguments: [String],
        in directory: URL,
        environment: [String: String] = [:]
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = ProcessInfo.processInfo.environment
            .filter { !["APP_BUNDLE", "CODE_SIGN_IDENTITY", "ARCHS", "APP_VERSION", "APP_BUILD"].contains($0.key) }
            .merging(["PATH": "\(directory.path)/bin:/usr/bin:/bin:/usr/sbin:/sbin"]) { _, new in new }
            .merging(environment) { _, new in new }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}
