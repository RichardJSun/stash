#if canImport(AppKit)
import AppKit
import ShelfWindowing
import StashCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Intelligent Shelf Naming (M4): asks the on-device model for a short title once a shelf's items
/// settle. Only file names, types and folder names are sent, and nothing leaves the Mac.
@MainActor
final class IntelligentNamer {
    private var signatures: [UUID: String] = [:]
    private var pending: [UUID: Task<Void, Never>] = [:]
    /// Replaces the model in tests.
    var generator: (@Sendable (String) async -> String?)?

    static var isSupported: Bool {
        #if canImport(FoundationModels)
        return SystemLanguageModel.default.isAvailable
        #else
        return false
        #endif
    }

    func consider(_ window: ShelfWindowController, enabled: Bool) {
        let shelf = window.model.shelf
        let id = shelf.id
        guard enabled, ShelfNaming.shouldName(shelf) else {
            pending[id]?.cancel()
            if shelf.items.isEmpty { signatures[id] = nil; window.setGeneratedName(nil) }
            return
        }
        let signature = ShelfNaming.signature(of: shelf.items)
        guard signatures[id] != signature else { return }
        signatures[id] = signature
        pending[id]?.cancel()
        let prompt = ShelfNaming.prompt(for: shelf.items)
        let generate = generator ?? Self.generate
        pending[id] = Task { [weak window] in
            try? await Task.sleep(for: .seconds(1.2))  // let multi-file drops and promises land
            guard !Task.isCancelled else { return }
            let raw = await generate(prompt)
            guard !Task.isCancelled, let window, ShelfNaming.signature(of: window.model.shelf.items) == signature,
                  let name = raw.flatMap(ShelfNaming.sanitize) else { return }
            window.setGeneratedName(name)
        }
    }

    func forget(_ id: UUID) {
        pending[id]?.cancel()
        pending[id] = nil
        signatures[id] = nil
    }

    nonisolated static func generate(_ prompt: String) async -> String? {
        #if canImport(FoundationModels)
        guard SystemLanguageModel.default.isAvailable else { return nil }
        let session = LanguageModelSession(instructions: ShelfNaming.instructions)
        let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: 16)
        return try? await session.respond(to: prompt, options: options).content
        #else
        return nil
        #endif
    }
}
#endif
