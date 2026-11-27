#if canImport(AppKit)
import ActionsCore
import AppKit
import ShelfUI
import ShelfWindowing
import StashCore
import SwiftUI

/// ⌘K Command Bar (G11, 4.7): type to filter every action available for the shelf, recent
/// actions first, ↑/↓ to choose, Return to run, Esc to dismiss.
@MainActor
public enum CommandBar {
    private static var panel: NSPanel?

    public struct Entry: Identifiable {
        public let id: String
        public let title: String
        public let symbol: String
        public let run: @MainActor () -> Void
    }

    public static func entries(for shelf: ShelfWindowController, runner: ActionRunner) -> [Entry] {
        let items = runner.targetItems(of: shelf)
        var entries = runner.available(for: items).filter { ![.shareMore, .shelfSettings].contains($0) }.map { id in
            Entry(id: id.rawValue, title: id == .pinShelf && shelf.model.shelf.isPinned ? localized("Unpin Shelf") : id.localizedTitle,
                  symbol: id.symbol) { [weak shelf] in if let shelf { runner.run(id, on: shelf, items: items) } }
        }
        entries.append(Entry(id: ActionID.shelfSettings.rawValue, title: "Shelf Settings…", symbol: "slider.horizontal.3") { [weak shelf] in
            if let shelf { runner.run(.shelfSettings, on: shelf) }
        })
        for extra in runner.extraActions?(items) ?? [] {
            entries.append(Entry(id: extra.id, title: extra.title, symbol: extra.symbol) { [weak shelf] in
                if let shelf { extra.run(shelf, items) }
            })
        }
        return entries
    }

    public static func show(for shelf: ShelfWindowController, runner: ActionRunner) {
        dismiss()
        let entries = entries(for: shelf, runner: runner)
        let size = NSSize(width: 340, height: 300)
        var frame = NSRect(x: shelf.panel.frame.midX - size.width / 2, y: shelf.panel.frame.maxY - size.height, width: size.width, height: size.height)
        if let visible = shelf.panel.screen?.visibleFrame { frame = ShelfGeometry.clamp(frame, to: visible) }
        let panel = KeyPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
        glass.cornerRadius = 20
        glass.contentView = NSHostingView(rootView: CommandBarView(entries: entries, recent: runner.settingsStore.settings.recentActions.ids) {
            dismiss()
        })
        panel.contentView = glass
        panel.onResign = { dismiss() }
        Self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    public static func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }

    public static var isVisible: Bool { panel != nil }
}

final class KeyPanel: NSPanel {
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

struct CommandBarView: View {
    let entries: [CommandBar.Entry]
    let recent: [String]
    let close: () -> Void
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var ranked: [CommandBar.Entry] {
        let order = CommandSearch.rank(entries.map { (id: $0.id, title: $0.title) }, query: query, recent: recent)
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { byID[$0] }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "command").foregroundStyle(.secondary)
                TextField("Search actions", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit(runSelected)
                    .onKeyPress(.downArrow) { selected = min(selected + 1, max(ranked.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                    .onChange(of: query) { selected = 0 }
            }
            .padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        if query.isEmpty, !recent.isEmpty {
                            Text("Recent").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                        }
                        ForEach(Array(ranked.enumerated()), id: \.element.id) { index, entry in
                            HStack {
                                Image(systemName: entry.symbol).frame(width: 20)
                                Text(entry.title)
                                Spacer()
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(index == selected ? Color.accentColor.opacity(0.85) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(index == selected ? .white : .primary)
                            .contentShape(Rectangle())
                            .onTapGesture { selected = index; runSelected() }
                            .id(index)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: selected) { proxy.scrollTo(selected) }
            }
        }
        .onAppear { focused = true }
    }

    private func runSelected() {
        let list = ranked
        guard list.indices.contains(selected) else { return }
        let entry = list[selected]
        close()
        entry.run()
    }
}
#endif
