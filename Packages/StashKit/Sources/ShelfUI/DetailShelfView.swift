#if canImport(AppKit)
import AppKit
import StashCore
import SwiftUI

/// The expanded shelf (E5, E6, E8, E10): header with back, title, sort and layout controls,
/// and the item grid or list.
struct DetailShelfView: View {
    @Bindable var model: ShelfViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                CircleButton(systemImage: "chevron.left", label: model.isBrowsingFolder ? "Back" : "Collapse shelf") {
                    if model.isBrowsingFolder {
                        model.browseStack.removeLast()
                        model.selection = []
                    } else {
                        model.actions?.showDetail(false)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.browseStack.last?.lastPathComponent ?? model.shelf.title)
                        .font(.headline).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if !model.isBrowsingFolder {
                    Menu {
                        ForEach(ShelfSortOrder.allCases, id: \.self) { order in
                            Button(order.title) { model.sort(by: order) }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Sort By")
                }
                Picker("Layout", selection: $model.detailLayout) {
                    Image(systemName: "square.grid.2x2").tag(ShelfViewModel.DetailLayout.grid)
                    Image(systemName: "list.bullet").tag(ShelfViewModel.DetailLayout.list)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                ActionMenuButton(model: model)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            ShelfCollectionView(model: model)
        }
    }

    private var subtitle: String {
        let count = model.visibleItems.count
        var parts = ["\(count) \(count == 1 ? "item" : "items")"]
        if !model.selection.isEmpty { parts.append("\(model.selection.count) selected") }
        if !model.isBrowsingFolder, !model.totalSizeDescription.isEmpty { parts.append(model.totalSizeDescription) }
        return parts.joined(separator: " · ")
    }
}

extension ShelfViewModel {
    public func sort(by order: ShelfSortOrder) {
        shelf.sort(by: order, sizeOf: { [metadata] in metadata.size(of: $0.url) ?? 0 }, kindOf: { item in
            (try? item.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription)
                ?? item.url.pathExtension
        })
    }
}
#endif
