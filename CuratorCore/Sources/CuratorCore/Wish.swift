import Foundation

/// What someone typed they'd like, such as "moody beach at sunset last summer". Colors, light and dates are checked against
/// what was measured. Every other word is matched to what Vision saw in the photos.
public struct Wish: Sendable, Equatable {
    public enum Light: String, Sendable, CaseIterable { case dark, bright, moody, soft, vivid, muted, faded, contrast, warm, cool, mono }

    /// Apple has no label for rain, so weather is what usually shows with it, or else how the light looks.
    public enum Weather: String, Sendable, CaseIterable {
        case rainy, stormy, cloudy, foggy, snowy, sunny

        var labels: Set<String> {
            switch self {
            case .rainy: ["storm", "thunderstorm", "poncho"] // no umbrella, which is mostly a parasol
            case .stormy: ["storm", "thunderstorm", "lightning"]
            case .cloudy: ["cloudy", "storm", "haze"]
            case .foggy: ["haze"]
            case .snowy: ["snow", "blizzard", "snowman", "ice", "glacier", "skiing", "snowshoe"]
            case .sunny: ["blue_sky", "sun", "sunbathing"]
            }
        }
    }

    public private(set) var colors: [String] = []
    public private(set) var light: [Light] = []
    /// Hours of the day, 0 to 23.
    public private(set) var hours: Set<Int> = []
    public private(set) var timeName: String?
    public private(set) var months: Set<Int> = []
    public private(set) var monthName: String?
    public private(set) var years: Set<Int> = []
    /// Days, for "yesterday" or "last winter".
    public private(set) var span: DateInterval?
    public private(set) var spanName: String?
    public private(set) var wantsPeople = false
    /// What must not be in the photo: "beach without people".
    public private(set) var avoided: [String] = []
    /// The part of that only a model can see. The rest is measured or known.
    public private(set) var ruledOut: [String] = []
    private var notPlaces: [NamedPlace] = []
    private var notLight: [Light] = []
    private var notColors: [String] = []
    private var notHours: Set<Int> = []
    private var notMonths: Set<Int> = []
    private var notYears: Set<Int> = []
    /// Something was typed, and none of it means anything here.
    public private(set) var isUnclear = false
    /// Words in an alphabet the phrase model can't read.
    public private(set) var isForeign = false
    public private(set) var places: [NamedPlace] = []
    public private(set) var weather: [Weather] = []
    /// What's left without places and dates, in the order it was typed, for the phrase model: "dog in the snow".
    public private(set) var phrase = ""
    /// Words about what's in the photo.
    public private(set) var subjects: [String] = []

    public var isEmpty: Bool { colors.isEmpty && light.isEmpty && hours.isEmpty && months.isEmpty && years.isEmpty && subjects.isEmpty && !wantsPeople && places.isEmpty && weather.isEmpty && span == nil && avoided.isEmpty }
    /// Asks for a time or a place and nothing that has to be in the picture, so the closest photos there are will do.
    public var isLoose: Bool { subjects.isEmpty && (!places.isEmpty || !years.isEmpty || !months.isEmpty || span != nil || !avoided.isEmpty) }

