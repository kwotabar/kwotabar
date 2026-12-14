import AppKit

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    if args.count >= 2, args[1] == "--render-previews" {
        PreviewRenderer.run(arguments: Array(args.dropFirst(2)))
        exit(0)
    }
    if args.count >= 4, args[1] == "--render-screenshots" {
        PreviewRenderer.screenshots(out: URL(fileURLWithPath: args[2], isDirectory: true),
                                    data: URL(fileURLWithPath: args[3], isDirectory: true))
        exit(0)
    }

    OldNameMigration.runIfNeeded()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
