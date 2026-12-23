import AppKit

if AppVersion.shouldPrintVersionAndExit(arguments: CommandLine.arguments) {
    print(AppVersion.current.cliDescription)
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { application.run() }
}
