#if canImport(AppKit)
import AppKit
import AVFoundation
import PDFKit
import QuickLookThumbnailing

/// Asynchronously generated Quick Look thumbnails, cached per URL.
@MainActor
@Observable
public final class ThumbnailStore {
    private var images: [URL: NSImage] = [:]
    @ObservationIgnored private var inFlight: Set<URL> = []

    public init() {}

    /// Returns the cached thumbnail, or the file icon while the thumbnail is generated.
    public func image(for url: URL, size: CGFloat = 128) -> NSImage {
        if let image = images[url] { return image }
        request(url, size: size)
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func request(_ url: URL, size: CGFloat) {
        guard inFlight.insert(url).inserted else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: size, height: size), scale: scale, representationTypes: .thumbnail
        )
        // Quick Look calls back on a background queue: the closure must not be main-actor isolated,
        // or Swift 6's runtime isolation check traps.
        let deliver: @Sendable (QLThumbnailRepresentation?, (any Error)?) -> Void = { [weak self] representation, _ in
            guard let cgImage = representation?.cgImage else { return }
            let box = UncheckedImage(cgImage)
            Task { @MainActor in self?.images[url] = NSImage(cgImage: box.image, size: .zero) }
        }
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request, completion: deliver)
    }

    public func forget(_ url: URL) {
        images[url] = nil
        inFlight.remove(url)
    }
}

/// CGImage is immutable; this lets it cross from Quick Look's queue to the main actor.
private struct UncheckedImage: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// File size and kind-specific metadata for the detail view (image size, duration, PDF pages).
@MainActor
@Observable
public final class MetadataStore {
    private var sizes: [URL: Int64] = [:]
    private var details: [URL: String] = [:]
    @ObservationIgnored private var inFlight: Set<URL> = []

    public init() {}

    public func size(of url: URL) -> Int64? {
        if let size = sizes[url] { return size }
        let values = try? url.resourceValues(forKeys: [.totalFileSizeKey, .fileSizeKey, .isDirectoryKey])
        let size = Int64(values?.totalFileSize ?? values?.fileSize ?? 0)
        if values?.isDirectory != true { sizes[url] = size }
        return values?.isDirectory == true ? nil : size
    }

    /// "2.8 MB · 3 pages", "770 KB · 1254×1254", "Folder"...
    public func subtitle(for url: URL) -> String {
        var parts: [String] = []
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            parts.append("Folder")
        } else if let size = size(of: url) {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        if let detail = details[url] {
            parts.append(detail)
        } else {
            load(url)
        }
        return parts.joined(separator: " · ")
    }

    private func load(_ url: URL) {
        guard inFlight.insert(url).inserted else { return }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            if let document = PDFDocument(url: url) {
                details[url] = document.pageCount == 1 ? "1 page" : "\(document.pageCount) pages"
            }
        } else if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
            details[url] = "\(w)×\(h)"
        } else if ["mov", "mp4", "m4v", "mp3", "m4a", "wav", "aiff", "caf"].contains(ext) {
            Task { @MainActor [weak self] in
                let asset = AVURLAsset(url: url)
                guard let duration = try? await asset.load(.duration), duration.seconds.isFinite else { return }
                let formatter = DateComponentsFormatter()
                formatter.allowedUnits = duration.seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
                formatter.zeroFormattingBehavior = .pad
                self?.details[url] = formatter.string(from: duration.seconds)
            }
        }
    }
}
#endif
