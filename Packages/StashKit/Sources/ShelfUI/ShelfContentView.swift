#if canImport(AppKit)
import AppKit
import StashCore
import SwiftUI

/// Sizes shared by the panel and its SwiftUI content.
public enum ShelfMetrics {
    public static let collapsedSize = CGSize(width: 176, height: 196)
}

/// Observable state for one shelf window.
@MainActor
@Observable
public final class ShelfViewModel {
    public var shelf: Shelf
    public var onClose: () -> Void = {}

    public init(shelf: Shelf = Shelf()) {
        self.shelf = shelf
    }
}

/// The collapsed shelf (checklist D10–D12): close button, overflow chevron, the stack area and
/// the title capsule. Milestone 1 renders only the empty state.
public struct ShelfContentView: View {
    @Bindable var model: ShelfViewModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(model: ShelfViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                CircleButton(systemImage: "xmark", label: "Close shelf", action: model.onClose)
                Spacer()
                Capsule().fill(.secondary.opacity(0.5)).frame(width: 28, height: 4)
                Spacer()
                CircleButton(systemImage: "chevron.down", label: "Shelf actions") {}
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            Spacer(minLength: 0)
            if model.shelf.items.isEmpty {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)

            Text(model.shelf.title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(.quaternary, in: Capsule())
                .padding(.bottom, 12)
        }
        .frame(width: ShelfMetrics.collapsedSize.width, height: ShelfMetrics.collapsedSize.height)
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(.background).opacity(0)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shelf, \(model.shelf.title)")
    }
}

private struct CircleButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .help(label)
        .accessibilityLabel(label)
    }
}
#endif
