#if canImport(AppKit)
import AppKit
import Preferences
import ShelfWindowing
import StashCore

/// Runs Custom Scripts (G14): shell scripts get the item paths as arguments; Automator workflows
/// get them as input. Output and errors go to per-script logs, cleared on each run.
public enum ScriptRunner {
    public struct Result: Sendable {
        public var status: Int32
        public var output: String
        public var error: String
        public var succeeded: Bool { status == 0 }
    }

    /// `~/Library/Application Scripts/io.github.richardjsun.stash`: the conventional home for scripts.
    public static var scriptsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Scripts/io.github.richardjsun.stash", directoryHint: .isDirectory)
    }

    public static func logURLs(for script: CustomScript) -> (output: URL, error: URL) {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Stash/Scripts", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = script.id.uuidString
        return (dir.appending(path: "\(safe).out.log"), dir.appending(path: "\(safe).err.log"))
    }

    public static func run(_ script: CustomScript, paths: [String]) async -> Result {
        await Task.detached(priority: .userInitiated) { runSync(script, paths: paths) }.value
    }

    static func runSync(_ script: CustomScript, paths: [String]) -> Result {
        let process = Process()
        switch script.kind {
        case .automator:
            process.executableURL = URL(fileURLWithPath: "/usr/bin/automator")
            process.arguments = paths.flatMap { ["-i", $0] } + [script.path]
        case .shell:
            if FileManager.default.isExecutableFile(atPath: script.path) {
                process.executableURL = URL(fileURLWithPath: script.path)
                process.arguments = paths
            } else {
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = [script.path] + paths
            }
        }
        process.currentDirectoryURL = paths.first.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do {
            try process.run()
        } catch {
            return Result(status: -1, output: "", error: error.localizedDescription)
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let result = Result(status: process.terminationStatus,
                            output: String(decoding: outData, as: UTF8.self),
                            error: String(decoding: errData, as: UTF8.self))
        // The output log is only written on success, the error log only on failure (KB: Script logs).
        let logs = logURLs(for: script)
        try? (result.succeeded ? result.output : "").write(to: logs.output, atomically: true, encoding: .utf8)
        try? (result.succeeded ? "" : result.error).write(to: logs.error, atomically: true, encoding: .utf8)
        return result
    }

    @MainActor
    public static func run(_ script: CustomScript, on shelf: ShelfWindowController, items: [ShelfItem]) {
        let paths = items.map(\.url.path)
        shelf.beginProgress("Running “\(script.name)”…")
        Task { @MainActor [weak shelf] in
            let result = await run(script, paths: paths)
            guard let shelf else { return }
            shelf.endProgress()
            if result.succeeded {
                if script.output == .copyToClipboard {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.output.trimmingCharacters(in: .whitespacesAndNewlines), forType: .string)
                    shelf.model.flash("“\(script.name)” finished, output copied")
                } else {
                    shelf.model.flash("“\(script.name)” finished")
                }
                if script.closeShelfOnSuccess { shelf.closeShelf() }
            } else {
                let firstLine = result.error.split(whereSeparator: \.isNewline).first.map(String.init) ?? "exit \(result.status)"
                shelf.model.flash("“\(script.name)” failed: \(firstLine)")
            }
        }
    }
}
#endif
