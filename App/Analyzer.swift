import CoreML
import CuratorCore
import os
import Photos
import UIKit
import Vision

/// Measures one photo: color and edit with Curator's own code, the rest with the models built into iOS.
enum Analyzer {
    static let log = Logger(subsystem: "com.dg21032.curator", category: "measure")
    // Vision blocks its thread while it works. Swift's own threads are few and shared, and blocking them all
    // stops everything, so this work has queues of its own.
    private static let reading = DispatchQueue(label: "colors", qos: .userInitiated, attributes: .concurrent)
    private static let models = DispatchQueue(label: "models", qos: .userInitiated, attributes: .concurrent)

    private static func on<T>(_ queue: DispatchQueue, _ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: autoreleasepool(invoking: work)) } }
    }

    // MARK: Color and edit

    static func look(_ id: String, _ asset: PHAsset?, old: PhotoTraits?) async -> PhotoTraits? {
        guard let asset = asset ?? Library.asset(id), let image = await Library.tiny(asset) else { return nil }
        return await on(reading) {
            guard let colors = pixels(image) else { return nil }
            var new = PhotoTraits(look: colors, id: id, date: asset.creationDate, aspect: Float(asset.pixelWidth) / Float(max(asset.pixelHeight, 1)), modified: asset.modificationDate)
            new.adjusted = asset.hasAdjustments
            guard var old else { return new }
            old.lookAgain(new)
            return old
        }
    }

    // MARK: What it shows, and how good it is

    static func judge(_ id: String, _ asset: PHAsset?, _ old: PhotoTraits?) async -> PhotoTraits? {
        // With everything else known, only the phrase model is missing. If it can't run, there's no use opening the picture.
        let isSeen = old?.isSeen ?? false
        if isSeen, !Topic.canRead { return nil }
        guard var traits = old, let asset = asset ?? Library.asset(id), let image = await Library.thumbnail(asset, side: 360) else { return nil }
        return await on(models) {
            let handler = VNImageRequestHandler(cgImage: image)
            let print = VNGenerateImageFeaturePrintRequest(), beauty = VNCalculateImageAestheticsScoresRequest(), classify = VNClassifyImageRequest()
            let topic = Topic.request()
            if isSeen {
                run(topic.map { [$0] } ?? [], handler)
                guard let new = Topic.numbers(topic) else { return nil }
                traits.topic = new
                return traits
            }
            run([print, beauty, classify] + (topic.map { [$0] } ?? []), handler)
            let score = beauty.results?.first
            let isDull = score?.isUtility ?? false
            guard let seen = print.results?.first.flatMap(numbers) else { return nil }
            traits.content = seen
            var quality = score?.overallScore ?? 0
            // Apple also calls a photo "utility" when it only isn't memorable, such as a plain wall. Photographers post
            // those. So it takes paperwork in the picture to leave one out, and the rest only rank lower.
            if isDull {
                traits.isUtility = (classify.results ?? []).contains { $0.confidence > 0.4 && paperwork.contains($0.identifier) }
                quality -= 0.15
            }
            #if targetEnvironment(simulator)
            // The simulator's models answer the same for every photo, which would make them all duplicates. A tiny copy of
            // the picture stands in. tools/vision_check.swift runs the real ones on a Mac.
            let small = pixels(image, side: 8) ?? []
            var seed = id.utf8.reduce(UInt64(7)) { $0 &* 31 &+ UInt64($1) }
            let own = (0..<96).map { _ -> Float in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / 16777216 - 0.5 }
            traits.content = ContentPrint(small.flatMap { [$0.l - 0.5, $0.a * 3, $0.b * 3] } + own)
            quality = traits.grade.contrast
            traits.isUtility = false
            #endif
            traits.labels = labels(classify)
            if let new = Topic.numbers(topic) { traits.topic = new }
            traits.quality = quality
            traits.level = max(traits.level ?? 2, 1)
            traits.reading = PhotoTraits.reading
            return traits
        }
    }

    // MARK: Where to crop

    static func detail(_ id: String, _ asset: PHAsset?, _ old: PhotoTraits?) async -> PhotoTraits? {
        guard var traits = old, let asset = asset ?? Library.asset(id), let image = await Library.thumbnail(asset, side: 360) else { return old }
        return await on(models) {
            let handler = VNImageRequestHandler(cgImage: image)
            let faces = VNDetectFaceRectanglesRequest(), saliency = VNGenerateAttentionBasedSaliencyImageRequest()
            run([faces, saliency], handler)
            let found = (faces.results ?? []).filter { $0.confidence > 0.5 }
            traits.faces = found.count
            // Crops keep faces first, then whatever draws the eye. Vision counts from the bottom left.
            if let first = found.first {
                let all = found.reduce(first.boundingBox) { $0.union($1.boundingBox) }
                traits.focusX = Float(all.midX)
                traits.focusY = Float(1 - all.midY)
            } else if let object = saliency.results?.first?.salientObjects?.max(by: { $0.confidence < $1.confidence }) {
                traits.focusX = Float(object.boundingBox.midX)
                traits.focusY = Float(1 - object.boundingBox.midY)
            }
            traits.level = 2
            return traits
        }
    }

    /// Apple's own suggestion for labels that are nearly always right. The opposite question, a precision for a recall of a
    /// tenth, only passes the surest few photos of each kind, and left most photos without any. See tools/labels_check.swift.
    private static func labels(_ request: VNClassifyImageRequest) -> [String] {
        (request.results ?? []).filter { $0.confidence > 0.1 && $0.hasMinimumRecall(0.01, forPrecision: 0.9) }.prefix(14).map(\.identifier)
    }

    static func hasFace(_ image: CGImage) async -> Bool {
        await on(models) {
            let faces = VNDetectFaceRectanglesRequest()
            run([faces], VNImageRequestHandler(cgImage: image))
            return (faces.results ?? []).contains { $0.confidence > 0.5 }
        }
    }

    /// Together, because Vision prepares the picture once for all of them. If one can't run, the others still get a turn.
    private static func run(_ requests: [VNRequest], _ handler: VNImageRequestHandler) {
        #if targetEnvironment(simulator)
        // The simulator has no Neural Engine.
        if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { true } else { false } }) { requests.forEach { $0.setComputeDevice(cpu, for: .main) } }
        #endif
        do { try handler.perform(requests) } catch {
            log.error("FAILED together: \(error.localizedDescription, privacy: .public)")
            for request in requests where request.results == nil { try? handler.perform([request]) }
        }
    }

    private static let paperwork: Set<String> = ["document", "printed_page", "receipt", "screenshot", "handwriting", "whiteboard", "chart", "diagram", "newspaper", "menu", "credit_card", "currency", "book", "ticket", "map"]

    private static func numbers(_ print: VNFeaturePrintObservation) -> ContentPrint? {
        guard print.elementType == .float else { return nil }
        return ContentPrint(print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(print.elementCount)) })
    }

    /// Color needs very few pixels.
    static func pixels(_ image: CGImage, side: Int = 56) -> [Lab]? {
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? PhotoTraits.colors(rgba: bytes) : nil
    }
}
