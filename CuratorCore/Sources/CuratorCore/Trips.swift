import Foundation

public struct Place: Sendable, Hashable {
    public var id: String
    public var date: Date
    public var latitude: Double
    public var longitude: Double

    public init(id: String, date: Date, latitude: Double, longitude: Double) {
        self.id = id
        self.date = date
        self.latitude = latitude
        self.longitude = longitude
    }

    public func kilometers(to other: Place) -> Double {
        let r = Double.pi / 180
        let a = pow(sin((other.latitude - latitude) * r / 2), 2) + cos(latitude * r) * cos(other.latitude * r) * pow(sin((other.longitude - longitude) * r / 2), 2)
        return 12742 * asin(min(1, a.squareRoot()))
    }
}

public struct Trip: Sendable, Hashable, Identifiable {
    public var ids: [String]
    public var start: Date
    public var end: Date
    /// How far from home, in kilometers.
    public var distance: Double
    public var id: String { ids.first ?? "" }
}

/// Finds trips from where and when photos were taken. Apple doesn't share the ones in the Photos app.
public enum Trips {
    /// Days away from home, at least 80 km off, with no gap longer than two days. Newest first.
    public static func find(_ places: [Place], away: Double = 80, gap: TimeInterval = 48 * 3600, smallest: Int = 8) -> [Trip] {
        guard !places.isEmpty else { return [] }
        let sorted = places.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        // People move, so home is looked up for the year around each photo.
        let homes = Dictionary(grouping: sorted, by: year).mapValues(home)
        var trips: [Trip] = []
        var run: [(place: Place, far: Double)] = []
        var atHome = 0
        func close() {
            if run.count >= smallest, let first = run.first, let last = run.last {
                trips.append(Trip(ids: run.map(\.place.id), start: first.place.date, end: last.place.date, distance: run.map(\.far).max() ?? 0))
            }
            run = []
        }
        for p in sorted {
            guard let home = homes[year(p)] else { continue }
            let far = p.kilometers(to: home)
            // One photo with the wrong place, like one somebody sent, doesn't end a trip. Two in a row do.
            if far < away {
                atHome += 1
                if atHome > 1 { close() }
                continue
            }
            atHome = 0
            if let last = run.last, p.date.timeIntervalSince(last.place.date) > gap { close() }
            run.append((p, far))
        }
        close()
        return trips.reversed()
    }

    private static func year(_ p: Place) -> Int { Int(p.date.timeIntervalSince1970 / (365.25 * 86400)) }

    /// The area photographed on the most different days, in squares of about 20 km.
    private static func home(_ places: [Place]) -> Place {
        var days: [String: Set<Int>] = [:], example: [String: Place] = [:]
        for p in places {
            let square = "\(Int((p.latitude * 5).rounded())) \(Int((p.longitude * 5).rounded()))"
            days[square, default: []].insert(Int(p.date.timeIntervalSince1970 / 86400))
            if example[square] == nil { example[square] = p }
        }
        let best = days.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
        return example[best]!
    }
}
