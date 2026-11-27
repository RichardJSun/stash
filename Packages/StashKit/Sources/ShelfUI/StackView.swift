#if canImport(AppKit)
import AppKit
import StashCore
import SwiftUI

/// The collapsed shelf's stack (E4): up to three thumbnails fanned like a desktop stack, the
/// first item on top.
struct StackView: View {
    let items: [ShelfItem]
    let thumbnails: ThumbnailStore
    var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let layout: [(angle: Double, x: CGFloat, y: CGFloat)] = [(0, 0, 0), (-7, -8, 3), (7, 9, 4)]

    var body: some View {
        ZStack {
            ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.element.id) { index, item in
                let pose = Self.layout[index]
                Image(nsImage: thumbnails.image(for: item.url))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 92, height: 92)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .rotationEffect(.degrees(pose.angle))
                    .offset(x: pose.x, y: pose.y)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .opacity(dimmed ? 0.45 : 1)
        .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.25), value: items.map(\.id))
        .accessibilityElement()
        .accessibilityLabel(items.map(\.name).prefix(5).joined(separator: ", "))
    }
}
#endif
