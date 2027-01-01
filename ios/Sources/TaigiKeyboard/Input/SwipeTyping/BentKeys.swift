// Ergonomic layouts (iOS only, not for upstream): from a page whose rows are bent back to the
// straight keyboard of the same rows, on which swipes and key presses are read. What reads swipes
// learned from straight keyboards. Pure value logic — Foundation only.

import Foundation

/// Where each key of a page is drawn when its rows are bent, and where it is on the straight keyboard.
struct BentKeys: Equatable {
    struct Key: Equatable {
        /// One for both copies of a key that is drawn twice.
        let id: String
        /// Its middle, its size, and how far it is turned about the middle, in radians, clockwise.
        var center: CGPoint
        let size: CGSize
        let angle: CGFloat
        /// Its place on the straight keyboard.
        var straight: CGRect
        /// It types a letter, so a swipe may mean it.
        let isLetter: Bool

        /// `point` as seen from the middle of the key, along its own sides.
        fileprivate func offset(of point: CGPoint) -> CGPoint {
            let (x, y) = (point.x - center.x, point.y - center.y)
            return CGPoint(x: x * cos(angle) + y * sin(angle), y: y * cos(angle) - x * sin(angle))
        }

        /// How far `offset` is off the key; on it, how far from its edge, below 0.
        fileprivate func distance(to offset: CGPoint) -> CGFloat {
            let (x, y) = (abs(offset.x) - size.width / 2, abs(offset.y) - size.height / 2)
            return max(x, y) <= 0 ? max(x, y) : hypot(max(x, 0), max(y, 0))
        }

        /// The place of `share` of the key's sides, from -0.5 to 0.5, on the straight key.
        fileprivate func place(of share: CGPoint) -> CGPoint {
            CGPoint(
                x: straight.origin.x + (share.x + 0.5) * straight.size.width,
                y: straight.origin.y + (share.y + 0.5) * straight.size.height,
            )
        }
    }

    /// How far beside a key a finger still counts for it: bent rows part here and there.
    static let reach: CGFloat = 12
    /// The edge of a straight key belongs to the next one (`SwipePath.key(at:of:)`): a place on a key stays within.
    private static let farthestShare: CGFloat = 0.499

    /// From the top one to the bottom one, each from left to right.
    let rows: [[Key]]

    /// The key under `point`, or the nearest one within `reach`.
    func key(at point: CGPoint) -> Key? {
        let nearest = rows.joined()
            .map { (key: $0, distance: $0.distance(to: $0.offset(of: point))) }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= Self.reach else { return nil }
        return nearest.key
    }

    /// Where a finger at `point` is on the straight keyboard: at the same place on the same key. Nil off the keys.
    func place(of point: CGPoint) -> CGPoint? {
        guard let key = key(at: point) else { return nil }
        let offset = key.offset(of: point)
        func share(_ offset: CGFloat, of side: CGFloat) -> CGFloat {
            min(max(offset / side, -Self.farthestShare), Self.farthestShare)
        }
        return key.place(of: CGPoint(x: share(offset.x, of: key.size.width), y: share(offset.y, of: key.size.height)))
    }

    /// The same keys with `origin` where they had zero.
    func moved(to origin: CGPoint) -> BentKeys {
        BentKeys(rows: rows.map { row in
            row.map { key in
                var key = key
                key.center = CGPoint(x: key.center.x + origin.x, y: key.center.y + origin.y)
                key.straight = key.straight.offsetBy(dx: origin.x, dy: origin.y)
                return key
            }
        })
    }

    // MARK: - A swipe

    /// The way of a finger across the letter keys as it would be on the straight keyboard.
    ///
    /// The middle of a key goes to the middle of its straight one. In between, the finger is between the two
    /// places that the rows above and below it have for it, as near to each as it is to the row: keys of two
    /// bent rows do not stand above each other as the straight ones do, and `place(of:)` would jump from
    /// row to row. Above and below the letters it goes on as in the nearest row of them.
    func straightened(_ samples: [SwipePath.Sample]) -> [SwipePath.Sample] {
        let letterRows = rows.filter { row in row.contains(where: \.isLetter) }
        guard !letterRows.isEmpty else { return samples }
        let ways = letterRows.map { Way(of: samples.map(\.point), along: $0) }
        return samples.indices.map { index in
            SwipePath.Sample(point: Self.point(at: index, between: ways), time: samples[index].time)
        }
    }

