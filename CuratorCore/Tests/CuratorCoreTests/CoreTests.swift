import XCTest
@testable import CuratorCore

final class CoreTests: XCTestCase {
    // MARK: Made-up photos

    /// A picture with a range of brightness around one color.
    func pixels(_ red: Float, _ green: Float, _ blue: Float, lift: Float = 0) -> [Lab] {
        (0..<400).map { i in
            let k = lift + (1 - lift) * Float(i) / 400
            return Lab(red: red * k, green: green * k, blue: blue * k)
        }
    }

    func photo(_ id: String, _ colors: [Lab], day: Double = 0, content: [Float]? = nil, quality: Float = 0.3, utility: Bool = false, labels: [String] = []) -> PhotoTraits {
        PhotoTraits(id: id, date: Date(timeIntervalSince1970: 1_700_000_000 + day * 86400), aspect: 0.75, palette: Palette.extract(from: colors), grade: Grade(pixels: colors),
                    content: content.flatMap { ContentPrint($0) }, labels: labels, quality: quality, isUtility: utility, faces: 0)
    }

    /// A different direction for every number, so no two photos show the same thing.
    func subject(_ n: Int, noise: Float = 0) -> [Float] {
        var dice = Dice(seed: UInt64(n + 1))
        for _ in 0..<5 { _ = dice.next() }
        return (0..<64).map { i in Float(Int64(dice.next() % 2000)) / 1000 - 1 + (i % 7 == 0 ? noise : 0) }
    }

    /// Ten orange, ten blue, and ten black and white photos.
    func library() -> [PhotoTraits] {
        (0..<10).flatMap { i -> [PhotoTraits] in
            let t = Float(i) * 0.008
            return [
                photo("warm\(i)", pixels(0.95, 0.55 + t, 0.2), day: Double(i * 9), content: subject(i)),
                photo("cool\(i)", pixels(0.15, 0.4 + t, 0.9), day: Double(i * 9 + 3), content: subject(100 + i)),
                photo("mono\(i)", pixels(0.8 + t, 0.8 + t, 0.8 + t), day: Double(i * 9 + 6), content: subject(200 + i)),
            ]
        }
    }

    // MARK: Color

    func testColorsSurviveTheRoundTrip() {
        for (r, g, b) in [(0, 0, 0), (1, 1, 1), (0.2, 0.5, 0.8), (1, 0, 0), (0.9, 0.7, 0.1)] as [(Float, Float, Float)] {
            let out = Lab(red: r, green: g, blue: b).rgb
            XCTAssertEqual(out.red, r, accuracy: 0.004)
            XCTAssertEqual(out.green, g, accuracy: 0.004)
            XCTAssertEqual(out.blue, b, accuracy: 0.004)
        }
    }

