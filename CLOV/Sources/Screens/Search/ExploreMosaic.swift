import Foundation

/// The Explore grid's layout: three columns, with one tile spanning 2×2 every few rows.
///
/// Items are laid out in a repeating cycle of four blocks:
/// a row of three, a feature block (large tile leading, two small stacked trailing),
/// another row of three, then a mirrored feature block. Each block takes three items,
/// so a tile's position depends only on its index and never shifts when more pages load.
enum ExploreMosaic {
    static let columns = 3
    static let itemsPerBlock = 3

    enum Block: Equatable, Identifiable {
        /// Up to three tiles side by side.
        case row(Range<Int>)
        /// One 2×2 tile and two stacked small tiles.
        case feature(large: Int, small: [Int], largeLeading: Bool)

        /// The first item index, unique per block.
        var id: Int {
            switch self {
            case .row(let range): range.lowerBound
            case .feature(let large, _, _): large
            }
        }
    }

    /// Blocks for `count` items. With `includePartial` false a trailing block that is
    /// not yet full is left out, so the last tiles don't change shape when the next page
    /// arrives; pass true once there is nothing more to load.
    static func blocks(count: Int, includePartial: Bool) -> [Block] {
        guard count > 0 else { return [] }
        return stride(from: 0, to: count, by: itemsPerBlock).enumerated().compactMap { blockIndex, start in
            let end = min(start + itemsPerBlock, count)
            guard end - start == itemsPerBlock else {
                return includePartial ? .row(start..<end) : nil
            }
            switch blockIndex % 4 {
            case 1: return .feature(large: start, small: [start + 1, start + 2], largeLeading: true)
            case 3: return .feature(large: start, small: [start + 1, start + 2], largeLeading: false)
            default: return .row(start..<end)
            }
        }
    }
}