    private static func point(at index: Int, between ways: [Way]) -> CGPoint {
        let lower = ways.firstIndex { $0.depths[index] < 0 } ?? ways.count
        guard lower > 0, lower < ways.count else {
            let way = ways[min(lower, ways.count - 1)]
            return CGPoint(x: way.across[index], y: way.middle + way.depths[index])
        }
        let (above, below) = (ways[lower - 1], ways[lower])
        let share = above.depths[index] / (above.depths[index] - below.depths[index])
        return CGPoint(
            x: above.across[index] + share * (below.across[index] - above.across[index]),
            y: above.middle + share * (below.middle - above.middle),
        )
    }

    /// A finger's way as one row sees it.
    private struct Way {
        /// The middle of the row on the straight keyboard.
        let middle: CGFloat
        /// How far across the straight keyboard the finger is at each sample.
        private(set) var across: [CGFloat]
        /// How far below the middle of the row, in points of the straight keyboard.
        let depths: [CGFloat]

        init(of points: [CGPoint], along row: [Key]) {
            let nearest = points.map { point in
                row.indices.min { row[$0].detour(to: point) < row[$1].detour(to: point) } ?? row.startIndex
            }
            /// Of the key's width, from -0.5 to 0.5; past its edge only where the row ends.
            let shares = zip(points, nearest).map { point, index in
                let share = row[index].offset(of: point).x / row[index].size.width
                let least = index == row.startIndex ? share : -0.5
                let most = index == row.endIndex - 1 ? share : 0.5
                return min(max(share, least), most)
            }
            middle = row.first.map { $0.straight.origin.y + $0.straight.size.height / 2 } ?? 0
            across = zip(shares, nearest).map { row[$1].place(of: CGPoint(x: $0, y: 0)).x }
            depths = zip(points, nearest).map { point, index in
                row[index].offset(of: point).y * row[index].straight.size.height / row[index].size.height
            }
            guard let copy = row.indices.dropLast().first(where: { row[$0].id == row[$0 + 1].id }) else { return }
            let isOnCopy = nearest.map { $0 == copy || $0 == copy + 1 }
            var start = isOnCopy.startIndex
            while let first = isOnCopy[start...].firstIndex(of: true) {
                let end = isOnCopy[first...].firstIndex(of: false) ?? isOnCopy.endIndex
                if nearest[first ..< end].contains(copy), nearest[first ..< end].contains(copy + 1) {
                    joinCopies(of: row[copy].straight, over: first ..< end, points: points) { index in
                        (shares[index] + 0.5 + (nearest[index] == copy ? 0 : 1)) / 2
                    }
                }
                start = end
            }
        }

        /// The finger went from one copy of a key to the other one, in the samples `range`: that is one way over
        /// the straight key, not two. Each copy stands for the half of the key on its side (`share`, 0 to 1 over
        /// both); but where the whole way begins or ends on a copy, it does so at its place on the whole key.
        private mutating func joinCopies(
            of key: CGRect,
            over range: Range<Int>,
            points: [CGPoint],
            share: (Int) -> CGFloat,
        ) {
            var gone: [CGFloat] = [0]
            for index in range.dropFirst() {
                let step = hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y)
                gone.append(gone[gone.count - 1] + step)
            }
            let places = range.map { key.origin.x + share($0) * key.size.width }
            let (first, last) = (across[range.lowerBound] - places[0], across[range.upperBound - 1] - places[places.count - 1])
            let length = max(gone[gone.count - 1], .leastNonzeroMagnitude)
            for (offset, index) in range.enumerated() {
                let passed = gone[offset] / length
                across[index] = places[offset] + (1 - passed) * first + passed * last
            }
        }
    }
}

private extension BentKeys.Key {
    /// How far along the row `point` is off the key.
    func detour(to point: CGPoint) -> CGFloat {
        max(abs(offset(of: point).x) - size.width / 2, 0)
    }
}
