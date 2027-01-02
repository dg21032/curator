import Foundation

/// How a whole set is styled. Everything at 0 leaves the photos alone.
public struct Look: Codable, Hashable, Sendable {
    /// How far each photo moves toward the look they share, 0 to 1.
    public var match: Float
    /// The rest go from -1 to 1, apart from fade, which starts at 0.
    public var warmth: Float
    public var contrast: Float
    public var fade: Float
    public var color: Float

    public init(match: Float = 0, warmth: Float = 0, contrast: Float = 0, fade: Float = 0, color: Float = 0) {
        self.match = match
        self.warmth = warmth
        self.contrast = contrast
        self.fade = fade
        self.color = color
    }

    public var isPlain: Bool { self == Look() }
    public var hasAdjustments: Bool { warmth != 0 || contrast != 0 || fade != 0 || color != 0 }
}

extension Look {
    /// Places to start. Everything in them can still be moved.
    public static let starts: [(name: String, look: Look)] = [
        ("As shot", Look()),
        ("Matched", Look(match: 0.8)),
        ("Film", Look(match: 0.6, warmth: 0.2, contrast: -0.1, fade: 0.45, color: -0.12)),
        ("Golden", Look(match: 0.5, warmth: 0.55, contrast: 0.1, color: 0.1)),
        ("Cold", Look(match: 0.5, warmth: -0.5, contrast: 0.15, color: -0.2)),
        ("Punch", Look(match: 0.3, contrast: 0.5, color: 0.25)),
        ("Mono", Look(match: 0.6, contrast: 0.3, color: -1)),
    ]
}

/// One photo's part in a look: first toward the set, then the adjustments everyone gets.
public struct Styling: Equatable, Sendable {
    public var shift: GradeShift?
    public var look: Look

    public init(shift: GradeShift?, look: Look) {
        self.shift = shift
        self.look = look
    }

    public var isPlain: Bool { (shift?.strength ?? 0) < 0.01 && !look.hasAdjustments }

    public func apply(_ color: Lab) -> Lab {
        var c = shift?.apply(color) ?? color
        // Black and white hold still, and the middle moves most, so nothing clips.
        let room = min(max(4 * c.l * (1 - c.l), 0), 1)
        if look.contrast != 0 {
            let middle: Float = 0.55
            c.l += (c.l - middle) * look.contrast * 0.4 * room // more would turn the darkest tones around
        }
        if look.fade > 0 {
            let dark = 1 - c.l
            c.l += look.fade * (0.24 * dark * dark * dark - 0.05 * c.l * c.l)
        }
        if look.color != 0 {
            let k = look.color < 0 ? 1 + look.color : 1 + look.color * 0.9
            c.a *= k
            c.b *= k
        }
        if look.warmth != 0 {
            c.a += look.warmth * 0.012 * room
            c.b += look.warmth * 0.05 * room
        }
        c.l = min(max(c.l, 0), 1)
        return c
    }

    /// A lookup table for Core Image's color cube: red changes fastest, four numbers for each color.
    public func cube(size: Int = 32) -> [Float] {
        var table = [Float]()
        table.reserveCapacity(size * size * size * 4)
        let top = Float(size - 1)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let out = apply(Lab(red: Float(r) / top, green: Float(g) / top, blue: Float(b) / top)).rgb
                    table.append(out.red); table.append(out.green); table.append(out.blue); table.append(1)
                }
            }
        }
        return table
    }
}

/// Arranging tiles by hand.
public enum Board {
    /// The most columns that are needed for everything to fit without scrolling, and the size of a tile.
    public static func fit(_ count: Int, width: Double, height: Double, aspect: Double, gap: Double) -> (columns: Int, width: Double, height: Double) {
        guard count > 0, width > 0, height > 0 else { return (1, 0, 0) }
        var best = (columns: 1, width: 0.0, height: 0.0)
        for columns in 1...max(count, 1) {
            let rows = (Double(count) / Double(columns)).rounded(.up)
            let w = min((width - gap * Double(columns - 1)) / Double(columns), (height - gap * (rows - 1)) / rows * aspect)
            if w > best.width + 0.01 { best = (columns, w, w / aspect) }
        }
        return best
    }

    /// The slot nearest to a point.
    public static func slot(x: Double, y: Double, count: Int, columns: Int, width: Double, height: Double, gap: Double) -> Int {
        let column = min(max(Int((x / (width + gap)).rounded(.down)), 0), columns - 1)
        let row = max(Int((y / (height + gap)).rounded(.down)), 0)
        return min(max(row * columns + column, 0), max(count - 1, 0))
    }

    public static func moved<T: Equatable>(_ list: [T], _ item: T, to slot: Int) -> [T] {
        var all = list.filter { $0 != item }
        all.insert(item, at: min(max(slot, 0), all.count))
        return all
    }
}