    func testPaletteFindsTheColorsAndTheirShares() {
        let red = Lab(red: 0.8, green: 0.1, blue: 0.1), blue = Lab(red: 0.1, green: 0.2, blue: 0.8)
        let found = Palette.extract(from: Array(repeating: red, count: 300) + Array(repeating: blue, count: 100))
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].weight, 0.75, accuracy: 0.01)
        XCTAssertLessThan(found[0].color.distance(to: red), 0.01)
        XCTAssertLessThan(found[1].color.distance(to: blue), 0.01)
    }

    func testColorNames() {
        XCTAssertEqual(Words.name(of: Lab(red: 0, green: 0, blue: 0)), "Black")
        XCTAssertEqual(Words.name(of: Lab(red: 1, green: 1, blue: 1)), "White")
        XCTAssertEqual(Words.name(of: Lab(red: 0.08, green: 0.12, blue: 0.35)), "Navy")
        XCTAssertEqual(Words.name(of: Lab(red: 0.9, green: 0.6, blue: 0.1)), "Amber")
        XCTAssertEqual(Words.name(of: Lab(red: 0.1, green: 0.65, blue: 0.2)), "Green")
    }

    // MARK: Edits

    func testTheSameEditIsCloserThanTheSameColor() {
        let faded = photo("a", pixels(0.7, 0.6, 0.5, lift: 0.45)), fadedBlue = photo("b", pixels(0.55, 0.6, 0.7, lift: 0.45)), deep = photo("c", pixels(0.95, 0.5, 0.15))
        XCTAssertGreaterThan(Similarity.edit(faded, fadedBlue), Similarity.edit(faded, deep))
    }

    func testBlackAndWhiteNeverMixesWithColor() {
        let all = library()
        XCTAssertTrue(all.first { $0.id == "mono0" }!.grade.isBlackAndWhite)
        XCTAssertEqual(Similarity.score(all.first { $0.id == "mono0" }!, all.first { $0.id == "warm0" }!, lens: .blend), 0)
    }

    func testCopyingALookIsPlainToSeeAndRuinsNothing() {
        let looks = [pixels(0.9, 0.6, 0.3), pixels(0.4, 0.6, 0.9), pixels(0.7, 0.6, 0.5, lift: 0.45), pixels(0.2, 0.15, 0.4), pixels(0.8, 0.8, 0.8)]
        for (i, x) in looks.enumerated() {
            for (j, y) in looks.enumerated() where i != j {
                let own = Grade(pixels: x), goal = Grade(pixels: y), shift = GradeShift(from: own, to: goal, strength: 1)
                let out = x.map(shift.apply), change = zip(x, out).reduce(Float(0)) { $0 + $1.0.distance(to: $1.1) } / Float(x.count)
                XCTAssertGreaterThan(change, 0.04, "\(i) to \(j) can't be seen")
                if !own.isBlackAndWhite { XCTAssertLessThan(Grade(pixels: out).distance(to: goal), own.distance(to: goal) * 0.8, "\(i) to \(j)") } // those only take the light
                // Brighter stays brighter, and nothing leaves the range.
                let ramp = (0...200).map { shift.apply(Lab(l: Float($0) / 200, a: 0, b: 0)).l }
                for (p, q) in zip(ramp, ramp.dropFirst()) { XCTAssertGreaterThanOrEqual(q, p - 0.0001, "\(i) to \(j)") }
                XCTAssertTrue(ramp.allSatisfy { (0...1).contains($0) })
                if own.isBlackAndWhite || goal.isBlackAndWhite { XCTAssertTrue(out.allSatisfy { $0.chroma < 0.012 }) }
            }
        }
        let own = Grade(pixels: looks[0])
        XCTAssertLessThan(GradeShift(from: own, to: Grade(pixels: looks[1]), strength: 0).apply(looks[0][200]).distance(to: looks[0][200]), 0.0001)
        // Its own look changes nothing.
        for c in looks[0].dropFirst(20) { XCTAssertLessThan(GradeShift(from: own, to: own, strength: 1).apply(c).distance(to: c), 0.03) }
    }

    func testCubeKeepsColorsInPlaceAtZeroStrength() {
        let own = Grade(pixels: pixels(0.5, 0.5, 0.9))
        let cube = Styling(shift: GradeShift(from: own, to: Grade(pixels: pixels(0.9, 0.5, 0.2)), strength: 0), look: Look()).cube(size: 4)
        XCTAssertEqual(cube.count, 4 * 4 * 4 * 4)
        let second: [Float] = [1.0 / 3, 0, 0, 1] // red changes first
        assertClose(Array(cube[4..<8]), second, accuracy: 0.01)
    }

    // MARK: Sets

    func testEverySetKeepsToOneLook() {
        let builder = SetBuilder(photos: library())
        for lens in [Lens.blend, .color, .edit] {
            for roll in 1...6 {
                let set = builder.build(SetRequest(lens: lens, count: 6, roll: UInt64(roll)))
                XCTAssertEqual(set?.ids.count, 6, "\(lens) \(roll)")
                XCTAssertEqual(Set(set!.ids.map { $0.prefix(4) }).count, 1, "\(lens) mixed \(set!.ids)")
                XCTAssertEqual(Set(set!.ids).count, 6)
            }
        }
    }

    func testASetIsNeverPaddedWithPhotosThatDontMatch() {
        let builder = SetBuilder(photos: library())
        for lens in [Lens.blend, .color, .edit] {
            let set = builder.build(SetRequest(lens: lens, count: 18))!
            XCTAssertLessThanOrEqual(set.ids.count, 10, "\(lens)")
            XCTAssertEqual(Set(set.ids.map { $0.prefix(4) }).count, 1, "\(lens) mixed \(set.ids)")
        }
    }

    func testHueDecidesMoreThanLightness() {
        let orange = photo("a", pixels(0.9, 0.55, 0.25)), pale = photo("b", pixels(0.98, 0.7, 0.42)), green = photo("c", pixels(0.45, 0.68, 0.4))
        XCTAssertGreaterThan(Similarity.color(orange, pale), 0.5)
        XCTAssertLessThan(Similarity.color(orange, green), 0.35)
    }

    func testANewSetIsNotTheLastOneAgain() {
        let builder = SetBuilder(photos: library())
        let first = Set(builder.build(SetRequest(lens: .blend, count: 6))!.ids)
        let second = Set(builder.build(SetRequest(lens: .blend, count: 6, earlier: [first], roll: 2))!.ids)
        XCTAssertLessThanOrEqual(first.intersection(second).count, 2)
    }

    func testStartingFromAPhotoKeepsItAndMatchesIt() {
        let set = SetBuilder(photos: library()).build(SetRequest(lens: .color, count: 5, seed: "cool4"))!
        XCTAssertTrue(set.ids.contains("cool4"))
        XCTAssertTrue(set.ids.allSatisfy { $0.hasPrefix("cool") })
    }

    func testPostedPhotosAndReceiptsStayOut() {
        var all = library()
        all.append(photo("receipt", pixels(0.95, 0.55, 0.2), content: subject(999), quality: 0.9, utility: true))
        let out: Set<String> = ["warm0", "warm1", "warm2"]
        for roll in 1...6 {
            let set = SetBuilder(photos: all).build(SetRequest(lens: .color, count: 7, excluded: out, roll: UInt64(roll)))!
            XCTAssertTrue(out.union(["receipt"]).isDisjoint(with: set.ids))
        }
    }

    func testBurstsGiveOnePhotoTheBestOne() {
        var all = library()
        for i in 0..<5 {
            all.append(photo("burst\(i)", pixels(0.95, 0.56, 0.2), day: 200 + Double(i) / 86400, content: subject(500, noise: Float(i) * 0.02), quality: i == 3 ? 0.8 : 0.5))
        }
        let left = SetBuilder(photos: all).usable(excluding: []).map(\.id).filter { $0.hasPrefix("burst") }
        XCTAssertEqual(left, ["burst3"])
    }

    func testAMomentStaysInItsDay() {
        var all = library()
        for i in 0..<5 { all.append(photo("trip\(i)", pixels(0.3 + Float(i) * 0.1, 0.5, 0.5), day: 400 + Double(i) * 0.1, content: subject(600 + i))) }
        let set = SetBuilder(photos: all).build(SetRequest(lens: .moment, count: 5))!
        XCTAssertTrue(set.ids.allSatisfy { $0.hasPrefix("trip") })
    }

    func testAFeedPullsSetsTowardIt() {
        let all = library()
        let feed = [photo("posted", pixels(0.15, 0.42, 0.9), content: subject(800))]
        for roll in 1...5 {
            let set = SetBuilder(photos: all).build(SetRequest(lens: .blend, count: 5, feed: feed, roll: UInt64(roll)))!
            XCTAssertTrue(set.ids.allSatisfy { $0.hasPrefix("cool") })
        }
    }

    func testTooFewPhotosGiveNothing() {
        XCTAssertNil(SetBuilder(photos: []).build(SetRequest(lens: .blend, count: 5)))
        XCTAssertNil(SetBuilder(photos: Array(library().prefix(2))).build(SetRequest(lens: .blend, count: 5)))
        XCTAssertNil(SetBuilder(photos: library()).build(SetRequest(lens: .blend, count: 5, seed: "gone")))
    }

    func testSwapsMatchAndAreNew() {
        let builder = SetBuilder(photos: library())
        let ids = ["warm0", "warm1", "warm2", "warm3"]
        let found = builder.alternatives(for: "warm1", in: ids, lens: .color, excluded: ["warm9"]).map(\.id)
        XCTAssertEqual(found.count, 5)
        XCTAssertTrue(found.allSatisfy { $0.hasPrefix("warm") }, "\(found)") // nothing blue, nothing black and white
        XCTAssertTrue(Set(found).isDisjoint(with: ids + ["warm9"]))
    }

    func testTheOrderStartsStrongAndFlows() {
        let ramp = (0..<8).map { i in photo("p\(i)", pixels(0.2 + Float(i) * 0.1, 0.4, 0.5), quality: i == 0 ? 0.9 : 0.1) }
        let order = Sequencer.order([ramp[0], ramp[5], ramp[2], ramp[7], ramp[1], ramp[4], ramp[6], ramp[3]]).map(\.id)
        XCTAssertEqual(order, (0..<8).map { "p\($0)" })
    }

    func testBigLibrariesAreFast() {
        let all = (0..<5000).map { i in
            photo("n\(i)", (0..<40).map { k in Lab(l: Float(k) / 40, a: sinf(Float(i)) * 0.1, b: cosf(Float(i) * 1.7) * 0.1) }, day: Double(i) / 3, content: subject(i))
        }
        let start = Date()
        XCTAssertNotNil(SetBuilder(photos: all).build(SetRequest(lens: .blend, count: 10)))
        XCTAssertLessThan(Date().timeIntervalSince(start), 20) // not optimized here; the app's build is many times faster
    }

    // MARK: Scanning

    func testSetsWorkBeforeTheModelsHaveRun() {
        let quick = library().map { full -> PhotoTraits in
            var t = full
            t.content = nil; t.level = 0; t.quality = 0
            return t
        }
        for lens in [Lens.blend, .color, .edit] {
            let set = SetBuilder(photos: quick).build(SetRequest(lens: lens, count: 6))
            XCTAssertEqual(Set((set?.ids ?? []).map { $0.prefix(4) }).count, 1, "\(lens)")
        }
        XCTAssertNil(SetBuilder(photos: quick).build(SetRequest(lens: .subject, count: 6)))
    }

    func testShotsSecondsApartShareOneJudgment() {
        var a = photo("a", pixels(0.9, 0.5, 0.2), day: 1, content: subject(1), quality: 0.6)
        a.level = 1
        var b = PhotoTraits(look: pixels(0.9, 0.5, 0.2), id: "b", date: a.date!.addingTimeInterval(1), aspect: 0.75, modified: nil)
        XCTAssertFalse(b.isJudged)
        XCTAssertTrue(b.isTwin(of: a))
        b.copyJudgment(of: a)
        XCTAssertTrue(b.isJudged); XCTAssertFalse(b.isDetailed)
        XCTAssertLessThan(b.quality, a.quality)
        XCTAssertFalse(PhotoTraits(look: pixels(0.2, 0.5, 0.9), id: "c", date: a.date, aspect: 0.75, modified: nil).isTwin(of: a))
        XCTAssertFalse(PhotoTraits(look: pixels(0.9, 0.5, 0.2), id: "d", date: a.date!.addingTimeInterval(60), aspect: 0.75, modified: nil).isTwin(of: a))
    }

    func testTheLogKeepsEverythingThroughACrash() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = TraitLog(file: folder.appendingPathComponent("traits.log"))
        XCTAssertTrue(log.load().traits.isEmpty)
        let all = library()
        try log.add(Array(all[0..<10])); try log.add(Array(all[10..<20]))
        var changed = all[0]
        changed.quality = 0.9
        try log.add([changed])
        var found = log.load()
        XCTAssertEqual(found.traits.count, 20); XCTAssertEqual(found.written, 21)
        XCTAssertEqual(found.traits[changed.id]?.quality, 0.9)
        // The app is closed in the middle of writing.
        try log.add(Array(all[20..<30]))
        let whole = try Data(contentsOf: log.file)
        try whole.prefix(whole.count - 50).write(to: log.file)
        found = log.load()
        XCTAssertEqual(found.traits.count, 20)
        try log.rewrite(Array(found.traits.values)); try log.add(Array(all[20..<30]))
        XCTAssertEqual(log.load().traits.count, 30)
    }

    func testMeasurementsFromTheFirstVersionStillLoad() throws {
        // Before levels, every photo had everything.
        let old = try JSONEncoder().encode(library()[0])
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("level"))
        XCTAssertTrue(try JSONDecoder().decode(PhotoTraits.self, from: old).isDetailed)
    }

    func testScanningStartsNewThenFavoritesThenEverywhere() {
        let ids = (0..<1000).map(String.init)
        let order = ScanOrder.order(ids, favorites: ["700", "5"], newest: 10)
        XCTAssertEqual(Set(order), Set(ids)); XCTAssertEqual(order.count, 1000)
        XCTAssertEqual(Array(order.prefix(11)), ids.prefix(10) + ["700"])
        let early = order[11..<40].compactMap { Int($0) }
        XCTAssertGreaterThan(early.max()!, 900)
        XCTAssertLessThan(early.min()!, 150)
        XCTAssertEqual(ScanOrder.order([], favorites: []), [])
    }

    func testTripsAreFoundAwayFromHome() {
        func day(_ d: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + d * 86400) }
        var all = (0..<40).map { Place(id: "home\($0)", date: day(Double($0) * 3), latitude: 40.7, longitude: -74) }
        all += (0..<12).map { Place(id: "rome\($0)", date: day(50.2 + Double($0) * 0.1), latitude: 41.9, longitude: 12.5) }
        all += (0..<9).map { Place(id: "paris\($0)", date: day(80.2 + Double($0) * 0.05), latitude: 48.9, longitude: 2.35) }
        all += (0..<3).map { Place(id: "few\($0)", date: day(100.2 + Double($0) * 0.1), latitude: 34, longitude: -118) }
        let trips = Trips.find(all)
        XCTAssertEqual(trips.map { $0.ids.count }, [9, 12])
        XCTAssertTrue(trips[1].ids.allSatisfy { $0.hasPrefix("rome") })
        XCTAssertEqual(trips[1].distance, 6900, accuracy: 100)
        XCTAssertTrue(Trips.find([]).isEmpty)
    }

    // MARK: Asking in words

    var newYork: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    func wish(_ text: String) -> Wish { Wish(text, now: newYork.date(from: DateComponents(year: 2027, month: 1, day: 1))!, calendar: newYork) }

    func testWishesAreUnderstood() {
        let a = wish("Moody beach photos at sunset, last summer")
        XCTAssertEqual(a.subjects, ["beach"]); XCTAssertEqual(a.light, [.moody]); XCTAssertTrue(a.hours.contains(19))
        XCTAssertEqual(a.span?.start, newYork.date(from: DateComponents(year: 2026, month: 6, day: 1)))
        let b = wish("black and white architecture")
        XCTAssertEqual(b.light, [.mono]); XCTAssertEqual(b.colors, []); XCTAssertEqual(b.subjects, ["architecture"])
        let c = wish("terracotta and sage tones, film look")
        XCTAssertEqual(c.colors, ["orange", "green"]); XCTAssertEqual(c.light, [.faded]); XCTAssertEqual(c.subjects, [])
        XCTAssertEqual(wish("June 2025").years, [2025]); XCTAssertEqual(wish("June 2025").months, [6])
        XCTAssertEqual(wish("golden hour").light, [.warm])
        XCTAssertTrue(wish("portraits of friends").wantsPeople)
        XCTAssertTrue(wish("  ").isEmpty); XCTAssertTrue(wish("nice photos with a good vibe").isEmpty)
        XCTAssertEqual(wish("dark blue nights").summary, ["blue", "dark", "night"])
    }

    func testAWishPicksPhotosThatFit() {
        var all = library()
        for i in all.indices { all[i].labels = all[i].id.hasPrefix("cool") ? ["ocean", "outdoor"] : all[i].id.hasPrefix("warm") ? ["food"] : ["building"] }
        let meanings: [String: [String: Float]] = ["sea": ["ocean": 0.9], "architecture": ["building": 0.9]]
        func set(_ text: String) -> BuiltSet? {
            let w = wish(text)
            let scores = Dictionary(uniqueKeysWithValues: all.map { ($0.id, w.score($0, meanings: meanings, calendar: newYork) ?? 0) })
            return SetBuilder(photos: all).build(SetRequest(lens: .blend, count: 6, wished: scores))
        }
        XCTAssertTrue(set("the sea")!.ids.allSatisfy { $0.hasPrefix("cool") })
        XCTAssertTrue(set("blue")!.ids.allSatisfy { $0.hasPrefix("cool") })
        XCTAssertTrue(set("warm orange")!.ids.allSatisfy { $0.hasPrefix("warm") })
        XCTAssertTrue(set("black and white architecture")!.ids.allSatisfy { $0.hasPrefix("mono") })
        // Asking again still works, and says so, so it isn't counted.
        let w = wish("black and white"), scores = Dictionary(uniqueKeysWithValues: all.map { ($0.id, w.score($0, meanings: [:]) ?? 0) })
        let first = Set(all.map(\.id).filter { $0.hasPrefix("mono") })
        let second = SetBuilder(photos: all).build(SetRequest(lens: .blend, count: 10, earlier: [first], wished: scores))
        XCTAssertEqual(second?.isRepeat, true)
        XCTAssertNil(set("giraffes"))
        XCTAssertNil(set("blue in 1999"))
    }

    // MARK: Places

    func at(_ latitude: Double, _ longitude: Double) -> Spot { Atlas.shared.spot(latitude: latitude, longitude: longitude)! }

    func testPlacesAreNamedWithoutTheInternet() {
        let atlas = Atlas.shared
        XCTAssertTrue(atlas.isLoaded)
        for (latitude, longitude, country) in [(48.8584, 2.2945, "France"), (41.8902, 12.4922, "Italy"), (40.758, -73.9855, "USA"), (51.5007, -0.1246, "UK"), (35.6586, 139.7454, "Japan"), (-33.8568, 151.2153, "Australia"), (38.7139, -9.1394, "Portugal"), (64.1466, -21.9426, "Iceland"),
                                              (43.7384, 7.4246, "Monaco"), (47.5596, 7.5886, "Switzerland"), (48.5734, 7.7521, "France"), (36.3932, 25.4615, "Greece")] {
            XCTAssertEqual(atlas.country(at(latitude, longitude)), country)
        }
        XCTAssertEqual(atlas.town(at(48.8584, 2.2945)), "Paris")
        XCTAssertNil(atlas.spot(latitude: -40, longitude: -130)) // the middle of the Pacific
        XCTAssertNil(atlas.spot(latitude: .nan, longitude: 0))
        XCTAssertEqual(atlas.name(for: (0..<20).map { at(48.85 + Double($0) * 0.002, 2.3) }), "Paris")
        XCTAssertEqual(atlas.name(for: [at(48.85, 2.3), at(43.3, 5.4), at(45.76, 4.84), at(47.2, -1.55)]), "France")
    }

    func testPlacesInWishes() {
        let paris = at(48.8584, 2.2945), lyon = at(45.76, 4.84), rome = at(41.89, 12.49), nyc = at(40.758, -73.98), florence = at(43.77, 11.25), nice = at(43.70, 7.26)
        func inside(_ text: String, _ spot: Spot, here: Set<Spot> = []) -> Bool {
            let w = Wish(text, here: here, calendar: newYork)
            return !w.places.isEmpty && w.places.contains { $0.contains(spot) }
        }
        XCTAssertEqual(wish("rainy europe").summary, ["rainy", "in Europe"])
        XCTAssertEqual(wish("rainy france").summary, ["rainy", "in France"])
        for spot in [paris, lyon, rome] { XCTAssertTrue(inside("rainy europe", spot)) }
        XCTAssertFalse(inside("rainy europe", nyc))
        XCTAssertTrue(inside("rainy France", lyon)); XCTAssertFalse(inside("rainy France", rome))
        XCTAssertTrue(inside("moody Paris", paris)); XCTAssertFalse(inside("moody Paris", lyon))
        XCTAssertFalse(inside("Paris, France at night", lyon)); XCTAssertTrue(inside("Paris, France at night", paris))
        XCTAssertTrue(inside("france and italy", rome)); XCTAssertTrue(inside("france and italy", lyon))
        XCTAssertTrue(inside("tuscany in spring", florence)); XCTAssertFalse(inside("tuscany in spring", rome))
        XCTAssertTrue(inside("firenze", florence)); XCTAssertTrue(inside("nyc street", nyc)); XCTAssertTrue(inside("New York", nyc))
        XCTAssertEqual(wish("italian food").phrase, "italian food"); XCTAssertEqual(wish("italian food").places, []) // at home, too
        // Ordinary words are only towns when they're meant to be.
        XCTAssertTrue(Wish("nice photos", here: [nice], calendar: newYork).isEmpty)
        XCTAssertTrue(inside("photos in Nice", nice, here: [nice]))
        for text in ["moody beach at sunset", "black and white architecture", "golden hour", "dog in the snow", "terracotta and sage tones, film look", "warm coffee morning", "dark blue nights", "portraits of friends", "green film look, last summer"] { XCTAssertEqual(wish(text).places, [], text) }
        XCTAssertEqual(wish("snowy day").weather, [.snowy])
    }

    func testRainInFrancePicksGrayPhotosInFrance() {
        let gray = (0..<400).map { Lab(l: 0.3 + Float($0) / 1000, a: -0.005, b: -0.02) }
        var all: [PhotoTraits] = [], spots: [String: Spot] = [:]
        for i in 0..<8 {
            for (name, colors, spot) in [("rainFR", gray, at(48.85, 2.3)), ("sunFR", pixels(0.98, 0.7, 0.3), at(43.3, 5.4)), ("rainUS", gray, at(40.7, -74)), ("sunUS", pixels(0.98, 0.7, 0.3), at(40.7, -74))] {
                all.append(photo("\(name)\(i)", colors, day: Double(i * 5), content: subject(i * 10 + name.count)))
                spots["\(name)\(i)"] = spot
            }
        }
        let w = wish("rainy france")
        XCTAssertTrue(w.isLoose)
        let scores = Dictionary(uniqueKeysWithValues: all.map { ($0.id, w.score($0, spot: spots[$0.id], meanings: [:], calendar: newYork) ?? 0) })
        var request = SetRequest(lens: .blend, count: 6, wished: scores)
        request.isLoose = true
        let set = SetBuilder(photos: all).build(request)
        XCTAssertTrue(set!.ids.allSatisfy { $0.hasPrefix("rainFR") }, "\(set!.ids)")
        // A storm beats gray light.
        all[0].labels = ["storm"]
        XCTAssertGreaterThan(w.score(all[0], spot: spots["rainFR0"], meanings: [:])!, scores["rainFR0"]!)
        // A place alone is enough.
        XCTAssertEqual(wish("france").score(all[1], spot: spots["sunFR0"], meanings: [:]), 1)
        XCTAssertEqual(wish("france").score(all[1], spot: nil, meanings: [:]), 0)
    }

    func testCameraPhotosGetThePlaceOfThePhone() {
        let t = Date(timeIntervalSince1970: 1_750_000_000), paris = at(48.85, 2.3), rome = at(41.89, 12.49)
        let found = Atlas.fill([("phone1", t, paris), ("camera1", t + 3600, nil), ("camera2", t + 86400 * 2 - 1800, nil), ("phone2", t + 86400 * 2, rome), ("lost", t + 86400, nil)])
        XCTAssertEqual(found, ["camera1": paris, "camera2": rome])
    }

    func testAWholeLibraryGetsTheSamePlaces() {
        let all = (0..<400).map { (id: "p\($0)", latitude: 40.70 + Double($0 % 20) / 1000, longitude: -74 + Double($0 / 20) / 1000) } + [(id: "sea", latitude: 0, longitude: -140), (id: "bad", latitude: Double.nan, longitude: 0)]
        let found = Atlas.shared.spots(all)
        XCTAssertEqual(found.count, 400); XCTAssertNil(found["sea"])
        for one in all.prefix(400) { XCTAssertEqual(found[one.id]!.country, at(one.latitude, one.longitude).country); XCTAssertEqual(found[one.id]!.latitude, Float(one.latitude)) }
        for (name, plain) in [("São Paulo", "sao paulo"), ("Stratford-upon-Avon", "stratford upon avon"), ("Coeur d'Alene", "coeur dalene"), ("PARIS", "paris")] { XCTAssertEqual(Atlas.plain(name), plain) }
    }

    func testPhotosByTown() {
        var all: [(id: String, latitude: Double, longitude: Double)] = [(id: "one", latitude: 48.85, longitude: 2.35)]
        for i in 0..<8 { all.append((id: "ny\(i)", latitude: 40.72 + Double(i) / 100, longitude: -74.0)) }
        for i in 0..<6 { all.append((id: "li\(i)", latitude: 38.72, longitude: -9.14)) }
        let towns = Atlas.shared.towns(Atlas.shared.spots(all), order: all.map(\.id))
        XCTAssertEqual(towns.map(\.name), ["New York City", "Lisbon"])
        XCTAssertEqual(Set(towns[0].ids).count, 8)
    }

    func testPlacesAreQuick() {
        let start = Date()
        for i in 0..<3000 { _ = Atlas.shared.spot(latitude: 35 + Double(i % 200) / 10, longitude: Double(i % 300) / 10) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 25) // not optimized here
        print("PLACES 3000 in", Date().timeIntervalSince(start))
    }

    // MARK: The phrase model

    func testWordsBecomeTheSameNumbersAsInTheOriginal() {
        // From Hugging Face's tokenizer, written by tools/model/build.py.
        let known: [(String, [Int32])] = [("a photo of a dog", [49406, 320, 1125, 539, 320, 1929, 49407]), ("rainy street in Paris", [49406, 10222, 2012, 530, 3445, 49407]), ("golden-hour beach, 2024!", [49406, 3878, 268, 2232, 2117, 267, 273, 271, 273, 275, 256, 49407]), ("café tables", [49406, 15304, 7822, 49407]), ("don't look", [49406, 847, 713, 1012, 49407])]
        for (text, numbers) in known {
            let mine = Tokenizer.shared.encode(text)
            XCTAssertEqual(mine.count, 77)
            XCTAssertEqual(Array(mine.prefix(numbers.count)), numbers, text)
        }
        XCTAssertEqual(Tokenizer.shared.encode(String(repeating: "dog ", count: 200)).last, 49407)
    }

    func testPhrasesKeepWhatTheModelNeeds() {
        XCTAssertEqual(wish("photos of my dog in the snow last winter").phrase, "dog in the snow")
        XCTAssertEqual(wish("rainy France").phrase, "rainy"); XCTAssertTrue(wish("rainy France").needsPhrase)
        XCTAssertEqual(wish("city at night in Tokyo").phrase, "city at night")
        XCTAssertEqual(wish("dog").phrase, "dog")
        XCTAssertFalse(wish("green and blue").needsPhrase); XCTAssertFalse(wish("France").needsPhrase)
    }

    func testThePhraseModelFindsWhatLabelsMiss() {
        let w = wish("dog")
        let plain = photo("a", pixels(0.5, 0.5, 0.4))
        XCTAssertGreaterThan(w.score(plain, match: Wish.match(0.105), meanings: [:])!, 0.85)
        XCTAssertLessThan(w.score(plain, match: Wish.match(0.0), meanings: [:])!, 0.1)
        XCTAssertLessThan(w.score(plain, match: Wish.match(0.06), meanings: [:])!, 0.45)
        var labeled = plain
        labeled.labels = ["dog"]
        XCTAssertGreaterThan(w.score(labeled, match: Wish.match(0.06), meanings: ["dog": ["dog": 1]])!, 0.8)
    }

    // MARK: Editing

    func testAPlainLookChangesNothingAndABigOneStaysInRange() {
        let plain = Styling(shift: nil, look: Look())
        XCTAssertTrue(plain.isPlain)
        for c in pixels(0.8, 0.5, 0.3) { XCTAssertEqual(plain.apply(c), c) }
        for look in [Look(warmth: 1, contrast: 1, fade: 1, color: 1), Look(warmth: -1, contrast: -1, fade: 1, color: -1)] {
            let s = Styling(shift: nil, look: look)
            var last: Float = -1
            for i in 0...100 {
                let out = s.apply(Lab(l: Float(i) / 100, a: 0, b: 0))
                XCTAssertTrue((0...1).contains(out.l))
                XCTAssertGreaterThanOrEqual(out.l, last - 0.0001, "brighter must stay brighter")
                last = out.l
            }
        }
    }

    func testAdjustmentsDoWhatTheySay() {
        let own = Grade(pixels: pixels(0.7, 0.5, 0.4))
        func after(_ look: Look) -> Grade { Grade(pixels: pixels(0.7, 0.5, 0.4).map { Styling(shift: nil, look: look).apply($0) }) }
        XCTAssertGreaterThan(after(Look(warmth: 0.5)).warmth, own.warmth); XCTAssertLessThan(after(Look(warmth: -0.5)).warmth, own.warmth)
        XCTAssertGreaterThan(after(Look(contrast: 0.5)).contrast, own.contrast); XCTAssertLessThan(after(Look(contrast: -0.5)).contrast, own.contrast)
        XCTAssertGreaterThan(after(Look(fade: 0.8)).black, own.black + 0.05)
        XCTAssertGreaterThan(after(Look(color: 0.5)).chroma, own.chroma); XCTAssertTrue(after(Look(color: -1)).isBlackAndWhite)
    }

    func testMovingACropFollowsTheFingerAndStopsAtTheEdge() {
        // A wide photo in a square: there's only room to move sideways.
        let start = Framing(x: 0.5, y: 0.5)
        let right = start.moved(dx: 0.25, dy: 0.4, in: .square, aspect: 2)
        XCTAssertEqual(right.x, 0.375, accuracy: 0.0001); XCTAssertEqual(right.y, 0.5, accuracy: 0.0001)
        let edge = start.moved(dx: 9, dy: 0, in: .square, aspect: 2)
        XCTAssertEqual(edge.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(edge.moved(dx: -0.1, dy: 0, in: .square, aspect: 2).x, 0.3, accuracy: 0.0001) // no dead zone
        let close = start.moved(dx: 0, dy: 0, zoom: 2, in: .square, aspect: 2)
        XCTAssertEqual(Format.square.crop(width: 2, height: 1, focusX: close.x, focusY: close.y, zoom: close.zoom).width, 0.5, accuracy: 0.0001)
        XCTAssertEqual(start.moved(dx: 0, dy: 0, zoom: 99, in: .square, aspect: 2).zoom, 3)
    }

    func testTheBoardFitsEverythingAndFindsSlots() {
        for count in 1...20 {
            let fit = Board.fit(count, width: 366, height: 460, aspect: 0.8, gap: 6)
            let rows = (Double(count) / Double(fit.columns)).rounded(.up)
            XCTAssertLessThanOrEqual(fit.width * Double(fit.columns) + 6 * Double(fit.columns - 1), 366.01)
            XCTAssertLessThanOrEqual(fit.height * rows + 6 * (rows - 1), 460.01)
            XCTAssertGreaterThan(fit.width, 60)
        }
        XCTAssertEqual(Board.slot(x: 110, y: 10, count: 8, columns: 3, width: 100, height: 125, gap: 6), 1)
        XCTAssertEqual(Board.slot(x: 900, y: 900, count: 8, columns: 3, width: 100, height: 125, gap: 6), 7)
        XCTAssertEqual(Board.moved(["a", "b", "c", "d"], "a", to: 2), ["b", "c", "a", "d"])
        XCTAssertEqual(Board.moved(["a", "b"], "new", to: 1), ["a", "new", "b"])
    }

    func testPromptsPeopleReallyType() {
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { newYork.date(from: DateComponents(year: y, month: m, day: d))! }
        // 2027-01-01 is a Friday.
        XCTAssertEqual(wish("yesterday").span, DateInterval(start: day(2026, 12, 31), end: day(2027, 1, 1)))
        XCTAssertEqual(wish("last weekend").span, DateInterval(start: day(2026, 12, 26), end: day(2026, 12, 28)))
        XCTAssertEqual(wish("last month").span, DateInterval(start: day(2026, 12, 1), end: day(2027, 1, 1)))
        XCTAssertEqual(wish("last winter").span, DateInterval(start: day(2025, 12, 1), end: day(2026, 3, 1)))
        XCTAssertEqual(wish("this winter").span, DateInterval(start: day(2026, 12, 1), end: day(2027, 3, 1)))
        XCTAssertEqual(wish("dogs from the last two weeks").span?.start, day(2026, 12, 18)); XCTAssertEqual(wish("dogs from the last two weeks").phrase, "dogs")
        XCTAssertEqual(wish("yesterday").subjects, []); XCTAssertTrue(wish("yesterday").isLoose)

        XCTAssertEqual(wish("beach without people").avoided, ["people"]); XCTAssertEqual(wish("beach without people").phrase, "beach"); XCTAssertFalse(wish("beach without people").wantsPeople)
        XCTAssertEqual(wish("no people or cars in Italy").avoided, ["people", "cars"]); XCTAssertEqual(wish("no people or cars in Italy").places.map(\.name), ["Italy"])
        XCTAssertEqual(wish("dogs not cats").subjects, ["dogs"])
        var crowd = photo("a", pixels(0.5, 0.5, 0.4), labels: ["people"]), empty = photo("b", pixels(0.5, 0.5, 0.4), labels: ["tree"])
        crowd.date = day(2026, 5, 1); empty.date = day(2026, 5, 1)
        XCTAssertEqual(wish("not people").score(crowd, meanings: [:]), 0); XCTAssertEqual(wish("not people").score(empty, meanings: [:]), 1)
        XCTAssertEqual(wish("not people").score(empty, against: 0.8, meanings: [:]), 0)

        // "No" stops at a comma, and "not" takes one word.
        XCTAssertEqual(wish("no people, beach at sunset").avoided, ["people"]); XCTAssertEqual(wish("no people, beach at sunset").subjects, ["beach"])
        XCTAssertEqual(wish("not blurry dog photos").avoided, ["blurry"]); XCTAssertEqual(wish("not blurry dog photos").phrase, "dog")
        XCTAssertEqual(wish("not too dark beach photos").subjects, ["beach"]); XCTAssertEqual(wish("not too dark beach photos").ruledOut, [])
        XCTAssertEqual(wish("photos not in France").places, []); XCTAssertEqual(wish("anything but people").avoided, ["people"]); XCTAssertEqual(wish("not at night").hours, [])
        let mono = photo("m", pixels(0.8, 0.8, 0.8)), colored = photo("c", pixels(0.9, 0.5, 0.2))
        XCTAssertEqual(wish("not in black and white").score(mono, meanings: [:]), 0); XCTAssertEqual(wish("not in black and white").score(colored, meanings: [:]), 1); XCTAssertEqual(wish("not in black and white").light, [])
        XCTAssertEqual(wish("black and white").light, [.mono])
        XCTAssertEqual(wish("not in France").score(colored, spot: at(48.85, 2.3), meanings: [:]), 0); XCTAssertEqual(wish("not in France").score(colored, spot: at(40.7, -74), meanings: [:]), 1)
        XCTAssertEqual(wish("not many people").avoided, ["people"]); XCTAssertEqual(wish("not people or dogs").avoided, ["people", "dogs"])
        XCTAssertEqual(wish("no photos with people").avoided, ["people"]); XCTAssertEqual(wish("no photos from France").places, []); XCTAssertEqual(wish("no photos from France").avoided, ["france"])
        XCTAssertEqual(wish("not in 2026").score(crowd, meanings: [:], calendar: newYork), 0)
        for text in ["Istanbul, Turkey", "sunset Turkey", "China beach", "Jordan desert"] { XCTAssertEqual(wish(text).places.count, 1, text) }
        // Right words stay as they are.
        for word in ["poodles", "puddles", "canoes", "macarons", "peonies", "brutalism", "gondola"] { XCTAssertEqual(wish(word).phrase, word) }
        for (text, thing) in [("jordan shoes", "jordan shoes"), ("thanksgiving turkey", "thanksgiving turkey"), ("china plates", "china plates"), ("boston terrier", "boston terrier"), ("guinea pig", "guinea pig")] { XCTAssertEqual(wish(text).places, [], text); XCTAssertEqual(wish(text).phrase, thing) }
        XCTAssertEqual(wish("turkey").places.count, 1); XCTAssertEqual(wish("china last summer").places.count, 1); XCTAssertEqual(wish("sunset in turkey").places.count, 1)
        XCTAssertFalse(wish("road trip in the US").wantsPeople); XCTAssertEqual(wish("road trip in the US").places.map(\.name), ["USA"])
        XCTAssertEqual(wish("10 best sunsets").subjects.contains("10"), false); XCTAssertEqual(wish("3 days ago").span?.start, day(2026, 12, 29)); XCTAssertEqual(wish("3 days ago").subjects, [])
        XCTAssertEqual(wish("sunest in itlay").places.map(\.name), ["Italy"]); XCTAssertEqual(wish("sunest in itlay").timeName, "sunset")
        XCTAssertEqual(wish("chirstmas").phrase, "christmas"); XCTAssertEqual(wish("beech").phrase, "beech"); XCTAssertEqual(wish("lofoten").places.count + wish("lofoten").subjects.count, 1)
        XCTAssertEqual(wish("french bulldog").places, []); XCTAssertEqual(wish("french bulldog").phrase, "french bulldog")
        XCTAssertEqual(wish("french countryside").places.map(\.name), ["France"])
        XCTAssertEqual(wish("low light").light, [.dark])
        XCTAssertEqual(wish("tv").subjects, ["tv"]); XCTAssertTrue(wish("something nice").isUnclear); XCTAssertFalse(wish("").isUnclear)
        XCTAssertTrue(wish("犬").isForeign); XCTAssertFalse(wish("café").isForeign)
        XCTAssertEqual(wish("me").phrase, "a person")
        XCTAssertEqual(wish("family with family dog").subjects.filter { $0 == "family" }.count, 1)
    }

    func testOnePerfectMatchDoesntShutOutTheRest() {
        let all = (0..<60).map { photo("p\($0)", pixels(0.5, 0.5, 0.5)) }
        var scores = Dictionary(uniqueKeysWithValues: all.map { ($0.id, Float(0.3)) })
        XCTAssertEqual(SetBuilder.fitting(all, scores, isLoose: true).count, 60)
        scores["p0"] = 1
        XCTAssertEqual(SetBuilder.fitting(all, scores, isLoose: true).count, 60)
        XCTAssertEqual(SetBuilder.fitting(all, scores, hasSubject: true).map(\.id), ["p0"])
    }

    func testSmallVividSubjectsCount() {
        func object(_ r: Float, _ g: Float, _ b: Float, _ id: String) -> PhotoTraits { photo(id, Array(repeating: Lab(red: 0.95, green: 0.95, blue: 0.94), count: 90) + Array(repeating: Lab(red: r, green: g, blue: b), count: 10)) }
        XCTAssertLessThan(Similarity.color(object(0.85, 0.15, 0.12, "red"), object(0.12, 0.25, 0.8, "blue")), 0.5)
        XCTAssertGreaterThan(Similarity.color(object(0.85, 0.15, 0.12, "red"), object(0.8, 0.18, 0.15, "red2")), 0.8)
    }

    func testSetsDontComeFromOneAfternoon() {
        // 30 alike photos: 20 from one afternoon, and 10 spread over a year.
        var all = (0..<20).map { photo("noon\($0)", pixels(0.8, 0.5, 0.3), day: 100 + Double($0) / 100, content: subject(3000 + $0)) }
        all += (0..<10).map { photo("year\($0)", pixels(0.8, 0.5, 0.3), day: 200 + Double($0) * 20, content: subject(4000 + $0)) }
        for roll in 1...4 {
            let set = SetBuilder(photos: all).build(SetRequest(lens: .blend, count: 9, roll: UInt64(roll)))!
            XCTAssertEqual(set.ids.count, 9); XCTAssertLessThanOrEqual(set.ids.filter { $0.hasPrefix("noon") }.count, 4, "\(set.ids)")
        }
        // With nothing else to take, an afternoon is still a set.
        XCTAssertEqual(SetBuilder(photos: Array(all.prefix(20))).build(SetRequest(lens: .blend, count: 9))?.ids.count, 9)
    }

    func testAStoryIsToldInOrderAndCoversTheTrip() {
        var all = library()
        for d in 0..<5 { for i in 0..<12 { all.append(photo("day\(d)-\(i)", pixels(0.2 + Float(d) * 0.15, 0.5, 0.9 - Float(d) * 0.15), day: 300 + Double(d) + Double(i) * 0.02, content: subject(5000 + d * 20 + i / 4, noise: 0.05), quality: i == 5 ? 0.8 : 0.2)) } }
        let builder = SetBuilder(photos: all)
        let set = builder.build(SetRequest(lens: .story, count: 8))!
        XCTAssertEqual(set.ids.count, 8); XCTAssertTrue(set.ids.allSatisfy { $0.hasPrefix("day") }, "\(set.ids)")
        XCTAssertEqual(set.ids, set.ids.sorted { builder[$0]!.date! < builder[$1]!.date! })
        XCTAssertEqual(Set(set.ids.map { $0.prefix(4) }).count, 5, "Every day should be in it: \(set.ids)")
        XCTAssertGreaterThanOrEqual(set.ids.filter { $0.hasSuffix("-5") }.count, 3)
        let other = builder.alternatives(for: set.ids[0], in: set.ids, lens: .story, excluded: [])
        XCTAssertFalse(other.isEmpty); XCTAssertTrue(other.allSatisfy { $0.id.hasPrefix("day") })
        XCTAssertEqual(Words.title(for: set.ids.compactMap { builder[$0] }, lens: .story, calendar: newYork).contains(","), false)
    }

    func testAStoryCanBeAboutOneThing() {
        var all = library(), scores: [String: Float] = [:]
        for i in 0..<9 { all.append(photo("dog\(i)", pixels(0.3 + Float(i) * 0.07, 0.5, 0.4), day: Double(i) * 40, content: subject(7000 + i))); scores["dog\(i)"] = 0.9 }
        var request = SetRequest(lens: .story, count: 10, wished: scores)
        request.isWhole = true; request.hasSubject = true
        XCTAssertEqual(SetBuilder(photos: all).build(request)?.ids, (0..<9).map { "dog\($0)" })
    }

    func testAFewPhotosCanBeFinishedIntoASet() {
        let set = SetBuilder(photos: library()).build(SetRequest(lens: .blend, count: 7, seeds: ["cool1", "cool5", "cool8"]))!
        XCTAssertTrue(Set(["cool1", "cool5", "cool8"]).isSubset(of: set.ids)); XCTAssertEqual(set.ids.count, 7)
        XCTAssertTrue(set.ids.allSatisfy { $0.hasPrefix("cool") })
    }

    func testAHalfWrittenPartDoesntHideWhatComesAfter() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = TraitLog(file: folder.appendingPathComponent("traits.log")), all = library()
        try log.add(Array(all[0..<10])); try log.add(Array(all[10..<20]))
        let whole = try Data(contentsOf: log.file)
        try whole.prefix(whole.count - 30).write(to: log.file)
        XCTAssertEqual(log.load().traits.count, 10)
        try log.add(Array(all[20..<30]))
        XCTAssertEqual(log.load().traits.count, 20)
    }

    func testFlyingWestIsNotANewWeek() {
        var far = newYork
        far.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        let monday = newYork.date(from: DateComponents(year: 2027, month: 1, day: 11, hour: 1))!
        var sets = WeeklySets()
        for _ in 0..<3 { sets.use(on: monday, calendar: newYork) }
        XCTAssertEqual(sets.left(on: monday.addingTimeInterval(3600), calendar: far), 0) // still Sunday there
        XCTAssertEqual(sets.left(on: monday.addingTimeInterval(86400), calendar: far), 0)
        XCTAssertEqual(sets.left(on: monday.addingTimeInterval(8 * 86400), calendar: far), 3)
    }

    func testThePlanPutsLikeCoversTogether() {
        let orange = (0..<2).map { photo("o\($0)", pixels(0.95, 0.55, 0.2), content: subject(9000 + $0)) }, blue = (0..<2).map { photo("b\($0)", pixels(0.15, 0.4, 0.9), content: subject(9100 + $0)) }
        let mixed = [orange[0], blue[0], orange[1], blue[1]], order = FeedOrder.best(mixed, above: [blue[0], blue[1], blue[0]])
        XCTAssertEqual(order.sorted(), [0, 1, 2, 3])
        XCTAssertLessThan(FeedOrder.cost(order.map { mixed[$0] } + blue), FeedOrder.cost(mixed + blue))
        XCTAssertEqual(order, FeedOrder.best(mixed, above: [blue[0], blue[1], blue[0]]))
        XCTAssertEqual(FeedOrder.best([], above: blue), []); XCTAssertEqual(FeedOrder.best([orange[0]], above: blue), [0])
    }

    func testPhotosAreReadOnce() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), day = 86400.0
        var p = photo("a", pixels(0.5, 0.4, 0.3), content: subject(1))
        p.level = 1; p.modified = now
        XCTAssertFalse(p.isSettled(now))
        // The phrase model failed: nothing is asked again tomorrow, and it is after two weeks.
        p.reading = PhotoTraits.reading; p.gaveUp(now)
        XCTAssertFalse(p.isCurrent); XCTAssertTrue(p.isSeen)
        XCTAssertTrue(p.isSettled(now.addingTimeInterval(day))); XCTAssertFalse(p.isSettled(now.addingTimeInterval(15 * day)))
        p.triedReading = PhotoTraits.reading - 1
        XCTAssertFalse(p.isSettled(now), "A new version may do better")
        p.topic = ContentPrint(subject(2))
        XCTAssertTrue(p.isSettled(now.addingTimeInterval(400 * day)))
        // Going into an album changes the date and not the picture.
        XCTAssertFalse(p.needsLook(changed: now.addingTimeInterval(day), isAdjusted: false))
        XCTAssertTrue(p.needsLook(changed: now.addingTimeInterval(day), isAdjusted: true))
        p.adjusted = true
        XCTAssertTrue(p.needsLook(changed: now.addingTimeInterval(day), isAdjusted: false), "Back to the original")
        XCTAssertFalse(p.needsLook(changed: now, isAdjusted: true))
        // An edit that only changes color keeps what the models said.
        p.lookAgain(PhotoTraits(look: pixels(0.2, 0.5, 0.9), id: "a", date: nil, aspect: p.aspect, modified: now.addingTimeInterval(day)))
        XCTAssertTrue(p.isSettled(now)); XCTAssertEqual(p.modified, now.addingTimeInterval(day))
    }

    func testAVibeLeansSetsWithoutRulingAnythingOut() throws {
        let moody = Vibe(feelings: [.moody]), playful = Vibe(feelings: [.playful])
        let dark = photo("dark", pixels(0.16, 0.14, 0.2)), bright = photo("bright", pixels(1, 0.7, 0.3))
        func scores(_ v: Vibe) -> [String: Float] { v.scores([dark, bright].map { (grade: $0.grade, id: $0.id, near: nil) }) }
        XCTAssertGreaterThan(scores(moody)["dark"]!, scores(moody)["bright"]!); XCTAssertGreaterThan(scores(playful)["bright"]!, scores(playful)["dark"]!)
        // Words count, by themselves and when they name a feeling.
        XCTAssertEqual(Vibe(words: "dark and mysterious").all, [.moody]); XCTAssertEqual(Vibe(words: "slow mornings").all, [])
        let worded = Vibe(words: "slow mornings").scores([(grade: dark.grade, id: "dark", near: 0.1), (grade: bright.grade, id: "bright", near: 0.3)])
        XCTAssertGreaterThan(worded["bright"]!, worded["dark"]!)
        XCTAssertTrue(Vibe(words: "  ").isEmpty); XCTAssertEqual(Vibe().scores([(grade: dark.grade, id: "dark", near: nil)]), [:]); XCTAssertNil(Vibe().look)
        // The same library gives a different set for a different vibe, and a full one either way.
        let all = library(), builder = SetBuilder(photos: all)
        func share(_ prefix: String) -> Int {
            var request = SetRequest(lens: .blend, count: 7, roll: 3)
            request.vibe = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.id.hasPrefix(prefix) ? 1 : 0) })
            let ids = builder.build(request)!.ids
            XCTAssertEqual(ids.count, 7)
            return ids.filter { $0.hasPrefix(prefix) }.count
        }
        XCTAssertEqual(share("cool"), 7); XCTAssertEqual(share("warm"), 7)
        // Saved and read again, also with a feeling this version doesn't know.
        XCTAssertEqual(try JSONDecoder().decode(Vibe.self, from: JSONEncoder().encode(Vibe(feelings: [.calm, .bold], words: "sea"))), Vibe(feelings: [.calm, .bold], words: "sea"))
        XCTAssertEqual(try JSONDecoder().decode(Vibe.self, from: Data(#"{"feelings":["calm","zen"]}"#.utf8)).feelings, [.calm])
        for one in Feeling.allCases { XCTAssertFalse(one.scenes.isEmpty); XCTAssertFalse(one.look.isPlain, one.rawValue) }
    }

    func testSeveralSetsToChooseFrom() {
        var all = library()
        for g in 0..<4 { for i in 0..<12 { all.append(photo("more\(g)-\(i)", pixels(0.25 + Float(g) * 0.2, 0.9 - Float(g) * 0.2, 0.4), day: 400 + Double(g * 30 + i) * 1.3, content: subject(8000 + g * 40 + i), quality: Float(i) / 20)) } }
        let builder = SetBuilder(photos: all), requests = [Lens.blend, .color, .story].map { SetRequest(lens: $0, count: 6, roll: 5) }
        let first = builder.several(requests, count: 4)
        XCTAssertGreaterThanOrEqual(first.count, 3)
        let ids = first.map { Set($0.set.ids) }
        for i in ids.indices { for j in ids.indices where i < j { XCTAssertLessThanOrEqual(ids[i].intersection(ids[j]).count, 2, "Two choices are the same photos") } }
        // Asking for others never shows the same again.
        let next = builder.several(requests, count: 4, shown: ids)
        XCTAssertFalse(next.isEmpty)
        for one in next { for old in ids { XCTAssertLessThanOrEqual(old.intersection(one.set.ids).count * 2, one.set.ids.count) } }
        XCTAssertTrue(SetBuilder(photos: []).several(requests, count: 4).isEmpty)
    }

    func testTheGuideIsComplete() {
        let topics = Guide.sections.flatMap(\.topics)
        XCTAssertEqual(Set(topics.map(\.id)).count, topics.count)
        for one in topics { XCTAssertFalse(one.text.isEmpty || one.title.isEmpty || one.symbol.isEmpty, one.id) }
        // What the help buttons ask for.
        for id in ["save", "delete", "arrange", "crop", "style", "caption", "songs", "feed", "pick", "kinds"] { XCTAssertNotNil(Guide.topic(id), id) }
        // Words people see in the app, or would ask about.
        for word in ["swap", "copy look", "story", "same filter", "planned", "never suggest", "icloud", "screenshots", "9:16", "apple intelligence", "original", "uploaded", "subscriptions", "try another", "siri"] {
            XCTAssertFalse(Guide.sections(matching: word).isEmpty, word)
        }
        XCTAssertTrue(Guide.sections(matching: "zzzz").isEmpty)
    }

    // MARK: Words and songs

    func testTitlesSayWhatIsThere() {
        let warm = library().filter { $0.id.hasPrefix("warm") }, mono = library().filter { $0.id.hasPrefix("mono") }
        XCTAssertTrue(Words.title(for: mono, lens: .color).hasPrefix("Black and white"))
        XCTAssertFalse(Words.title(for: warm, lens: .color).contains("Gray"))
        let beach = (0..<3).map { photo("b\($0)", pixels(0.9, 0.8, 0.6), labels: ["outdoor", "beach"]) }
        XCTAssertTrue(Words.title(for: beach, lens: .subject).hasPrefix("Beach"))
    }

    func testMoods() {
        XCTAssertEqual(Mood(photos: library().filter { $0.id.hasPrefix("mono") }), .monochrome)
        XCTAssertEqual(Mood(photos: [photo("n", pixels(0.12, 0.1, 0.45))]), .nocturnal)
        for mood in Mood.allCases { XCTAssertEqual(Set(mood.artists).count, 8) }
    }

    // MARK: The free plan

    func testThreeSetsAWeekThenANewWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func day(_ d: Int) -> Date { calendar.date(from: DateComponents(year: 2027, month: 1, day: d, hour: 12))! }
        var sets = WeeklySets()
        XCTAssertEqual(sets.left(on: day(4), calendar: calendar), 3) // a Monday
        for _ in 0..<3 { sets.use(on: day(4), calendar: calendar) }
        XCTAssertEqual(sets.left(on: day(10), calendar: calendar), 0) // that Sunday
        XCTAssertEqual(sets.left(on: day(11), calendar: calendar), 3)
        XCTAssertEqual(sets.left(on: day(1), calendar: calendar), 0) // turning the clock back doesn't help
        XCTAssertEqual(calendar.component(.day, from: sets.renews(after: day(10), calendar: calendar)), 11)
        sets.use(on: day(11), calendar: calendar)
        XCTAssertEqual(sets.left(on: day(12), calendar: calendar), 2)
    }

    func testCropsKeepTheSubject() {
        let c = Format.square.crop(width: 4000, height: 3000, focusX: 0.9, focusY: 0.5)
        XCTAssertEqual(c.width, 3000); XCTAssertEqual(c.height, 3000); XCTAssertEqual(c.x, 1000)
        let p = Format.portrait.crop(width: 3000, height: 4000, focusX: 0.5, focusY: 0.1)
        XCTAssertEqual(p.y, 0); XCTAssertEqual(p.width / p.height, 0.8, accuracy: 0.001)
        XCTAssertEqual(Format.original.crop(width: 30, height: 40, focusX: 0, focusY: 0).width, 30)
    }

    func testTraitsSaveAndLoad() throws {
        let all = library()
        XCTAssertEqual(try JSONDecoder().decode([PhotoTraits].self, from: JSONEncoder().encode(all)), all)
    }
}

func assertClose(_ x: [Float], _ y: [Float], accuracy: Float, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(x.count, y.count, file: file, line: line)
    for (a, b) in zip(x, y) { XCTAssertEqual(a, b, accuracy: accuracy, file: file, line: line) }
}
