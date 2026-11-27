#if canImport(AppKit)
import AppKit
import SwiftUI

/// The twelve shelf colours (G15, M6). Index nil = no colour.
public enum ShelfPalette {
    public static let colors: [NSColor] = [
        .systemGray, .systemOrange, .systemYellow, .systemGreen, .systemMint, .systemTeal,
        .systemBlue, .systemIndigo, .systemPurple, .systemPink, .systemRed, .systemBrown,
    ]
    public static let names = ["Gray", "Orange", "Yellow", "Green", "Mint", "Teal", "Blue", "Indigo", "Purple", "Pink", "Red", "Brown"]

    public static func color(_ index: Int?) -> NSColor? {
        guard let index, colors.indices.contains(index) else { return nil }
        return colors[index]
    }

    /// The next colour for a new shelf: the least used among open shelves, skipping gray.
    public static func nextIndex(inUse: [Int?]) -> Int {
        let counts = Dictionary(inUse.compactMap { $0 }.map { ($0, 1) }, uniquingKeysWith: +)
        return (1..<colors.count).min { (counts[$0] ?? 0, $0) < (counts[$1] ?? 0, $1) } ?? 1
    }
}
#endif