    /// `here` is where the person's photos were taken. It helps tell places from ordinary words.
    public init(_ text: String, here: Set<Spot> = [], now: Date = Date(), calendar: Calendar = .current) {
        let raw = Self.tokens(text)
        var (kept, without) = Self.split(raw)
        avoided = without
        for one in without { rule(out: one, here: here) }
        kept = Self.joined(kept)
        var (found, left) = Atlas.shared.places(in: kept, here: here)
        // Anything that isn't a word or a place may be a slip: "sunest", "itlay".
        let fixes = Dictionary(left.compactMap { word in Self.isKnown(word) || Atlas.shared.hasTown(word) ? nil : Tokenizer.shared.corrected(word).map { (word, $0) } }, uniquingKeysWith: { first, _ in first })
        if !fixes.isEmpty {
            kept = kept.map { fixes[$0] ?? $0 }
            (found, left) = Atlas.shared.places(in: kept, here: here)
        }
        let typed = kept
        places = found
        var words = left
        let all = " " + words.joined(separator: " ") + " "
        func take(_ phrase: String) -> Bool {
            guard all.contains(" \(phrase) ") else { return false }
            let parts = phrase.split(separator: " ").map(String.init)
            if let i = words.indices.first(where: { i in i + parts.count <= words.count && Array(words[i..<i + parts.count]) == parts }) { words.removeSubrange(i..<i + parts.count) }
            return true
        }
        let year = calendar.component(.year, from: now)
        if let (phrase, days) = Self.days(all, now: now, calendar: calendar), take(phrase) {
            span = days
            spanName = phrase
            if phrase == "last night" { hours = [18, 19, 20, 21, 22, 23]; timeName = "night" }
            if phrase == "tonight" { hours = [18, 19, 20, 21, 22, 23]; timeName = "night" }
        }
        if take("last year") { years.insert(year - 1) }
        if take("this year") { years.insert(year) }
        for season in Self.seasons {
            for (phrase, offset) in [("last \(season.name)", -1), ("this \(season.name)", 0), (season.name, nil as Int?)] where months.isEmpty && take(phrase) {
                // "Last summer" is the newest one that's over, and "this summer" the newest that has begun. Winter takes its
                // January from the next year.
                if let offset {
                    let all = (-2...1).compactMap { Self.season(season.months, year: year + $0, calendar: calendar) }
                    if let one = all.last(where: { offset == 0 ? $0.start <= now : $0.end <= now }) { span = one; spanName = phrase }
                } else {
                    months = season.months
                    monthName = season.name
                }
            }
        }
        for phrase in ["black and white", "b w", "monochrome", "grayscale", "greyscale"] where take(phrase) { light.append(.mono); break }
        if take("low light") || take("low key") { light.append(.dark) }
        if take("high key") { light.append(.bright) }
        for (phrase, name, range) in Self.times where take(phrase) {
            hours.formUnion(range)
            if timeName == nil { timeName = name }
            if phrase == "golden hour" { light.append(.warm) }
        }
        for (i, month) in Self.months.enumerated() where take(month) || (month != "may" && month != "march" && take(String(month.prefix(3)))) {
            months.insert(i + 1)
            monthName = month.capitalized
        }
        phrase = Self.phrase(from: typed, without: Set(typed).subtracting(words).subtracting(Self.keep), places: places)
        for word in words {
            if let w = Self.weathers[word] { if !weather.contains(w) { weather.append(w) } }
            else if let n = Int(word), (1990...year + 1).contains(n) { years.insert(n) }
            else if let l = Self.lights[word] { if !light.contains(l) { light.append(l) } }
            else if let color = Self.colors[word] { if !colors.contains(color) { colors.append(color) } }
            else if Self.people.contains(word) { wantsPeople = true; if !subjects.contains(word) { subjects.append(word) } }
            else if Int(word) == nil, word.count > 1 || !word.allSatisfy(\.isASCII), !Self.small.contains(word), !Self.filler.contains(word), !subjects.contains(word) { subjects.append(word) }
        }
        // "Me" and "us" are for whoever is in the picture.
        if wantsPeople, phrase.isEmpty { phrase = "a person" }
        isForeign = subjects.contains { word in !word.contains { $0.isASCII } && word.contains(where: \.isLetter) }
        isUnclear = isEmpty && text.contains { $0.isLetter || $0.isNumber }
    }

    // MARK: Reading

    /// Words in lower case, with a comma for whatever ends a thought.
    private static func tokens(_ text: String) -> [String] {
        var all: [String] = [], word = ""
        // "US" in capitals is a country, and "us" is people.
        let isShouting = text == text.uppercased()
        func close() {
            guard !word.isEmpty else { return }
            let low = word.lowercased()
            all.append(low == "us" && ((word == "US" && !isShouting) || all.last == "the") ? "usa" : low)
            word = ""
        }
        for c in text.replacingOccurrences(of: "’", with: "'") {
            if c.isLetter || c.isNumber || c == "'" { word.append(c); continue }
            close()
            if ",.;!?\n".contains(c), all.last != "," { all.append(",") }
        }
        close()
        // Three words that are one thing, and two that are a "no".
        var joined: [String] = [], i = 0
        while i < all.count {
            if i + 2 < all.count, all[i] == "black", all[i + 1] == "and", all[i + 2] == "white" { joined.append("black and white"); i += 3 }
            else if i + 1 < all.count, ["anything", "everything", "all"].contains(all[i]), all[i + 1] == "but" { joined.append("without"); i += 2 }
            else { joined.append(all[i]); i += 1 }
        }
        return joined
    }

