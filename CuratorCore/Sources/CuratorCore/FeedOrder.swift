import Foundation

/// Which planned post should go where, so neighbors on a profile go together. The grid is three wide, newest first.
public enum FeedOrder {
    private static func clash(_ x: PhotoTraits, _ y: PhotoTraits) -> Float { Sequencer.step(x, y) + max(0, Similarity.content(x, y) - 0.7) }

    /// Posts three apart always sit above each other. Ones next to each other share a row two times out of three, because each
    /// new post moves the grid along by one.
    static func cost(_ all: [PhotoTraits]) -> Float {
        var total: Float = 0
        for i in all.indices {
            if i + 1 < all.count { total += 0.67 * clash(all[i], all[i + 1]) }
            if i + 3 < all.count { total += clash(all[i], all[i + 3]) }
        }
        return total
    }

    /// The best order of `planned`, as positions in it, above what's already posted.
    public static func best(_ planned: [PhotoTraits], above posted: [PhotoTraits]) -> [Int] {
        let below = Array(posted.prefix(3))
        var order = Array(planned.indices), low = cost(planned + below), isBetter = true, rounds = 0
        while isBetter, rounds < 20 {
            isBetter = false
            rounds += 1
            for p in planned.indices {
                for slot in planned.indices {
                    let tried = Board.moved(order, p, to: slot), c = cost(tried.map { planned[$0] } + below)
                    if c + 0.0001 < low { order = tried; low = c; isBetter = true }
                }
            }
        }
        return order
    }
}
