// Runs the Vision requests Curator uses on real pictures, on the Mac itself, because the simulator answers the same for every picture.
// usage: swiftc -O vision_check.swift -o check && ./check files... : scores and labels, then how alike pictures are, by kind.
import CoreGraphics
import Foundation
import ImageIO
import Vision

func thumbnail(_ path: String) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 384, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
}
var prints: [(name: String, values: [Float])] = []
for path in CommandLine.arguments.dropFirst() {
    guard let image = thumbnail(path) else { continue }
    let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    let handler = VNImageRequestHandler(cgImage: image)
    let print = VNGenerateImageFeaturePrintRequest(), classify = VNClassifyImageRequest(), beauty = VNCalculateImageAestheticsScoresRequest()
    for r in [print, classify, beauty] as [VNRequest] { do { try handler.perform([r]) } catch { Swift.print("FAILED", type(of: r), error.localizedDescription) } }
    let labels = (classify.results ?? []).filter { $0.hasMinimumPrecision(0.7, forRecall: 0.1) }.prefix(6).map(\.identifier)
    Swift.print(name, "score", beauty.results?.first?.overallScore ?? -9, "utility", beauty.results?.first?.isUtility ?? false, labels.joined(separator: " "))
    if let p = print.results?.first { prints.append((name, p.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(p.elementCount)) })) }
}
func cosine(_ a: [Float], _ b: [Float]) -> Float {
    var x: Float = 0, y: Float = 0, z: Float = 0
    for i in a.indices { x += a[i] * b[i]; y += a[i] * a[i]; z += b[i] * b[i] }
    return x / (y * z).squareRoot()
}
var groups: [String: [Float]] = [:]
for i in prints.indices { for j in prints.indices where j > i {
    let kinds = [prints[i].name, prints[j].name].map { $0.contains("-") ? String($0.split(separator: "-")[1]) : $0 }.sorted()
    let same = kinds[0] == kinds[1]
    groups[same ? kinds[0] : "different kinds", default: []].append(cosine(prints[i].values, prints[j].values))
} }
for (k, v) in groups.sorted(by: { $0.key < $1.key }) where !v.isEmpty {
    let s = v.sorted()
    print("ALIKE", k, "pairs", s.count, "low", s[0], "middle", s[s.count / 2], "high", s[s.count - 1])
}