    /// Takes out what somebody doesn't want. "No" and "without" reach to the end of the thought. "Not" takes one word,
    /// because "not blurry dog photos" still wants dogs, unless a place or time follows: "not in France".
    private static func split(_ typed: [String]) -> (kept: [String], avoided: [String]) {
        enum Reach { case none, word, phrase }
        var kept: [String] = [], avoided: [String] = [], now: [String] = [], reach = Reach.none
        let pointing: Set<String> = ["in", "at", "on", "from", "during", "by"], stops: Set<String> = ["with", "but", "last", "this", ","]
        func close() { if !now.isEmpty { avoided.append(now.joined(separator: " ")); now = [] } }
        /// Right after "not" and one word, so "or" goes on with it.
        var justClosed = false
        for word in typed {
            if justClosed, ["or", "nor"].contains(word) { reach = .word; justClosed = false; continue }
            justClosed = false
            if ["no", "without", "except", "excluding", "minus"].contains(word) { close(); reach = .phrase; continue }
            if ["not", "non"].contains(word) { close(); reach = .word; continue }
            if reach != .none {
                if ["just", "only", "too", "very", "so", "really", "that", "the", "a", "an", "my", "any"].contains(word) { continue }
                // "No photos with people" is about people.
                if now.isEmpty, ["with", "of", "many", "much"].contains(word) || padding.contains(word) { if word == "with" { reach = .phrase }; continue }
                if pointing.contains(word), now.isEmpty { reach = .phrase; continue }
                if stops.contains(word) || pointing.contains(word) { close(); reach = .none }
                else if ["and", "or"].contains(word) { close(); continue }
                else {
                    now.append(word)
                    if reach == .word { close(); reach = .none; justClosed = true }
                    continue
                }
            }
            if word != "," { kept += word.split(separator: " ").map(String.init) }
        }
        close()
        return (kept, avoided)
    }

    private mutating func rule(out text: String, here: Set<Spot>) {
        let words = text.split(separator: " ").map(String.init).filter { !Self.filler.contains($0) || $0 == "people" }
        let (places, rest) = Atlas.shared.places(in: words, here: here)
        if !places.isEmpty, rest.isEmpty { notPlaces += places; return }
        if text == "black and white" || text == "monochrome" { notLight.append(.mono); return }
        if words.count == 1, let word = words.first {
            if let l = Self.lights[word] { notLight.append(l); return }
            if let c = Self.colors[word] { notColors.append(c); return }
            if let year = Int(word), (1990...2100).contains(year) { notYears.insert(year); return }
            if let t = Self.times.first(where: { $0.0 == word }) { notHours.formUnion(t.2); return }
            if let m = Self.months.firstIndex(of: word) { notMonths.insert(m + 1); return }
            if let season = Self.seasons.first(where: { $0.name == word }) { notMonths.formUnion(season.months); return }
        }
        if !words.isEmpty { ruledOut.append(words.joined(separator: " ")) }
    }

