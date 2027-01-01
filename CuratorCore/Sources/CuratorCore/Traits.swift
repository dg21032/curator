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

    /// Reads 8-bit RGBA pixels. A picture about 64 pixels wide is enough for color.
    public static func colors(rgba: [UInt8]) -> [Lab] {
        stride(from: 0, to: rgba.count - 3, by: 4).map {
            Lab(red: Float(rgba[$0]) / 255, green: Float(rgba[$0 + 1]) / 255, blue: Float(rgba[$0 + 2]) / 255)
        }
    }
}
