#if canImport(AppKit)
import ActionsCore
import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Image, PDF and archive work for the built-in actions (G5–G8). Runs off the main actor.
public enum FileProcessing {
    public enum Failure: LocalizedError {
        case unreadable(String), unwritable(String), noText, toolFailed(String)
        public var errorDescription: String? {
            switch self {
            case .unreadable(let n): "Couldn't read “\(n)”"
            case .unwritable(let n): "Couldn't write “\(n)”"
            case .noText: "No text was found"
            case .toolFailed(let m): m
            }
        }
    }

    /// Output location for a derived file: next to the original when that folder is writable,
    /// otherwise in Stash's cache. Names never overwrite existing files.
    static func outputURL(for source: URL, suffix: String, ext: String) -> URL {
        let fm = FileManager.default
        var folder = source.deletingLastPathComponent()
        if !fm.isWritableFile(atPath: folder.path) || folder.path.contains("/Caches/") {
            folder = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        let stem = source.deletingPathExtension().lastPathComponent
        let base = suffix.isEmpty ? stem : "\(stem) (\(suffix))"
        let existing = Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
        let name = UniqueNames.make(["\(base).\(ext)"], existing: existing)[0]
        return folder.appending(path: name)
    }

    static func source(_ url: URL) throws -> CGImageSource {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Failure.unreadable(url.lastPathComponent) }
        return src
    }

    static func pixelSize(_ src: CGImageSource) -> (width: Int, height: Int) {
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? (h, w) : (w, h)
    }

