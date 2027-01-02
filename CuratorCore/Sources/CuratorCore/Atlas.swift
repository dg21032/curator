import Foundation

/// Where a photo was taken.
public struct Spot: Sendable, Hashable, Codable {
    public var latitude: Float
    public var longitude: Float
    /// Numbers in the atlas. Region 0 is unknown.
    public var country: Int
    public var region: Int
}

/// A place somebody typed or picked.
public struct NamedPlace: Sendable, Hashable, Identifiable {
    public enum Area: Sendable, Hashable { case countries(Set<Int>), region(Int), circle(latitude: Float, longitude: Float, kilometers: Float, country: Int?) }
    public var name: String
    public var areas: [Area]
    public var id: String { name }

    public func contains(_ spot: Spot) -> Bool {
        areas.contains { area in
            switch area {
            case .countries(let all): all.contains(spot.country)
            case .region(let one): spot.region == one
            case .circle(let latitude, let longitude, let kilometers, _): Atlas.kilometers(spot.latitude, spot.longitude, latitude, longitude) <= kilometers
            }
        }
    }
}

/// Every town of 1,000 people or more, from GeoNames (CC BY 4.0), so places are looked up on the phone and nobody's
/// locations are sent anywhere. Built by tools/make_places.py.
public final class Atlas: Sendable {
    public static let shared = Atlas()

    private struct Town { var latitude: Float; var longitude: Float; var country: Int; var region: Int; var people: Float }
    private struct Lists: Decodable { var countries: [[String]]; var regions: [Region]; var names: [String: [String]] }
    private struct Region: Decodable {
        var country: Int
        var name: String
        init(from decoder: Decoder) throws {
            var all = try decoder.unkeyedContainer()
            country = try all.decode(Int.self)
            name = try all.decode(String.self)
        }
    }

    private let towns: [Town]
    private let names: [Substring]
    /// Towns in each square degree.
    private let squares: [Int: [Int32]]
    private let countries: [(code: String, name: String, continent: String)]
    private let regions: [Region]
    /// Plain names to towns, biggest first.
    private let byName: [String: [Int32]]
    private let countryNames: [String: Set<Int>]
    private let regionNames: [String: [Int]]

