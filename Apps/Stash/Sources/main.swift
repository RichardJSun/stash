#if canImport(AppKit)
import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)  // menu bar app, no Dock icon
    withExtendedLifetime(delegate) { app.run() }
}
#else
print("Stash is a macOS app; on Linux only its pure modules build and test.")
#endif
