import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Pure maths for the image actions (G5).
public enum ImageMath {
    public enum ResizeMode: Codable, Equatable, Sendable {
        case percentage(Double)        // 50 = half size
        case fitWithin(width: Int, height: Int)
        case exactWidth(Int)
        case exactHeight(Int)
    }

    /// Target pixel size; never upscales beyond 400 % and keeps the aspect ratio.
    public static func targetSize(for size: (width: Int, height: Int), mode: ResizeMode) -> (width: Int, height: Int) {
        let w = Double(size.width), h = Double(size.height)
        guard w > 0, h > 0 else { return size }
        let scale: Double
        switch mode {
        case .percentage(let p): scale = max(0.01, min(p, 400)) / 100
        case .fitWithin(let mw, let mh): scale = min(Double(mw) / w, Double(mh) / h)
        case .exactWidth(let tw): scale = Double(tw) / w
        case .exactHeight(let th): scale = Double(th) / h
        }
        return (max(1, Int((w * scale).rounded())), max(1, Int((h * scale).rounded())))
    }

    public enum StitchDirection: String, Codable, CaseIterable, Sendable { case vertical, horizontal }

    /// Canvas size and per-image origins (top-left based) for stitching images together.
    public static func stitchLayout(
        sizes: [(width: Int, height: Int)], direction: StitchDirection, spacing: Int = 0
    ) -> (canvas: (width: Int, height: Int), origins: [(x: Int, y: Int)]) {
        var origins: [(Int, Int)] = []
        var offset = 0
        for size in sizes {
            origins.append(direction == .vertical ? (0, offset) : (offset, 0))
            offset += (direction == .vertical ? size.height : size.width) + spacing
        }
        offset -= sizes.isEmpty ? 0 : spacing
        let cross = sizes.map { direction == .vertical ? $0.width : $0.height }.max() ?? 0
        return (direction == .vertical ? (cross, offset) : (offset, cross), origins.map { (x: $0.0, y: $0.1) })
    }
}