    private init() {
        guard let binary = Bundle.module.url(forResource: "towns", withExtension: "bin").flatMap({ try? Data(contentsOf: $0) }),
              let lists = Bundle.module.url(forResource: "places", withExtension: "json").flatMap({ try? Data(contentsOf: $0) }).flatMap({ try? JSONDecoder().decode(Lists.self, from: $0) }) else {
            (towns, names, squares, countries, regions, byName, countryNames, regionNames) = ([], [], [:], [], [], [:], [:], [:])
            return
        }
        let bytes = [UInt8](binary)
        func int(_ at: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        let count = int(0, 4)
        var towns: [Town] = [], squares: [Int: [Int32]] = [:]
        towns.reserveCapacity(count)
        for i in 0..<count {
            let at = 4 + i * 8
            let town = Town(latitude: Float(Int16(truncatingIfNeeded: int(at, 2))) / 360, longitude: Float(Int16(truncatingIfNeeded: int(at + 2, 2))) / 180,
                            country: int(at + 4, 1), region: int(at + 5, 2), people: powf(2, Float(int(at + 7, 1)) / 10))
            towns.append(town)
            squares[Self.square(town.latitude, town.longitude), default: []].append(Int32(i))
        }
        let names = String(decoding: bytes[(4 + count * 8)...], as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        var byName: [String: [Int32]] = [:]
        for i in 0..<min(count, names.count) { byName[Self.plain(names[i]), default: []].append(Int32(i)) }
        for (i, others) in lists.names { if let i = Int32(i) { for other in others where byName[other]?.contains(i) != true { byName[other, default: []].append(i) } } }
        for (name, all) in byName where all.count > 1 { byName[name] = all.sorted { towns[Int($0)].people > towns[Int($1)].people } }
        let countries = lists.countries.map { (code: $0[0], name: $0[1], continent: $0[2]) }
        var number: [String: Int] = [:], countryNames: [String: Set<Int>] = [:], continents: [String: Set<Int>] = [:]
        for (i, c) in countries.enumerated() {
            number[c.code] = i
            countryNames[Self.plain(c.name)] = [i]
            continents[c.continent, default: []].insert(i)
        }
        for (name, code) in Self.continentNames { countryNames[name] = continents[code] }
        for (names, codes) in Self.alsoCountries { for name in names { countryNames[name] = Set(codes.split(separator: " ").compactMap { number[String($0)] }) } }
        var regionNames: [String: [Int]] = [:]
        for (i, r) in lists.regions.enumerated() { regionNames[Self.plain(r.name), default: []].append(i + 1) }
        (self.towns, self.names, self.squares, self.countries, self.regions, self.byName, self.countryNames, self.regionNames)
            = (towns, names, squares, countries, lists.regions, byName, countryNames, regionNames)
    }

    public var isLoaded: Bool { !towns.isEmpty }

    // MARK: From a photo to a place

    /// The country and region of the nearest town. Nil far out at sea.
    public func spot(latitude: Double, longitude: Double) -> Spot? {
        let lat = Float(latitude), lon = Float(longitude)
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        for reach in [1, 3] {
            var best: Town?
            var nearest = Float.infinity
            for a in -reach...reach {
                for b in -reach...reach {
                    for i in squares[Self.square(lat + Float(a), Self.wrapped(lon + Float(b)))] ?? [] {
                        let town = towns[Int(i)], d = Self.kilometers(lat, lon, town.latitude, town.longitude)
                        if d < nearest { nearest = d; best = town }
                    }
                }
            }
            // One degree around is at least 50 km almost everywhere, so anything closer really is the nearest.
            if let best, nearest < (reach == 1 ? 50 : 250) { return Spot(latitude: lat, longitude: lon, country: best.country, region: best.region) }
        }
        return nil
    }

    /// The same for a whole library. Photos within about a kilometer share one answer, because most were taken near others.
    public func spots(_ all: [(id: String, latitude: Double, longitude: Double)]) -> [String: Spot] {
        var found: [String: Spot] = [:], known: [Int: Spot?] = [:]
        for one in all where one.latitude.isFinite && one.longitude.isFinite {
            let key = Int((one.latitude * 100).rounded()) * 100_000 + Int((one.longitude * 100).rounded())
            let near = known[key] ?? spot(latitude: one.latitude, longitude: one.longitude)
            known[key] = .some(near)
            guard var near else { continue }
            near.latitude = Float(one.latitude)
            near.longitude = Float(one.longitude)
            found[one.id] = near
        }
        return found
    }

    public func country(_ spot: Spot) -> String { countries.indices.contains(spot.country) ? Self.shortNames[countries[spot.country].code] ?? countries[spot.country].name : "" }

    /// The name people would give it: the biggest town whose surroundings it's in, or else the nearest one.
    public func town(_ spot: Spot) -> String? {
        var big: (i: Int, people: Float)?
        var close: (i: Int, away: Float)?
        for a in -1...1 {
            for b in -1...1 {
                for i in squares[Self.square(spot.latitude + Float(a), Self.wrapped(spot.longitude + Float(b)))] ?? [] {
                    let town = towns[Int(i)], d = Self.kilometers(spot.latitude, spot.longitude, town.latitude, town.longitude)
                    if d < Self.reach(town.people) * 0.6, town.people > (big?.people ?? 20_000) { big = (Int(i), town.people) }
                    if d < 25, d < (close?.away ?? .infinity) { close = (Int(i), d) }
                }
            }
        }
        return (big?.i ?? close?.i).map { String(names[$0]) }
    }

    /// A name for where a group of photos was taken: one town when most are there, or else the country or two.
    public func name(for spots: [Spot]) -> String? {
        guard !spots.isEmpty else { return nil }
        func most(_ all: [String]) -> [(name: String, count: Int)] {
            Dictionary(grouping: all, by: { $0 }).map { ($0.key, $0.value.count) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }
        }
        // A few dozen are enough to tell.
        let some = stride(from: 0, to: spots.count, by: max(1, spots.count / 40)).map { spots[$0] }
        if let first = most(some.compactMap(town)).first, first.count * 2 > some.count { return first.name }
        let lands = most(some.map(country)).filter { $0.count * 5 >= some.count && !$0.name.isEmpty }
        if lands.count == 1, let region = most(some.compactMap { $0.region > 0 && $0.region <= regions.count ? regions[$0.region - 1].name : nil }).first, region.count * 10 > some.count * 7 { return region.name }
        return lands.isEmpty ? nil : lands.prefix(2).map(\.name).joined(separator: " and ")
    }

    /// The photos of every town that has a few, in the order given.
    public func towns(_ spots: [String: Spot], order: [String], smallest: Int = 5) -> [(name: String, ids: [String])] {
        // By the tenth of a degree, because looking up each photo would take a while.
        var blocks: [Int: [String]] = [:], first: [Int: Int] = [:]
        for (i, id) in order.enumerated() {
            guard let spot = spots[id] else { continue }
            let key = Int((spot.latitude * 10).rounded(.down)) * 10_000 + Int((spot.longitude * 10).rounded(.down))
            blocks[key, default: []].append(id)
            if first[key] == nil { first[key] = i }
        }
        var found: [String: [String]] = [:]
        for (key, _) in first.sorted(by: { $0.value < $1.value }) {
            guard let ids = blocks[key], let name = town(spots[ids[0]]!) else { continue }
            found[name, default: []] += ids
        }
        return found.filter { $0.value.count >= smallest }.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map { (name: $0.key, ids: $0.value) }
    }

    /// Countries and towns with the most photos, to offer as choices.
    public func common(_ spots: [Spot], limit: Int = 10) -> [String] {
        let lands = Dictionary(grouping: spots, by: country).filter { $0.value.count >= 3 && !$0.key.isEmpty }.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
        // Towns, counted by the tenth of a degree first, because looking up each photo would take a while.
        let blocks = Dictionary(grouping: spots) { [Int($0.latitude * 10), Int($0.longitude * 10)] }.values
        var towns: [String: Int] = [:]
        for block in blocks where block.count >= 3 { if let name = town(block[0]) { towns[name, default: 0] += block.count } }
        let cities = towns.filter { $0.value >= 5 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        var found: [String] = []
        for i in 0..<max(lands.count, cities.count) {
            if i < lands.count, !found.contains(lands[i]) { found.append(lands[i]) }
            if i < cities.count, !found.contains(cities[i]) { found.append(cities[i]) }
        }
        return Array(found.prefix(limit))
    }

    // MARK: From words to a place

    /// Even a small one, so its name isn't taken for a slip.
    func hasTown(_ name: String) -> Bool { byName[Self.plain(name)] != nil || countryNames[Self.plain(name)] != nil || regionNames[Self.plain(name)] != nil }

    /// Takes the places out of what somebody typed. `here` is where their photos are, which decides between towns with the
    /// same name, and whether an ordinary word like "nice" or "bath" means a town at all.
    public func places(in words: [String], here: Set<Spot>) -> (places: [NamedPlace], rest: [String]) {
        let plain = words.map(Self.plain)
        var found: [NamedPlace] = [], rest: [String] = []
        var i = 0
        next: while i < words.count {
            for size in stride(from: min(4, words.count - i), through: 1, by: -1) {
                let phrase = plain[i..<i + size].joined(separator: " ")
                let isPointed = i > 0 && ["in", "at", "from", "around", "near", "to"].contains(plain[i - 1])
                if let place = place(phrase, here: here, isPointed: isPointed) {
                    found.append(place)
                    i += size
                    continue next
                }
            }
            rest.append(words[i])
            i += 1
        }
        // "Paris, France" means Paris.
        if found.count > 1 {
            let small = found.filter { place in
                place.areas.contains { area in
                    switch area {
                    case .countries: false
                    case .region, .circle: true
                    }
                }
            }
            found.removeAll { place in
                guard case .countries(let all)? = place.areas.first, place.areas.count == 1 else { return false }
                return small.contains { one in
                    one != place && one.areas.contains { area in
                        switch area {
                        case .countries(let c): c != all && c.isSubset(of: all)
                        case .region(let r): all.contains(regions[r - 1].country)
                        case .circle(_, _, _, let c): c.map(all.contains) ?? false
                        }
                    }
                }
            }
        }
        return (found, rest)
    }

    private func place(_ name: String, here: Set<Spot>, isPointed: Bool) -> NamedPlace? {
        var areas: [NamedPlace.Area] = []
        if let all = countryNames[name] { areas.append(.countries(all)) }
        // An ordinary word is a town only for somebody with photos there who wrote "in" before it.
        if Self.ordinary.contains(name) {
            guard isPointed, let all = byName[name] else { return nil }
            for i in all.prefix(12) {
                let t = towns[Int(i)], area = NamedPlace.Area.circle(latitude: t.latitude, longitude: t.longitude, kilometers: Self.reach(t.people), country: t.country)
                if here.contains(where: { NamedPlace(name: "", areas: [area]).contains($0) }) { return NamedPlace(name: Self.title(name), areas: [area]) }
            }
            return nil
        }
        if let area = Self.areas[name] { return NamedPlace(name: Self.title(name), areas: [.circle(latitude: area.0, longitude: area.1, kilometers: area.2, country: spot(latitude: Double(area.0), longitude: Double(area.1))?.country)]) }
        // A country beats towns named after it, apart from ones that are also a region, like Georgia.
        for r in regionNames[name] ?? [] where name.count > 3 { areas.append(.region(r)) }
        if areas.isEmpty || regionNames[name] != nil, let all = byName[Self.alsoTowns[name] ?? name] {
            let circles = all.prefix(12).map { i -> (NamedPlace.Area, Float) in
                let t = towns[Int(i)]
                return (.circle(latitude: t.latitude, longitude: t.longitude, kilometers: Self.reach(t.people), country: t.country), t.people)
            }
            // A town where somebody has photos is the one they mean. Without any, only a big one counts as a place.
            if let seen = circles.first(where: { circle in here.contains { NamedPlace(name: "", areas: [circle.0]).contains($0) } }) { areas.append(seen.0) }
            else if areas.isEmpty, let first = circles.first, first.1 >= (isPointed ? 15_000 : 250_000) { areas.append(first.0) }
        }
        // "French" means France.
        if areas.count == 1, case .countries(let all)? = areas.first, all.count == 1, let one = all.first { return NamedPlace(name: Self.shortNames[countries[one].code] ?? countries[one].name, areas: areas) }
        return areas.isEmpty ? nil : NamedPlace(name: Self.title(name), areas: areas)
    }

    // MARK: Pieces

    private static func reach(_ people: Float) -> Float { 7 + people.squareRoot() / 60 }
    private static func square(_ latitude: Float, _ longitude: Float) -> Int { Int(floorf(latitude)) * 1000 + Int(floorf(longitude)) }
    private static func wrapped(_ longitude: Float) -> Float { longitude > 180 ? longitude - 360 : longitude < -180 ? longitude + 360 : longitude }

    static func kilometers(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
        let r = Float.pi / 180, x = sinf((c - a) * r / 2), y = sinf((d - b) * r / 2)
        return 12742 * asinf(min(1, (x * x + cosf(a * r) * cosf(c * r) * y * y).squareRoot()))
    }

    static func plain(_ text: some StringProtocol) -> String {
        // Most names are plain letters already, and going through all of Unicode for 170,000 of them takes a second.
        if text.utf8.allSatisfy({ $0 < 128 }) {
            return String(decoding: text.utf8.lazy.compactMap { c -> UInt8? in c == 39 ? nil : c == 45 ? 32 : (65...90).contains(c) ? c + 32 : c }, as: UTF8.self)
        }
        return text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "'", with: "").lowercased()
    }

    private static func title(_ name: String) -> String {
        if name.count <= 3, name != "rio" { return name.uppercased() }
        return name.split(separator: " ").enumerated().map { ["of", "the", "and", "de"].contains($1) && $0 > 0 ? String($1) : $1.prefix(1).uppercased() + $1.dropFirst() }.joined(separator: " ")
    }

    private static let continentNames = ["europe": "EU", "european": "EU", "asia": "AS", "asian": "AS", "africa": "AF", "african": "AF", "north america": "NA", "south america": "SA", "oceania": "OC", "antarctica": "AN"]
    private static let shortNames = ["US": "USA", "GB": "UK", "NL": "Netherlands", "AE": "UAE", "CZ": "Czechia"]
    /// Other names, groups and what people are called, by country code.
    private static let alsoCountries: [([String], String)] = [
        (["usa", "us", "america", "united states", "united states of america", "the states", "american"], "US"), (["uk", "britain", "great britain", "united kingdom", "british"], "GB"), (["holland", "netherlands", "the netherlands", "dutch"], "NL"),
        (["czech republic", "czechia", "czech"], "CZ"), (["korea", "south korea", "korean"], "KR"), (["uae", "emirates", "united arab emirates"], "AE"), (["turkiye", "turkey", "turkish"], "TR"), (["ivory coast"], "CI"), (["cape verde"], "CV"), (["burma"], "MM"), (["macedonia"], "MK"), (["vatican"], "VA"),
        (["french"], "FR"), (["italian"], "IT"), (["spanish"], "ES"), (["portuguese"], "PT"), (["german"], "DE"), (["swiss"], "CH"), (["austrian"], "AT"), (["greek"], "GR"), (["croatian"], "HR"), (["irish"], "IE"), (["icelandic"], "IS"), (["norwegian"], "NO"), (["swedish"], "SE"), (["danish"], "DK"), (["finnish"], "FI"), (["belgian"], "BE"),
        (["polish"], "PL"), (["hungarian"], "HU"), (["japanese"], "JP"), (["chinese"], "CN"), (["thai"], "TH"), (["vietnamese"], "VN"), (["indonesian"], "ID"), (["indian"], "IN"), (["australian"], "AU"), (["mexican"], "MX"), (["canadian"], "CA"), (["brazilian"], "BR"), (["peruvian"], "PE"), (["moroccan"], "MA"), (["egyptian"], "EG"),
        (["scandinavia", "scandinavian"], "NO SE DK"), (["nordics", "nordic"], "NO SE DK FI IS"), (["benelux"], "BE NL LU"), (["baltics"], "EE LV LT"), (["balkans"], "AL BA BG HR GR XK ME MK RO RS SI"), (["iberia"], "ES PT"), (["eastern europe"], "PL CZ SK HU RO BG UA MD BY"), (["western europe"], "FR BE NL LU DE AT CH GB IE"),
        (["mediterranean"], "ES FR IT MC SI HR BA ME AL GR TR CY SY LB IL EG LY TN DZ MA MT"), (["middle east"], "AE SA QA KW BH OM YE IQ IR IL PS JO LB SY TR EG"), (["southeast asia", "south east asia"], "TH VN KH LA MM MY SG ID PH BN TL"), (["latin america"], "MX GT BZ HN SV NI CR PA CO VE EC PE BO PY CL AR UY BR CU DO PR"),
        (["central america"], "GT BZ HN SV NI CR PA"), (["caribbean"], "CU DO HT JM PR BS BB TT LC VC GD AG KN DM AW CW BQ SX MF GP MQ VG VI KY TC AI MS BL"),
    ]
    private static let alsoTowns = ["nyc": "new york city", "new york": "new york city", "la": "los angeles", "sf": "san francisco", "vegas": "las vegas", "dc": "washington", "washington dc": "washington", "philly": "philadelphia", "nola": "new orleans", "saigon": "ho chi minh city", "rio": "rio de janeiro"]
    /// Places with no town of that name, by center and reach in kilometers.
    private static let areas: [String: (Float, Float, Float)] = [
        "santorini": (36.40, 25.44, 20), "mykonos": (37.45, 25.37, 15), "crete": (35.24, 24.9, 140), "bali": (-8.40, 115.15, 85), "lombok": (-8.60, 116.3, 50), "mallorca": (39.62, 2.98, 62), "majorca": (39.62, 2.98, 62), "ibiza": (38.98, 1.43, 28), "capri": (40.55, 14.23, 7),
        "amalfi coast": (40.63, 14.58, 24), "amalfi": (40.63, 14.60, 12), "cinque terre": (44.13, 9.70, 13), "lake como": (45.99, 9.26, 32), "dolomites": (46.45, 11.86, 65), "alps": (46.3, 9.5, 300), "the alps": (46.3, 9.5, 300), "provence": (43.85, 5.5, 95), "french riviera": (43.55, 7.05, 55), "cote dazur": (43.55, 7.05, 55), "normandy": (49.0, 0.2, 130), "loire valley": (47.4, 0.9, 110), "algarve": (37.1, -8.2, 85),
        "scottish highlands": (57.3, -4.8, 120), "isle of skye": (57.36, -6.25, 42), "cotswolds": (51.83, -1.83, 45), "lake district": (54.48, -3.08, 35), "cappadocia": (38.64, 34.83, 40), "sahara": (25.5, 6.0, 1500), "patagonia": (-48.5, -72, 480), "maui": (20.80, -156.33, 42), "oahu": (21.46, -157.98, 38), "kauai": (22.06, -159.52, 32), "big island": (19.6, -155.5, 85),
        "yosemite": (37.80, -119.55, 42), "grand canyon": (36.15, -112.15, 75), "yellowstone": (44.6, -110.55, 65), "zion": (37.30, -113.02, 20), "big sur": (36.27, -121.80, 45), "joshua tree": (33.88, -115.9, 42), "lake tahoe": (39.10, -120.03, 32), "tahoe": (39.10, -120.03, 32), "napa": (38.45, -122.35, 30), "cape cod": (41.75, -70.15, 48), "hamptons": (40.94, -72.30, 32), "the hamptons": (40.94, -72.30, 32), "florida keys": (24.75, -81.1, 90),
        "manhattan": (40.78, -73.97, 10), "brooklyn": (40.65, -73.95, 9), "queens": (40.72, -73.80, 11), "banff": (51.35, -116.0, 65), "tulum": (20.20, -87.46, 18), "angkor wat": (13.41, 103.87, 14), "hokkaido": (43.4, 142.8, 260), "okinawa": (26.5, 127.9, 60),
    ]
    /// Words that are far more often something else. They're towns only after "in", "from" and the like.
    private static let ordinary: Set<String> = [
        "nice", "bath", "reading", "orange", "mobile", "split", "cork", "bar", "van", "man", "male", "best", "most", "sale", "same", "side", "of", "as", "us", "la", "my", "me", "lake", "sea", "beach", "bridge", "moss", "sand", "rose", "gold", "golden", "silver", "sunset", "summer", "spring", "winter", "fall", "march", "may", "august", "april", "june",
        "green", "blue", "white", "black", "red", "brown", "gray", "grey", "pink", "purple", "yellow", "light", "dark", "warm", "cool", "cold", "soft", "bright", "street", "city", "coast", "forest", "mountain", "mountains", "hill", "hills", "valley", "river", "park", "garden", "home", "house", "church", "castle", "tower", "village", "market", "friends", "family", "party",
        "dog", "dogs", "cat", "cats", "food", "coffee", "water", "sky", "sun", "moon", "star", "stars", "rain", "rainy", "snow", "storm", "fog", "clouds", "film", "vintage", "moody", "portrait", "girl", "boy", "wedding", "flowers", "trees", "tree", "old", "new", "north", "south", "east", "west", "day", "night", "nights", "morning", "evening", "and", "the", "in", "at", "to", "from", "with", "on", "or", "a", "an", "i", "it", "is", "are",
        "architecture", "buildings", "building", "boats", "boat", "cars", "car", "train", "trains", "people", "walk", "trip", "travel", "holiday", "vacation", "last", "this", "year", "hour", "hot", "good", "great", "pretty", "beautiful", "cozy", "calm", "fun", "epic", "wild", "urban", "nature", "outdoors", "minimal", "bold", "cafe", "bars", "kids", "baby", "horse", "horses", "bird", "birds", "pizza", "wine", "beer", "wet", "sunny", "cloudy", "foggy", "snowy", "art", "music", "fashion", "pool", "island", "desert", "field", "farm", "sunrise", "dawn", "dusk", "over", "under", "near", "by", "vibe", "vibes", "look", "tones", "tone", "set", "photo", "photos",
    ]
}

extension Atlas {
    /// Photos without a place, like ones from a camera, were taken where the phone was. They get the place of the photo
    /// closest in time, up to six hours away. `photos` are in any order.
    public static func fill(_ photos: [(id: String, date: Date, spot: Spot?)]) -> [String: Spot] {
        let sorted = photos.sorted { $0.date < $1.date }
        var filled: [String: Spot] = [:]
        var before: (date: Date, spot: Spot)?
        var waiting: [(id: String, date: Date, before: (date: Date, spot: Spot)?)] = []
        func settle(_ after: (date: Date, spot: Spot)?) {
            for w in waiting {
                let back = w.before.map { w.date.timeIntervalSince($0.date) } ?? .infinity, ahead = after.map { $0.date.timeIntervalSince(w.date) } ?? .infinity
                if min(back, ahead) <= 6 * 3600, let near = back <= ahead ? w.before : after { filled[w.id] = near.spot }
            }
            waiting = []
        }
        for p in sorted {
            if let spot = p.spot {
                settle((p.date, spot))
                before = (p.date, spot)
            } else {
                waiting.append((p.id, p.date, before))
            }
        }
        settle(nil)
        return filled
    }
}