    /// "French bulldog" isn't a bulldog in France, so the two words stay together and out of the places.
    private static func joined(_ words: [String]) -> [String] {
        var all: [String] = [], i = 0
        while i < words.count {
            let isPointed = i > 0 && ["in", "at", "from", "to", "near", "around"].contains(words[i - 1])
            if !isPointed, i + 1 < words.count, (things.contains(words[i + 1]) && words[i].count > 4 && ["an", "sh", "se", "ch", "ek", "ss", "ic"].contains(where: words[i].hasSuffix))
                || (breeds.contains(words[i + 1]) && !colors.keys.contains(words[i])) || (alsoThings.contains(words[i]) && wares.contains(words[i + 1])) {
                all.append(words[i] + " " + words[i + 1])
                i += 2
            } else if words[i] == "turkey", let last = all.last, ["thanksgiving", "christmas", "roast", "roasted", "baked", "smoked", "deep-fried", "fried", "wild", "deli", "stuffed", "carving"].contains(last) {
                all[all.count - 1] = last + " turkey" // the one on the table
                i += 1
            } else {
                all.append(words[i])
                i += 1
            }
        }
        return all
    }
    private static let breeds: Set<String> = ["terrier", "terriers", "bulldog", "bulldogs", "shepherd", "shepherds", "pig", "pigs", "retriever", "retrievers", "coon", "sneakers"]
    /// Places that are also things when a noun follows: china plates, jordan shoes.
    private static let alsoThings: Set<String> = ["china", "jordan", "guinea", "turkey", "panama", "cologne"]
    private static let wares: Set<String> = ["plate", "plates", "cup", "cups", "bowl", "bowls", "doll", "dolls", "cabinet", "shoes", "sneakers", "jersey", "pig", "pigs", "fowl", "hat", "hats", "bottle", "sandwich", "dinner", "leg"]
    private static let things: Set<String> = ["bulldog", "bulldogs", "shepherd", "shepherds", "terrier", "terriers", "husky", "huskies", "greyhound", "spaniel", "mastiff", "setter", "pointer", "collie", "shorthair", "cat", "cats", "dog", "dogs", "fries", "toast", "press", "pastry", "pastries", "bread", "pizza", "pasta", "coffee", "breakfast", "food", "cuisine", "restaurant", "garden", "maple", "flag", "ivy", "muffin", "doors", "windows", "guitar", "rug", "porcelain", "tea"]

    private static func isKnown(_ word: String) -> Bool {
        word.count < 5 || word.contains(" ") || colors[word] != nil || lights[word] != nil || weathers[word] != nil || people.contains(word) || filler.contains(word) || small.contains(word)
            || times.contains { $0.0 == word } || months.contains(word) || seasons.contains { $0.name == word }
    }

