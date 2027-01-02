import Foundation

/// What a photo shows, as the 768 or so numbers Apple's Vision model gives it. Kept as single bytes, so ten thousand
/// photos take about 8 MB. Any other image model's numbers work the same way.
public struct ContentPrint: Codable, Hashable, Sendable {
    public var bytes: Data
    private var length: Float

    public init?(_ values: [Float]) {
        let peak = values.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 0, peak.isFinite else { return nil }
        let small = values.map { Int8(max(-127, min(127, ($0 / peak * 127).rounded()))) }
        bytes = Data(small.map { UInt8(bitPattern: $0) })
        length = Float(small.reduce(0) { $0 + Int($1) * Int($1) }).squareRoot()
        guard length > 0 else { return nil }
    }

    /// How close it is to a list of numbers that isn't shortened, such as a phrase.
    public func cosine(_ values: [Float]) -> Float? {
        guard bytes.count == values.count, length > 0 else { return nil }
        var sum: Float = 0, size: Float = 0
        bytes.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int8.self)
            for i in 0..<p.count { sum += Float(p[i]) * values[i]; size += values[i] * values[i] }
        }
        return size > 0 ? sum / (length * size.squareRoot()) : nil
    }

    /// 1 is the same picture and 0 is unrelated. Nil when the two came from different models.
    public func similarity(to other: ContentPrint) -> Float? {
        guard bytes.count == other.bytes.count, length > 0, other.length > 0 else { return nil }
        var sum: Int32 = 0
        bytes.withUnsafeBytes { (x: UnsafeRawBufferPointer) in
            other.bytes.withUnsafeBytes { (y: UnsafeRawBufferPointer) in
                let p = x.bindMemory(to: Int8.self), q = y.bindMemory(to: Int8.self)
                for i in 0..<p.count { sum &+= Int32(p[i]) &* Int32(q[i]) }
            }
        }
        return Float(sum) / (length * other.length)
    }
}

/// Everything Curator knows about one photo. Measured on the phone, and it stays there.
public struct PhotoTraits: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var date: Date?
    /// Width divided by height.
    public var aspect: Float
    public var palette: [Swatch]
    public var grade: Grade
    public var content: ContentPrint?
    /// What Vision sees, surest first.
    public var labels: [String]
    /// How good the photo looks, from -1 to 1.
    public var quality: Float
    /// Receipts, screenshots, documents and the like.
    public var isUtility: Bool
    public var faces: Int
    /// The point to keep when cropping, from the top left, 0 to 1.
    public var focusX: Float
    public var focusY: Float
    /// How much has been measured. Nil in photos saved before this existed, which had everything.
    public var level: Int?
    /// The photo as the phrase model sees it, to compare with words.
    public var topic: ContentPrint?
    /// Which version of the second pass measured it. Older ones are used until they're measured again.
    public var reading: Int?
    public static let reading = 2
    /// When the photo was last changed, to notice edits.
    public var modified: Date?
    /// Whether it had edits when it was measured. Photos changes the date for other reasons too, such as a new album.
    public var adjusted: Bool?
    /// The last time the second pass couldn't finish it, and the version that tried.
    public var tried: Date?
    public var triedReading: Int?

    public init(id: String, date: Date?, aspect: Float, palette: [Swatch], grade: Grade, content: ContentPrint?, labels: [String],
                quality: Float, isUtility: Bool, faces: Int, focusX: Float = 0.5, focusY: Float = 0.5) {
        self.id = id
        self.date = date
        self.aspect = aspect
        self.palette = palette
        self.grade = grade
        self.content = content
        self.labels = labels
        self.quality = quality
        self.isUtility = isUtility
        self.faces = faces
        self.focusX = focusX
        self.focusY = focusY
    }

    /// Level 0: color, edit and date, from a tiny thumbnail and without any model.
    public init(look pixels: [Lab], id: String, date: Date?, aspect: Float, modified: Date?) {
        self.init(id: id, date: date, aspect: aspect, palette: Palette.extract(from: pixels), grade: Grade(pixels: pixels),
                  content: nil, labels: [], quality: 0, isUtility: false, faces: 0)
        level = 0
        self.modified = modified
    }

    /// Level 1 adds what the photo shows and how good it is. Every photo gets this, in the second pass.
    public var isJudged: Bool { (level ?? 2) >= 1 }
    public var isCurrent: Bool { isJudged && reading == Self.reading && topic != nil }
    /// What the second pass takes from Apple's models is there, whatever became of the phrase model.
    public var isSeen: Bool { isJudged && reading == Self.reading && content != nil }

    /// Nothing more to do for now. A photo that can't be finished, often because its picture is only in iCloud, is tried
    /// again after two weeks and not at every launch.
    public func isSettled(_ now: Date = Date()) -> Bool {
        if isCurrent { return true }
        guard triedReading == Self.reading, let tried else { return false }
        return now.timeIntervalSince(tried) < 14 * 86400
    }

    public mutating func gaveUp(_ now: Date = Date()) {
        tried = now
        triedReading = Self.reading
    }

    /// Whether a photo whose date changed has to be looked at again. Without edits before or now, the picture is the same.
    public func needsLook(changed: Date, isAdjusted: Bool) -> Bool {
        guard let modified else { return isAdjusted }
        return changed > modified.addingTimeInterval(1) && (isAdjusted || adjusted == true)
    }

    /// Level 2 adds faces and where to crop. Only photos in a set need it.
    public var isDetailed: Bool { (level ?? 2) >= 2 }

    /// Takes a new look at an edited photo and keeps everything that an edit doesn't change.
    public mutating func lookAgain(_ new: PhotoTraits) {
        modified = new.modified
        adjusted = new.adjusted
        // The same picture gives slightly different numbers from another thumbnail.
        if abs(aspect - new.aspect) < 0.01, Palette.distance(palette, new.palette) < 0.02, grade.distance(to: new.grade) < 0.1 { return }
        if abs(aspect - new.aspect) > 0.01 { reading = nil; tried = nil } // cropped, so it may show something else
        palette = new.palette
        grade = new.grade
        aspect = new.aspect
        if let level { self.level = min(level, 1) } else { level = 1 } // where to crop is looked up again
    }

    /// Shots seconds apart that look the same don't each need the models. Slightly worse, so the measured one wins.
    public mutating func copyJudgment(of twin: PhotoTraits) {
        content = twin.content
        quality = twin.quality - 0.01
        isUtility = twin.isUtility
        labels = twin.labels
        topic = twin.topic
        reading = twin.reading
        level = max(level ?? 0, 1)
    }

    public func isTwin(of other: PhotoTraits) -> Bool {
        guard let date, let when = other.date, abs(date.timeIntervalSince(when)) <= 3, abs(aspect - other.aspect) < 0.01 else { return false }
        return Palette.distance(palette, other.palette) < 0.02 && grade.distance(to: other.grade) < 0.15
    }

    /// Reads 8-bit RGBA pixels. A picture about 64 pixels wide is enough for color.
    public static func colors(rgba: [UInt8]) -> [Lab] {
        stride(from: 0, to: rgba.count - 3, by: 4).map {
            Lab(red: Float(rgba[$0]) / 255, green: Float(rgba[$0 + 1]) / 255, blue: Float(rgba[$0 + 2]) / 255)
        }
    }
}
