#if canImport(AppKit)
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let app = AppController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        app.start()
        if ProcessInfo.processInfo.environment["STASH_SMOKE_SHOW_SHELF"] == "1" {
            app.newShelf()  // CI smoke test: prove a panel can be shown
        }
        let args = CommandLine.arguments
        let automated = args.contains("--self-test") || ProcessInfo.processInfo.environment["STASH_SMOKE_SHOW_SHELF"] != nil
        let upgraded = app.onboarding.noteVersion()
        if !automated {
            if app.onboarding.shouldShowOnLaunch { app.onboarding.show() } else if upgraded { app.onboarding.showWhatsNew() }
        }
        if args.contains("--self-test") {
            let capture = args.firstIndex(of: "--capture-dir").map { URL(fileURLWithPath: args[$0 + 1]) }
            Task { @MainActor in
                let test = SelfTest(app: app, captureDir: capture)
                test.inputDriver = args.contains("--input-driver")
                test.appearanceOnly = args.contains("--appearance-only")
                let failures = await test.run()
                exit(failures)
            }
        }
    }

    /// `open -a Stash -- file1 file2` and files dropped on the app icon (N6).
    func application(_ application: NSApplication, open urls: [URL]) {
        app.openURLs(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if app.shelves.openShelfCount == 0 { app.settingsWindow.show() }
        return false
    }
}
#endif
