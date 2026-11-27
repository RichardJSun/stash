#if canImport(AppKit)
import AppKit
import Preferences
import StashCore
import SwiftUI

/// Click, then press a key combination (Esc cancels) — the shortcut editor control (B, C, 4.15).
struct ShortcutRecorder: View {
    @Binding var binding: ShortcutBinding
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Type shortcut…" : binding.displayString) { recording ? stop() : start() }
            .frame(minWidth: 96)
            .buttonStyle(.bordered)
            .foregroundStyle(recording ? Color.accentColor : .primary)
            .onDisappear(perform: stop)
            .accessibilityLabel("Shortcut \(binding.displayString)")
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }  // Esc cancels
            let f = event.modifierFlags
            var m: KeyModifiers = []
            if f.contains(.command) { m.insert(.command) }
            if f.contains(.option) { m.insert(.option) }
            if f.contains(.control) { m.insert(.control) }
            if f.contains(.shift) { m.insert(.shift) }
            binding = ShortcutBinding(keyCode: UInt32(event.keyCode), modifiers: m, enabled: binding.enabled)
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// A section header with a coloured icon, like the sidebar.
struct SectionHeader: View {
    let section: SettingsSection
    let subtitle: LocalizedStringKey
    var body: some View {
        VStack(spacing: 6) {
            Text(LocalizedStringKey(section.title)).font(.title2.bold())
            Text(subtitle).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

/// Picks an application bundle (Ignored Applications, Open With custom actions).
enum AppPicker {
    @MainActor
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    static func chooseFolder(prompt: String = "Choose") -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}
#endif
