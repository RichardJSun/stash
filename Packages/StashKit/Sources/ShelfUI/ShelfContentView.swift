#if canImport(AppKit)
import AppKit
import StashCore
import SwiftUI

/// Sizes shared by the panel and its SwiftUI content.
public enum ShelfMetrics {
    public static let collapsedSize = CGSize(width: 176, height: 196)
    public static let detailSize = CGSize(width: 520, height: 460)
    /// The region of the collapsed shelf that starts a file drag (between the top buttons and
    /// the title), in view coordinates with the origin at the bottom left.
    public static let stackDragRect = CGRect(x: 18, y: 44, width: 140, height: 112)
    /// Height of the detail view's SwiftUI header; the AppKit item grid fills the rest.
    public static let detailHeaderHeight: CGFloat = 56
}

/// Root view of a shelf window: the collapsed stack or the expanded detail view.
public struct ShelfContentView: View {
    @Bindable var model: ShelfViewModel

    public init(model: ShelfViewModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if let form = model.activeForm {
                ActionFormView(form: form) { model.actions?.dismissForm() }
                    .id(form.id)
            } else if let progress = model.progress, model.mode != .docked {
                ProgressShelfView(progress: progress)
            } else {
                switch model.mode {
                case .collapsed: CollapsedShelfView(model: model)
                case .detail: DetailShelfView(model: model)
                case .docked: DockedShelfView(model: model)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { StatusBanner(message: model.statusMessage) }
        .overlay {
            if let number = model.selectionNumber {
                Text("\(number)")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .frame(width: 72, height: 72)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityLabel("Shelf \(number)")
            }
        }
    }
}

/// A docked shelf: a slim tab at the screen edge with its colour and item count (D7).
struct DockedShelfView: View {
    let model: ShelfViewModel
    var body: some View {
        VStack(spacing: 6) {
            Capsule()
                .fill(Color(nsColor: ShelfPalette.color(model.shelf.colorIndex) ?? .secondaryLabelColor))
                .frame(width: 4, height: 28)
            Text("\(model.shelf.items.count)")
                .font(.caption.weight(.semibold).monospacedDigit())
            Image(systemName: model.dockedEdge == .left ? "chevron.right" : "chevron.left")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(model.isDropTargeted ? 1.1 : 1)
        .help(model.displayTitle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Docked shelf, \(model.displayTitle)")
        .accessibilityHint("Click to bring the shelf back")
    }
}

/// D10–D15: close, grabber, chevron, the stack and the title button.
struct CollapsedShelfView: View {
    @Bindable var model: ShelfViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                CircleButton(systemImage: "xmark", label: "Close shelf (⌥-click to clear)") {
                    model.closeButtonClicked(optionHeld: NSEvent.modifierFlags.contains(.option))
                }
                Spacer()
                Grabber(model: model)
                Spacer()
                ActionMenuButton(model: model)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .opacity(model.isDraggingOut ? 0.3 : 1)

            ZStack {
                if let preview = model.instantPreview {
                    VStack(spacing: 8) {
                        Image(systemName: preview.symbol).font(.system(size: 30))
                        Text(preview.title).font(.callout.weight(.medium)).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(Color.accentColor)
                    .transition(.opacity)
                } else if model.shelf.items.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: model.isDropTargeted ? "arrow.down.circle.fill" : "tray.and.arrow.down")
                            .font(.system(size: 30))
                            .symbolEffect(.bounce, value: model.isDropTargeted)
                            .foregroundStyle(model.isDropTargeted ? Color.accentColor : .secondary)
                    }
                    .accessibilityHidden(true)
                } else {
                    StackView(items: model.shelf.items, thumbnails: model.thumbnails, dimmed: model.isDraggingOut)
                }
                if model.pendingItems > 0 {
                    ProgressView().controlSize(.small).offset(y: 40)
                }
                if model.showKeepOpenIndicator {
                    Text("Keep Open")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.thinMaterial, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(model.isDropTargeted && !reduceMotion ? 1.05 : 1)
            .animation(.spring(duration: 0.25), value: model.isDropTargeted)

            Button {
                if !model.shelf.items.isEmpty { model.actions?.showDetail(true) }
            } label: {
                HStack(spacing: 3) {
                    Text(model.displayTitle).lineLimit(1).truncationMode(.middle)
                    if !model.shelf.items.isEmpty { Image(systemName: "chevron.right").font(.caption2.weight(.bold)) }
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            }
            .buttonStyle(.glass)
            .help(model.shelf.items.isEmpty ? "Drop files, links, images or text here" : "Show all items")
            .padding(.bottom, 12)
            .padding(.horizontal, 10)
            .opacity(model.isDraggingOut ? 0.3 : 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shelf, \(model.displayTitle)")
    }
}

/// The drag indicator; it pulses while the shelf is active and takes shelf shortcuts.
struct Grabber: View {
    let model: ShelfViewModel
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            if let color = ShelfPalette.color(model.shelf.colorIndex) {
                Circle().fill(Color(nsColor: color)).frame(width: 7, height: 7)
            }
            if model.shelf.isPinned {
                Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.secondary)
            }
            Capsule()
                .fill(model.isActive ? Color.accentColor : .secondary.opacity(0.5))
                .frame(width: 28, height: 4)
                .opacity(model.isActive && pulse ? 0.45 : (model.isActive || model.isHovered ? 1 : 0))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.isHovered)
        }
        .onChange(of: model.isActive, initial: true) { _, active in
            guard active, !reduceMotion else { pulse = false; return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

/// The overflow chevron that opens the shelf action menu on mouse-down (D11).
struct ActionMenuButton: View {
    let model: ShelfViewModel

    var body: some View {
        MenuAnchor { view in model.actions?.showActionMenu(from: view) }
            .frame(width: 24, height: 24)
            .overlay {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .allowsHitTesting(false)
            }
            .glassEffect(.regular.interactive(), in: Circle())
            .help("Shelf actions")
            .accessibilityLabel("Shelf actions")
            .accessibilityAddTraits(.isButton)
    }
}

/// An AppKit view that reports mouse-down, so menus can open on press like a pop-up button.
struct MenuAnchor: NSViewRepresentable {
    let onPress: (NSView) -> Void
    func makeNSView(context: Context) -> PressView {
        let view = PressView()
        view.onPress = onPress
        return view
    }
    func updateNSView(_ view: PressView, context: Context) { view.onPress = onPress }

    final class PressView: NSView {
        var onPress: ((NSView) -> Void)?
        override func mouseDown(with event: NSEvent) { onPress?(self) }
        override var mouseDownCanMoveWindow: Bool { false }
        override func accessibilityPerformPress() -> Bool { onPress?(self); return true }
    }
}

struct CircleButton: View {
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

/// Completion and status messages appear below the shelf contents (D14).
struct StatusBanner: View {
    let message: String?
    var body: some View {
        if let message {
            Text(message)
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 52)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.isStaticText)
        }
    }
}
#endif
