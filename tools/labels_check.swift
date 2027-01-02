// What Vision calls ordinary photos, and which of its filters keep that, to choose the one in App/Analyzer.swift. Runs on a Mac.
import Foundation
import ImageIO
import Vision
for path in CommandLine.arguments.dropFirst() {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 360] as CFDictionary) else { print("no picture", path); continue }
    let classify = VNClassifyImageRequest()
    try? VNImageRequestHandler(cgImage: image).perform([classify])
    let all = (classify.results ?? []).sorted { $0.confidence > $1.confidence }
    func names(_ keep: (VNClassificationObservation) -> Bool) -> String { let k = all.filter(keep); return "\(k.count): " + k.prefix(7).map(\.identifier).joined(separator: " ") }
    print("==", URL(fileURLWithPath: path).lastPathComponent)
    print("  top   ", all.prefix(10).map { "\($0.identifier) \(String(format: "%.2f", $0.confidence))" }.joined(separator: ", "))
    print("  now   ", names { $0.hasMinimumPrecision(0.5, forRecall: 0.1) })
    print("  p9 r01", names { $0.hasMinimumRecall(0.01, forPrecision: 0.9) })
    print("  p7 r01", names { $0.hasMinimumRecall(0.01, forPrecision: 0.7) })
    print("  p5 r5 ", names { $0.hasMinimumPrecision(0.5, forRecall: 0.5) })
}
