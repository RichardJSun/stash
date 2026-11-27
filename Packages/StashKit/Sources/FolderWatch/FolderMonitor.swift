#if canImport(CoreServices) && canImport(AppKit)
import AppKit
import CoreServices
import Foundation

/// Watches folders with FSEvents and reports new files that pass each folder's rules (K1–K4).
@MainActor
public final class FolderMonitor {
    /// Files detected for a folder, after the folder's delay, size-stability and rule checks.
    public var onFiles: ((WatchedFolder, [URL]) -> Void)?
    private var streams: [UUID: FSEventStreamRef] = [:]
    private var boxes: [UUID: Box] = [:]
    private var folders: [UUID: WatchedFolder] = [:]
    private var pending: [UUID: Set<URL>] = [:]
    private var flushTasks: [UUID: Task<Void, Never>] = [:]
    /// Files already reported, so renames and re-saves don't trigger twice.
    private var reported: Set<String> = []

    final class Box {
        weak var monitor: FolderMonitor?
        let id: UUID
        init(monitor: FolderMonitor, id: UUID) { self.monitor = monitor; self.id = id }
    }

    public init() {}

    /// Replaces the watched set. Folders keep watching across calls when unchanged.
    public func update(_ newFolders: [WatchedFolder]) {
        let wanted = Dictionary(uniqueKeysWithValues: newFolders.filter(\.enabled).map { ($0.id, $0) })
        for (id, old) in folders where wanted[id] == nil || wanted[id]?.path != old.path || wanted[id]?.includeSubfolders != old.includeSubfolders {
            stop(id)
        }
        for (id, folder) in wanted {
            folders[id] = folder
            if streams[id] == nil { start(folder) }
        }
    }

    public func stopAll() {
        for id in Array(streams.keys) { stop(id) }
    }

    public var watchedCount: Int { streams.count }

    private func start(_ folder: WatchedFolder) {
        let box = Box(monitor: self, id: folder.id)
        boxes[folder.id] = box
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let box = Unmanaged<FolderMonitor.Box>.fromOpaque(info).takeUnretainedValue()
            let array = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            var urls: [URL] = []
            for i in 0..<count {
                let f = flags[i]
                let relevant = f & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified) != 0
                if relevant, i < array.count { urls.append(URL(fileURLWithPath: array[i])) }
            }
            let id = box.id
            // The stream is scheduled on the main queue.
            MainActor.assumeIsolated { box.monitor?.received(urls, for: id) }
        }
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, [folder.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
        streams[folder.id] = stream
        folders[folder.id] = folder
    }

    private func stop(_ id: UUID) {
        if let stream = streams.removeValue(forKey: id) {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        boxes[id] = nil
        folders[id] = nil
        flushTasks.removeValue(forKey: id)?.cancel()
        pending[id] = nil
    }

    func received(_ urls: [URL], for id: UUID) {
        guard let folder = folders[id] else { return }
        let root = URL(fileURLWithPath: folder.path).standardizedFileURL.path
        let accepted = urls.filter { url in
            let parent = url.deletingLastPathComponent().standardizedFileURL.path
            guard folder.includeSubfolders || parent == root else { return false }
            return !FolderRules.isIgnorable(name: url.lastPathComponent) && FileManager.default.fileExists(atPath: url.path)
        }
        guard !accepted.isEmpty else { return }
        pending[id, default: []].formUnion(accepted)
        flushTasks[id]?.cancel()
        flushTasks[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0.2, folder.delaySeconds)))
            guard !Task.isCancelled else { return }
            await self?.flush(id)
        }
    }

    private func flush(_ id: UUID) async {
        guard let folder = folders[id], let urls = pending.removeValue(forKey: id) else { return }
        var ready: [URL] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where !reported.contains(url.path) {
            guard await Self.waitUntilStable(url) else { continue }
            let facts = await Self.facts(for: url, waitForScreenshotMetadata: folder.purpose == .screenshots)
            if folder.accepts(facts) {
                reported.insert(url.path)
                ready.append(url)
            }
        }
        if !ready.isEmpty { onFiles?(folder, ready) }
    }

    /// Waits until another app has finished writing (size unchanged for 0.4 s, up to 20 s).
    static func waitUntilStable(_ url: URL) async -> Bool {
        var last: Int64 = -1
        for _ in 0..<50 {
            guard let size = size(of: url) else { return false }
            if size == last, size > 0 || url.hasDirectoryPath { return true }
            last = size
            try? await Task.sleep(for: .milliseconds(400))
        }
        return true
    }

    static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// macOS sometimes adds the screenshot metadata a moment after saving (5.3.1): retry for ~3 s.
    static func facts(for url: URL, waitForScreenshotMetadata: Bool) async -> FileFacts {
        var isShot = isScreenshot(url)
        if waitForScreenshotMetadata, !isShot {
            for _ in 0..<12 where !isShot {
                try? await Task.sleep(for: .milliseconds(250))
                isShot = isScreenshot(url)
            }
        }
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        return FileFacts(name: url.lastPathComponent, size: size(of: url) ?? 0, isDirectory: isDir, isScreenshot: isShot)
    }

    public static func isScreenshot(_ url: URL) -> Bool {
        if getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 { return true }
        if let item = MDItemCreate(kCFAllocatorDefault, url.path as CFString),
           let value = MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) as? Bool { return value }
        return false
    }

    /// Where macOS saves screenshots (Screenshot app → Options → Save to), Desktop by default.
    public static var systemScreenshotFolder: URL {
        if let path = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
}

/// Built-in screenshots (K5) through the system `screencapture` tool, so window and area capture use
/// the familiar macOS controls (Esc cancels). Needs Screen & System Audio Recording permission.
public enum ScreenshotCapture {
    /// The capture tool (Apple's `screencapture`; replaceable so tests can run without Screen Recording access).
    nonisolated(unsafe) public static var toolURL = URL(fileURLWithPath: "/usr/sbin/screencapture")

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appending(path: "Stash Screenshots", directoryHint: .isDirectory)
    }

    /// Captures and returns the saved file, or nil if the user cancelled.
    public static func capture(_ mode: ScreenshotSettings.Mode, settings: ScreenshotSettings) async throws -> URL? {
        let folder = settings.saveFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: ScreenshotSettings.fileName(at: Date(), format: settings.format))
        let display = await MainActor.run { displayIndexUnderPointer() }
        let args = settings.arguments(for: mode, display: display, path: url.path)
        let tool = toolURL
        let status: Int32 = try await Task.detached {
            let process = Process()
            process.executableURL = tool
            process.arguments = args
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }.value
        guard status == 0, FileManager.default.fileExists(atPath: url.path) else { return nil }
        if settings.copyToClipboard {
            await MainActor.run {
                NSPasteboard.general.clearContents()
                if let image = NSImage(contentsOf: url) { NSPasteboard.general.writeObjects([image]) }
            }
        }
        return url
    }

    /// `screencapture -D` numbers displays from 1 in NSScreen order.
    @MainActor
    static func displayIndexUnderPointer() -> Int? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.firstIndex { $0.frame.contains(point) }.map { $0 + 1 }
    }

    public static var hasScreenRecordingAccess: Bool { CGPreflightScreenCaptureAccess() }
    @discardableResult public static func requestScreenRecordingAccess() -> Bool { CGRequestScreenCaptureAccess() }
}
#endif
