#if canImport(AppKit)
import AppKit

/// The shelf's Liquid Glass backdrop (Q1, Q2). On macOS 27 its corners come from the system's
/// container-concentric corner metrics instead of a fixed number; macOS 26 keeps the fallback radius.
final class ShelfGlassView: NSGlassEffectView {
    static let fallbackRadius: CGFloat = 28

    override init(frame: NSRect) {
        super.init(frame: frame)
        cornerRadius = Self.fallbackRadius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @available(macOS 27.0, *)
    override var cornerConfiguration: NSViewCornerConfiguration? {
        .uniformCorners(radius: .containerConcentric(Self.fallbackRadius))
    }

    @available(macOS 27.0, *)
    override func viewDidChangeEffectiveCornerRadii() {
        super.viewDidChangeEffectiveCornerRadii()
        guard let radii = effectiveCornerRadii else { return }
        let radius = max(radii.topLeft, radii.topRight, radii.bottomLeft, radii.bottomRight)
        if radius > 0, radius != cornerRadius { cornerRadius = radius }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if #available(macOS 27.0, *) { invalidateCornerConfiguration() }
    }
}
#endif