    private static func season(_ months: Set<Int>, year: Int, calendar: Calendar) -> DateInterval? {
        let first = months.contains(12) ? 12 : months.min() ?? 1
        guard let start = calendar.date(from: DateComponents(year: year, month: first, day: 1)), let end = calendar.date(byAdding: .month, value: 3, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// The first words in `all` that mean some days, and which days.
    private static func days(_ all: String, now: Date, calendar: Calendar) -> (String, DateInterval)? {
        let today = calendar.startOfDay(for: now), end = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        func back(_ part: Calendar.Component, _ n: Int, from date: Date) -> Date { calendar.date(byAdding: part, value: -n, to: date) ?? date }
        func whole(_ part: Calendar.Component, _ n: Int) -> DateInterval? { calendar.dateInterval(of: part, for: back(part, n, from: now)) }
        // The last Saturday that has begun, and the one before it if today is part of that weekend.
        let weekday = calendar.component(.weekday, from: today), sinceSaturday = weekday % 7
        let saturday = back(.day, sinceSaturday, from: today), isWeekend = sinceSaturday < 2
        func weekend(_ start: Date) -> DateInterval { DateInterval(start: start, end: calendar.date(byAdding: .day, value: 2, to: start) ?? start) }
        let fixed: [(String, DateInterval?)] = [
            ("today", DateInterval(start: today, end: end)), ("tonight", DateInterval(start: today, end: end)), ("yesterday", DateInterval(start: back(.day, 1, from: today), end: today)), ("last night", DateInterval(start: back(.day, 1, from: today), end: today)),
            ("this weekend", weekend(saturday)), ("last weekend", weekend(isWeekend ? back(.day, 7, from: saturday) : saturday)), ("this week", whole(.weekOfYear, 0)), ("last week", whole(.weekOfYear, 1)),
            ("this month", whole(.month, 0)), ("last month", whole(.month, 1)), ("recent", DateInterval(start: back(.day, 30, from: today), end: end)), ("recently", DateInterval(start: back(.day, 30, from: today), end: end)), ("latest", DateInterval(start: back(.day, 30, from: today), end: end)),
        ]
        // "3 days ago".
        let typed = all.split(separator: " ").map(String.init), many = ["a": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6]
        if let i = typed.firstIndex(of: "ago"), i >= 2, let n = Int(typed[i - 2]) ?? many[typed[i - 2]], (1...60).contains(n) {
            let parts: [String: Calendar.Component] = ["day": .day, "days": .day, "week": .weekOfYear, "weeks": .weekOfYear, "month": .month, "months": .month, "year": .year, "years": .year]
            if let part = parts[typed[i - 1]], let one = whole(part, n) { return (typed[i - 2...i].joined(separator: " "), one) }
        }
        for (phrase, days) in fixed where all.contains(" \(phrase) ") { if let days { return (phrase, days) } }
        // "Past 10 days", "last two weeks".
        let words = all.split(separator: " ").map(String.init), counts = ["two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "few": 3]
        for i in words.indices where i + 2 < words.count && ["last", "past"].contains(words[i]) {
            guard let n = Int(words[i + 1]) ?? counts[words[i + 1]], (1...60).contains(n) else { continue }
            let part: Calendar.Component
            switch words[i + 2] {
            case "day", "days": part = .day
            case "week", "weeks": part = .weekOfYear
            case "month", "months": part = .month
            case "year", "years": part = .year
            default: continue
            }
            return (words[i...i + 2].joined(separator: " "), DateInterval(start: back(part, n, from: today), end: end))
        }
        return nil
    }

    /// Only the place and the dates, to know which photos are worth looking at first.
    public var facts: Wish {
        var w = Wish("")
        w.places = places
        w.months = months
        w.years = years
        w.span = span
        return w
    }

    /// The phrase model decides whenever something has to be in the picture. Colors and light alone are measured better.
    public var needsPhrase: Bool { !phrase.isEmpty && (!subjects.isEmpty || !weather.isEmpty) }

    /// Time and look words stay, because "city at night" isn't just a city. Leading and trailing small words go.
    private static let keep: Set<String> = ["sunset", "sunrise", "dawn", "dusk", "night", "nights", "golden", "hour", "black", "and", "white", "monochrome"]
    private static let small: Set<String> = ["the", "a", "an", "and", "or", "of", "in", "at", "on", "with", "from", "for", "to", "by", "near", "around", "my", "our", "some", "all", "only", "just", "me", "us", "show", "make", "give", "find", "want", "i", "please", "last", "this", "during", "taken", "past", "since"]
    private static let padding: Set<String> = ["photo", "photos", "picture", "pictures", "pics", "pic", "shots", "shot", "images", "image", "set", "post", "carousel", "instagram", "vibe", "vibes", "aesthetic", "feel", "trip", "vacation", "holiday"]

    private static func phrase(from typed: [String], without gone: Set<String>, places: [NamedPlace]) -> String {
        let named = Set(places.flatMap { $0.name.lowercased().split(separator: " ").map(String.init) })
        var words = typed.filter { !gone.contains($0) && !padding.contains($0) && !named.contains($0) && Int($0) == nil }
        while let first = words.first, small.contains(first) { words.removeFirst() }
        while let last = words.last, small.contains(last) { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// 0 to 1 from how much closer a photo is to the phrase than to ordinary descriptions. On 1,000 labeled photos, most
    /// real matches were 0.08 or more apart, and 99 in 100 wrong ones were less. See tools/model/build.py.
    public static func match(_ margin: Float) -> Float { min(max((margin - 0.035) / 0.075, 0), 1) }

    /// What was understood, to show before a set is made.
    public var summary: [String] {
        var all: [String] = subjects
        all += weather.map { $0.rawValue }
        all += colors
        for l in light { all.append(l == .mono ? "black and white" : l == .contrast ? "high contrast" : l.rawValue) }
        if let timeName { all.append(timeName) }
        if let monthName { all.append(monthName) }
        if let spanName { all.append(spanName) }
        all += years.sorted().map { String($0) }
        all += places.map { "in " + $0.name }
        all += avoided.map { "no " + $0 }
        return all
    }

    /// 0 to 1, or nil when nothing was asked for. `meanings` says how well each of Vision's labels fits each subject word.
    /// `match` is how well the phrase model says it fits, when it has seen the photo, and `against` how well what was ruled out does.
    public func score(_ photo: PhotoTraits, spot: Spot? = nil, match: Float? = nil, against: Float? = nil, meanings: [String: [String: Float]], calendar: Calendar = .current) -> Float? {
        guard !isEmpty else { return nil }
        var total: Float = 0, weight: Float = 0
        func add(_ value: Float, _ w: Float) { total += min(max(value, 0), 1) * w; weight += w }
        // Places and dates are facts, so a photo from another time doesn't fit at all.
        if !places.isEmpty {
            guard let spot, places.contains(where: { $0.contains(spot) }) else { return 0 }
        }
        if let span {
            guard let date = photo.date, date >= span.start, date < span.end else { return 0 }
        }
        if !avoided.isEmpty {
            if against ?? 0 > 0.4 { return 0 }
            if let spot, notPlaces.contains(where: { $0.contains(spot) }) { return 0 }
            if notLight.contains(where: { Self.fit($0, photo.grade) > 0.6 }) || notColors.contains(where: { Self.fit($0, photo.palette) > 0.5 }) { return 0 }
            if let date = photo.date, !notHours.isEmpty || !notMonths.isEmpty || !notYears.isEmpty {
                let parts = calendar.dateComponents([.hour, .month, .year], from: date)
                if notYears.contains(parts.year ?? -1) { return 0 }
                if notHours.contains(parts.hour ?? -1) || notMonths.contains(parts.month ?? -1) { return 0 }
            }
            for word in ruledOut.flatMap({ $0.split(separator: " ").map(String.init) }) {
                if photo.labels.contains(where: { meanings[word]?[$0] ?? 0 > 0.7 || $0 == word }) { return 0 }
                if Self.people.contains(word), photo.faces > 0 || photo.labels.contains(where: ["people", "adult", "child", "crowd"].contains) { return 0 }
            }
        }
        if !months.isEmpty || !years.isEmpty {
            guard let date = photo.date else { return 0 }
            let parts = calendar.dateComponents([.year, .month], from: date)
            if !months.isEmpty, !months.contains(parts.month ?? 0) { return 0 }
            if !years.isEmpty, !years.contains(parts.year ?? 0) { return 0 }
        }
        if !hours.isEmpty {
            guard let date = photo.date else { return 0 }
            add(hours.contains(calendar.component(.hour, from: date)) ? 1 : 0, subjects.isEmpty ? 0.7 : 0.4)
        }
        // With a subject, how it looks only helps to choose between photos of it.
        let look: Float = subjects.isEmpty ? 1 : 0.5
        for l in light { add(Self.fit(l, photo.grade), look) }
        for w in weather where match == nil || subjects.isEmpty {
            let seen = max(photo.labels.contains(where: w.labels.contains) ? 1 : Self.fit(w, photo.grade) * 0.5, match ?? 0)
            add(seen, 1.6)
        }
        for name in colors { add(Self.fit(name, photo.palette), look) }
        // What's in the photo matters most. The phrase model reads it all at once, and a label that says the same helps.
        if let match, !subjects.isEmpty {
            let named = subjects.map { word in photo.labels.map { meanings[word]?[$0] ?? 0 }.max() ?? 0 }
            let labeled = named.reduce(0, +) / Float(named.count)
            add(max(match, min(1, labeled * 0.75 + match * 0.5)), 2.4)
        } else {
        for word in subjects {
            let known = meanings[word] ?? [:]
            var best = photo.labels.map { known[$0] ?? 0 }.max() ?? 0
            if Self.people.contains(word), photo.faces > 0 { best = 1 }
            add(best, 1.6)
        }
        }
        return weight > 0 ? total / weight : 1 // only a place or a time was asked for
    }

    /// How sure it is that the photo shows the subject, 0 to 1. Either model is enough.
    public func evidence(_ photo: PhotoTraits, match: Float?, meanings: [String: [String: Float]]) -> Float {
        let named = subjects.map { word in photo.labels.map { meanings[word]?[$0] ?? 0 }.max() ?? 0 }.max() ?? 0
        return max(match ?? 0, named > 0.75 || (wantsPeople && photo.faces > 0) ? 1 : 0)
    }
    /// Even things that aren't there get 0.55 from some photo in a thousand. Three this sure are rarely a mistake.
    public static let sure: Float = 0.667

    private static func fit(_ weather: Weather, _ g: Grade) -> Float {
        if g.isBlackAndWhite { return 0.3 }
        let gray = (fit(.muted, g) + fit(.cool, g) + min(max((0.85 - g.white) / 0.25, 0), 1)) / 3
        switch weather {
        case .rainy, .stormy: return gray
        case .cloudy: return (gray + fit(.soft, g)) / 2
        case .foggy: return (fit(.soft, g) + fit(.faded, g) + fit(.muted, g)) / 3
        case .snowy: return fit(.bright, g) * fit(.muted, g)
        case .sunny: return (fit(.bright, g) + fit(.warm, g) + fit(.vivid, g)) / 3
        }
    }

    private static func fit(_ light: Light, _ g: Grade) -> Float {
        /// 0 at `low`, 1 at `high`, and the other way around when high is smaller.
        func ramp(_ v: Float, _ low: Float, _ high: Float) -> Float { min(max((v - low) / (high - low), 0), 1) }
        switch light {
        case .dark: return ramp(g.middle, 0.6, 0.35)
        case .bright: return ramp(g.middle, 0.55, 0.78)
        case .moody: return (ramp(g.middle, 0.68, 0.42) + ramp(g.chroma, 0.12, 0.05)) / 2
        case .soft: return (ramp(g.contrast, 0.28, 0.16) + ramp(g.chroma, 0.13, 0.07)) / 2
        case .vivid: return ramp(g.chroma, 0.05, 0.12)
        case .muted: return g.isBlackAndWhite ? 0.3 : ramp(g.chroma, 0.1, 0.045)
        case .faded: return (ramp(g.black, 0.15, 0.32) + ramp(g.contrast, 0.27, 0.17)) / 2
        case .contrast: return ramp(g.contrast, 0.17, 0.28)
        case .warm: return ramp(g.warmth, 0, 0.07)
        case .cool: return ramp(g.warmth, 0.01, -0.05)
        case .mono: return g.isBlackAndWhite ? 1 : 0
        }
    }

    /// The share of the photo in that color. A third of it is plenty.
    private static func fit(_ name: String, _ palette: [Swatch]) -> Float {
        let share = palette.reduce(Float(0)) { $0 + (isColor(name, $1.color) ? $1.weight : 0) }
        return min(share / 0.33, 1)
    }

    static func isColor(_ name: String, _ c: Lab) -> Bool {
        let hue = c.hue, colorful = c.chroma > 0.035
        switch name {
        case "black": return c.l < 0.28 && c.chroma < 0.05
        case "white": return c.l > 0.88 && c.chroma < 0.04
        case "gray": return c.chroma < 0.03 && (0.3...0.88).contains(c.l)
        case "red": return colorful && (hue < 40 || hue > 350) && c.l < 0.75
        case "pink": return colorful && (hue < 35 || hue > 325) && c.l > 0.6
        case "orange": return colorful && (40..<78).contains(hue) && c.l > 0.5
        case "brown": return c.chroma > 0.025 && (35..<95).contains(hue) && c.l < 0.58
        case "beige": return (0.015..<0.09).contains(c.chroma) && (45..<110).contains(hue) && c.l > 0.7
        case "yellow": return colorful && (78..<115).contains(hue) && c.l > 0.6
        case "green": return c.chroma > 0.025 && (115..<175).contains(hue)
        case "teal": return colorful && (175..<225).contains(hue)
        case "blue": return colorful && (215..<285).contains(hue)
        case "purple": return colorful && (285..<335).contains(hue)
        default: return false
        }
    }

    private static let colors: [String: String] = [
        "black": "black", "white": "white", "gray": "gray", "grey": "gray", "silver": "gray", "red": "red", "crimson": "red", "burgundy": "red", "pink": "pink", "blush": "pink", "rose": "pink",
        "orange": "orange", "terracotta": "orange", "rust": "orange", "amber": "orange", "peach": "orange", "brown": "brown", "earthy": "brown", "earth": "brown", "beige": "beige", "cream": "beige", "sand": "beige", "tan": "beige", "neutral": "beige",
        "yellow": "yellow", "gold": "yellow", "green": "green", "olive": "green", "sage": "green", "teal": "teal", "turquoise": "teal", "cyan": "teal", "blue": "blue", "navy": "blue", "purple": "purple", "violet": "purple", "lilac": "purple", "lavender": "purple",
    ]
    private static let lights: [String: Light] = [
        "dark": .dark, "dim": .dark, "shadowy": .dark, "bright": .bright, "light": .bright, "airy": .bright, "moody": .moody, "gloomy": .moody, "dramatic": .contrast, "soft": .soft, "dreamy": .soft, "gentle": .soft, "calm": .soft,
        "vivid": .vivid, "colorful": .vivid, "colourful": .vivid, "vibrant": .vivid, "bold": .vivid, "muted": .muted, "minimal": .muted, "subtle": .muted, "faded": .faded, "film": .faded, "vintage": .faded, "retro": .faded,
        "contrast": .contrast, "contrasty": .contrast, "punchy": .contrast, "warm": .warm, "golden": .warm, "cozy": .warm, "cool": .cool, "cold": .cool, "icy": .cool, "mono": .mono, "bw": .mono,
    ]
    private static let weathers: [String: Weather] = [
        "rain": .rainy, "rainy": .rainy, "raining": .rainy, "rainfall": .rainy, "wet": .rainy, "drizzle": .rainy, "drizzly": .rainy, "storm": .stormy, "stormy": .stormy, "thunder": .stormy, "cloudy": .cloudy, "overcast": .cloudy, "clouds": .cloudy,
        "fog": .foggy, "foggy": .foggy, "mist": .foggy, "misty": .foggy, "hazy": .foggy, "snow": .snowy, "snowy": .snowy, "sunny": .sunny, "sunshine": .sunny,
    ]
    private static let times: [(String, String, Set<Int>)] = [
        ("golden hour", "golden hour", [6, 7, 17, 18, 19, 20]), ("sunrise", "sunrise", [5, 6, 7]), ("dawn", "dawn", [4, 5, 6, 7]), ("sunset", "sunset", [17, 18, 19, 20, 21]), ("dusk", "dusk", [18, 19, 20, 21]),
        ("morning", "morning", [5, 6, 7, 8, 9, 10, 11]), ("afternoon", "afternoon", [12, 13, 14, 15, 16, 17]), ("evening", "evening", [17, 18, 19, 20, 21, 22]), ("night", "night", [20, 21, 22, 23, 0, 1, 2, 3, 4]), ("nights", "night", [20, 21, 22, 23, 0, 1, 2, 3, 4]),
    ]
    private static let seasons: [(name: String, months: Set<Int>)] = [("spring", [3, 4, 5]), ("summer", [6, 7, 8]), ("fall", [9, 10, 11]), ("autumn", [9, 10, 11]), ("winter", [12, 1, 2])]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    static let people: Set<String> = ["people", "person", "portrait", "portraits", "selfie", "selfies", "friends", "family", "faces", "face", "me", "us"]
    private static let filler: Set<String> = [
        "the", "and", "with", "from", "for", "that", "this", "some", "photo", "photos", "picture", "pictures", "pics", "shots", "shot", "images", "image", "set", "vibe", "vibes", "vibey", "feel", "feeling", "look", "looks", "looking", "aesthetic", "mood",
        "style", "tone", "tones", "toned", "color", "colors", "colour", "colours", "like", "want", "give", "make", "post", "carousel", "instagram", "where", "when", "are", "have", "has", "very", "really", "kind", "type", "lots", "all", "only", "just", "not", "nice", "good", "best", "cool-looking",
        "last", "hour", "time", "taken", "please", "something", "mostly", "high", "low", "but", "into", "over", "about", "around", "near", "one", "two", "any", "more", "in", "at", "on", "to", "day", "days", "trip", "trips", "travel", "vacation", "holiday", "weather", "while", "during", "ago", "past", "recent", "top", "beautiful", "pretty", "great", "favorite", "favourite", "favorites",
    ]
}
