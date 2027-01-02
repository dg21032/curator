import Foundation

/// The free plan's weekly sets. Making, swapping and styling are never counted, only the first time a set is saved or shared.
public struct WeeklySets: Codable, Equatable, Sendable {
    public static let free = 3

    public private(set) var week: Date?
    /// The week's place in the calendar, so flying west on a Monday doesn't start another one.
    private var number: Int?
    public private(set) var used = 0

    public init() {}

    private static func monday(_ base: Calendar) -> Calendar {
        var calendar = base
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    /// Weeks start on Monday everywhere, so traveling doesn't change them.
    public static func start(of date: Date, calendar: Calendar = .current) -> Date { monday(calendar).dateInterval(of: .weekOfYear, for: date)?.start ?? date }

    /// Counts up by one each week.
    public static func number(of date: Date, calendar: Calendar = .current) -> Int {
        let c = monday(calendar)
        let day = c.dateComponents([.year, .month, .day], from: start(of: date, calendar: calendar))
        var plain = Calendar(identifier: .gregorian)
        plain.timeZone = TimeZone(secondsFromGMT: 0)!
        return Int(((plain.date(from: day)?.timeIntervalSince1970 ?? 0) / 604_800).rounded(.down))
    }

    public func left(on date: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let week else { return Self.free }
        let then = number ?? Self.number(of: week, calendar: calendar), now = Self.number(of: date, calendar: calendar)
        // A week back is somebody traveling, or trying. Much further back means the clock was wrong when it was counted.
        return now == then || now == then - 1 ? max(0, Self.free - used) : Self.free
    }

    public func renews(after date: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: 7, to: Self.start(of: date, calendar: calendar)) ?? date
    }

    public mutating func use(on date: Date = Date(), calendar: Calendar = .current) {
        if left(on: date, calendar: calendar) == Self.free, used > 0 || week == nil {
            week = Self.start(of: date, calendar: calendar)
            number = Self.number(of: date, calendar: calendar)
            used = 1
        } else {
            used += 1
        }
    }
}

public enum Format: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, portrait, tall, square, story
    public var id: String { rawValue }

    /// Width divided by height. Nil keeps each photo as it is.
    public var aspect: Double? {
        switch self {
        case .original: nil
        case .portrait: 4.0 / 5
        case .tall: 3.0 / 4
        case .square: 1
        case .story: 9.0 / 16
        }
    }

    public var title: String {
        switch self {
        case .original: "Original"
        case .portrait: "4:5"
        case .tall: "3:4"
        case .square: "1:1"
        case .story: "9:16"
        }
    }

    /// The biggest crop of this shape that keeps the focus as close to the middle as it can. `zoom` 2 shows half as much.
    public func crop(width: Double, height: Double, focusX: Double, focusY: Double, zoom: Double = 1) -> (x: Double, y: Double, width: Double, height: Double) {
        guard let aspect, width > 0, height > 0 else { return (0, 0, width, height) }
        let w = min(width, height * aspect) / max(zoom, 1), h = min(height, width / aspect) / max(zoom, 1)
        return (min(max(focusX * width - w / 2, 0), width - w), min(max(focusY * height - h / 2, 0), height - h), w, h)
    }
}

/// Where one photo is cropped, when somebody moved it.
public struct Framing: Codable, Hashable, Sendable {
    /// The middle of the crop, 0 to 1 from the top left.
    public var x: Double
    public var y: Double
    public var zoom: Double
    public static let zooms = 1.0...3.0

    public init(x: Double, y: Double, zoom: Double = 1) {
        self.x = x
        self.y = y
        self.zoom = zoom
    }

    /// Moves the photo under its frame. `dx` and `dy` are shares of the frame, and `aspect` is the photo's. What comes back is
    /// where the crop really is, so dragging back from an edge responds at once.
    public func moved(dx: Double, dy: Double, zoom scale: Double = 1, in format: Format, aspect: Double) -> Framing {
        let z = min(max(zoom * scale, Self.zooms.lowerBound), Self.zooms.upperBound)
        let c = format.crop(width: aspect, height: 1, focusX: x, focusY: y, zoom: z)
        let wanted = (x: (c.x + c.width / 2 - dx * c.width) / aspect, y: c.y + c.height / 2 - dy * c.height)
        let f = format.crop(width: aspect, height: 1, focusX: wanted.x, focusY: wanted.y, zoom: z)
        return Framing(x: (f.x + f.width / 2) / aspect, y: f.y + f.height / 2, zoom: z)
    }
}