    /// The upright image, optionally scaled so its longer side is at most `maxPixel`.
    static func image(_ src: CGImageSource, maxPixel: Int?) throws -> CGImage {
        var options: [CFString: Any] = [kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceCreateThumbnailFromImageAlways: true]
        let size = pixelSize(src)
        options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel ?? max(size.width, size.height)
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            throw Failure.unreadable("image")
        }
        return image
    }

    static func write(_ image: CGImage, to url: URL, type: UTType, quality: Double? = nil, metadata: CFDictionary? = nil) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw Failure.unwritable(url.lastPathComponent)
        }
        var props: [CFString: Any] = [:]
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        if let metadata { props.merge(metadata as? [CFString: Any] ?? [:]) { a, _ in a } }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.unwritable(url.lastPathComponent) }
    }

    static func type(of url: URL) -> UTType { UTType(filenameExtension: url.pathExtension) ?? .png }

    /// Formats ImageIO can write here (Convert Format).
    public static var writableImageTypes: [UTType] {
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return [UTType.png, .jpeg, .heic, .tiff, .gif, .bmp, UTType("org.webmproject.webp")].compactMap { $0 }
            .filter { ids.contains($0.identifier) }
    }

    // MARK: Image actions

    public static func resize(_ urls: [URL], mode: ImageMath.ResizeMode) throws -> [URL] {
        try urls.map { url in
            let src = try source(url)
            let target = ImageMath.targetSize(for: pixelSize(src), mode: mode)
            let image = try self.image(src, maxPixel: max(target.width, target.height))
            let out = outputURL(for: url, suffix: "\(target.width)×\(target.height)", ext: url.pathExtension.isEmpty ? "png" : url.pathExtension)
            try write(image, to: out, type: type(of: url), quality: 0.92)
            return out
        }
    }

    public static func convert(_ urls: [URL], to type: UTType, quality: Double) throws -> [URL] {
        try urls.map { url in
            let image = try self.image(try source(url), maxPixel: nil)
            let out = outputURL(for: url, suffix: "", ext: type.preferredFilenameExtension ?? "png")
            try write(image, to: out, type: type, quality: quality)
            return out
        }
    }

    /// Lossy re-encoding; PNGs become high-quality JPEG unless they have transparency (then HEIC).
    public static func compress(_ urls: [URL], quality: Double) throws -> [URL] {
        try urls.map { url in
            let src = try source(url)
            let image = try self.image(src, maxPixel: nil)
            var outType = type(of: url)
            if outType == .png || outType == .tiff || outType == .bmp {
                let hasAlpha = ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo)
                outType = hasAlpha ? .heic : .jpeg
            }
            let out = outputURL(for: url, suffix: "compressed", ext: outType.preferredFilenameExtension ?? "jpg")
            try write(image, to: out, type: outType, quality: quality)
            return out
        }
    }

    /// Re-encodes the pixels only, dropping EXIF, GPS, IPTC and TIFF metadata.
    public static func removeMetadata(_ urls: [URL]) throws -> [URL] {
        try urls.map { url in
            let image = try self.image(try source(url), maxPixel: nil)
            let out = outputURL(for: url, suffix: "no metadata", ext: url.pathExtension.isEmpty ? "png" : url.pathExtension)
            try write(image, to: out, type: type(of: url), quality: 1.0)
            return out
        }
    }

    public static func stitch(_ urls: [URL], direction: ImageMath.StitchDirection, spacing: Int) throws -> URL {
        let images = try urls.map { try image(try source($0), maxPixel: nil) }
        let layout = ImageMath.stitchLayout(sizes: images.map { ($0.width, $0.height) }, direction: direction, spacing: spacing)
        guard let ctx = CGContext(data: nil, width: layout.canvas.width, height: layout.canvas.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.unwritable("stitched image") }
        for (image, origin) in zip(images, layout.origins) {
            // CoreGraphics origin is bottom-left.
            ctx.draw(image, in: CGRect(x: origin.x, y: layout.canvas.height - origin.y - image.height, width: image.width, height: image.height))
        }
        guard let result = ctx.makeImage() else { throw Failure.unwritable("stitched image") }
        let out = outputURL(for: urls[0], suffix: "stitched", ext: "png")
        try write(result, to: out, type: .png)
        return out
    }

    public static func createPDF(from urls: [URL], name: String) throws -> URL {
        let document = PDFDocument()
        for url in urls {
            guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else { throw Failure.unreadable(url.lastPathComponent) }
            document.insert(page, at: document.pageCount)
        }
        let out = namedOutput(near: urls[0], name: name, ext: "pdf")
        guard document.write(to: out) else { throw Failure.unwritable(out.lastPathComponent) }
        return out
    }

    public static func recognizeText(in url: URL) throws -> String {
        let image = try image(try source(url), maxPixel: 4096)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        guard !lines.isEmpty else { throw Failure.noText }
        return lines.joined(separator: "\n")
    }

    /// Word boxes for Redact Text, in normalised image coordinates (origin bottom-left).
    public static func wordBoxes(in url: URL) throws -> [CGRect] {
        let image = try image(try source(url), maxPixel: 4096)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: image).perform([request])
        var boxes: [CGRect] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            var index = text.startIndex
            for word in text.split(separator: " ") {
                guard let range = text.range(of: word, range: index..<text.endIndex) else { continue }
                index = range.upperBound
                if let box = try? candidate.boundingBox(for: range)?.boundingBox { boxes.append(box) }
            }
        }
        return boxes
    }

    // MARK: PDF actions

    public static func stitchPDFs(_ urls: [URL], name: String) throws -> URL {
        let document = PDFDocument()
        for url in urls {
            guard let source = PDFDocument(url: url) else { throw Failure.unreadable(url.lastPathComponent) }
            for i in 0..<source.pageCount { if let page = source.page(at: i) { document.insert(page, at: document.pageCount) } }
        }
        let out = namedOutput(near: urls[0], name: name, ext: "pdf")
        guard document.write(to: out) else { throw Failure.unwritable(out.lastPathComponent) }
        return out
    }

    public static func protectPDFs(_ urls: [URL], password: String) throws -> [URL] {
        try urls.map { url in
            guard let document = PDFDocument(url: url) else { throw Failure.unreadable(url.lastPathComponent) }
            let out = outputURL(for: url, suffix: "protected", ext: "pdf")
            let options: [PDFDocumentWriteOption: Any] = [.userPasswordOption: password, .ownerPasswordOption: password]
            guard document.write(to: out, withOptions: options) else { throw Failure.unwritable(out.lastPathComponent) }
            return out
        }
    }

    // MARK: Archives and files

    /// ZIP of the given items (folders included). Same-name items are kept as "name 2" (4.13 fix).
    public static func makeZIP(_ urls: [URL], name: String) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "stash-zip-\(UUID().uuidString)", directoryHint: .isDirectory)
        let root = staging.appending(path: name, directoryHint: .isDirectory)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let names = UniqueNames.make(urls.map(\.lastPathComponent))
        for (url, unique) in zip(urls, names) {
            try fm.copyItem(at: url, to: root.appending(path: unique))  // APFS clones: cheap
        }
        let out = namedOutput(near: urls[0], name: name, ext: "zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        // A single item zips as itself; several items zip as the folder's contents.
        if urls.count == 1 {
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", root.appending(path: names[0]).path, out.path]
        } else {
            process.arguments = ["-c", "-k", "--sequesterRsrc", root.path, out.path]
        }
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.toolFailed("ditto failed (\(process.terminationStatus))") }
        return out
    }

    static func namedOutput(near source: URL, name: String, ext: String) -> URL {
        let probe = outputURL(for: source.deletingLastPathComponent().appending(path: name).appendingPathExtension(ext), suffix: "", ext: ext)
        return probe
    }

    /// Copies or moves items into `folder`; returns new URLs in the same order (Copy to / Move to).
    public static func transfer(_ urls: [URL], to folder: URL, move: Bool) throws -> [URL] {
        let fm = FileManager.default
        let existing = Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
        let names = UniqueNames.make(urls.map(\.lastPathComponent), existing: existing)
        return try zip(urls, names).map { url, name in
            let target = folder.appending(path: name)
            if move { try fm.moveItem(at: url, to: target) } else { try fm.copyItem(at: url, to: target) }
            return target
        }
    }

    public static func renderRedactions(of url: URL, boxes: [CGRect], color: CGColor) throws -> URL {
        let image = try image(try source(url), maxPixel: nil)
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.unwritable("redacted image") }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.setFillColor(color)
        for box in boxes {
            let r = CGRect(x: box.minX * CGFloat(image.width), y: box.minY * CGFloat(image.height),
                           width: box.width * CGFloat(image.width), height: box.height * CGFloat(image.height))
            ctx.fill(r.insetBy(dx: -2, dy: -2))
        }
        guard let result = ctx.makeImage() else { throw Failure.unwritable("redacted image") }
        let out = outputURL(for: url, suffix: "redacted", ext: "png")
        try write(result, to: out, type: .png)
        return out
    }
}
#endif
