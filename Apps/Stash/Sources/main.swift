#if canImport(AppKit)
import AppKit

// Line-buffer stdout so CI logs keep every line even if the app crashes.
setvbuf(stdout, nil, _IOLBF, 0)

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
