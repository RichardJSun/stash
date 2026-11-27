#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers

/// "Add to Stash" in the system Share menu (N1). The extension is sandboxed, so it hands items to the
/// app through stash:// URLs: file paths for files, the text itself for text, the address for links.
final class ShareViewController: NSViewController {
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        Task { await handOff() }
    }

    @MainActor
    private func handOff() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        var files: [String] = []
        var commands: [URL] = []
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                let item = await load(provider, type: .fileURL)
                if let url = (item as? URL) ?? (item as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) {
                    files.append(url.path)
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier), let url = await load(provider, type: .url) as? URL {
                commands.append(Self.command("add-link", [URLQueryItem(name: "url", value: url.absoluteString)]))
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), let text = await load(provider, type: .plainText) as? String {
                commands.append(Self.command("add-text", [URLQueryItem(name: "text", value: text)]))
            }
        }
        if !files.isEmpty { commands.insert(Self.command("add", files.map { URLQueryItem(name: "file", value: $0) }), at: 0) }
        for command in commands { NSWorkspace.shared.open(command) }
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func load(_ provider: NSItemProvider, type: UTType) async -> NSSecureCoding? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                nonisolated(unsafe) let item = item
                continuation.resume(returning: item)
            }
        }
    }

    static func command(_ host: String, _ query: [URLQueryItem]) -> URL {
        var c = URLComponents()
        c.scheme = "stash"
        c.host = host
        c.queryItems = query
        return c.url!
    }
}
#endif
