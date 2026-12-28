import AppKit

let arguments = CommandLine.arguments

if let flag = arguments.firstIndex(of: "--selftest") {
    // Exercise every petal against generated fixtures, then exit.
    // `--part N`, after the folder, runs one share of it. See tools/selftest.sh.
    let part = arguments.firstIndex(of: "--part")
        .flatMap { $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil }
    let path = arguments.count > flag + 1 && !arguments[flag + 1].hasPrefix("--")
        ? arguments[flag + 1]
        : NSTemporaryDirectory() + "myosotis-selftest"
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        let code = await SelfTest.run(in: URL(fileURLWithPath: path), part: part)
        exit(code)
    }
    app.run()
} else {
    // Top-level code is nonisolated, and AppController is main-actor isolated.
    // This runs before the run loop starts, on the main thread, so the
    // assumption is the truth rather than a hope.
    let controller = MainActor.assumeIsolated { AppController() }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = controller
    app.run()
}
