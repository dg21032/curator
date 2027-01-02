import CoreML
import CuratorCore
import os
import Photos
import UIKit
import Vision

/// Measures one photo: color and edit with Curator's own code, the rest with the models built into iOS.
enum Analyzer {
    static func measure(_ asset: PHAsset) async -> PhotoTraits? {
        guard let image = await Library.thumbnail(asset, side: 384) else { return nil }
        // Vision blocks its thread while it works. Swift's own threads are few and shared, and blocking them all stops
        // everything, so Vision gets a queue of its own.
        return await withCheckedContinuation { done in
            queue.async { done.resume(returning: traits(of: image, asset: asset)) }
        }
    }

    private static let queue = DispatchQueue(label: "measure", qos: .utility, attributes: .concurrent)
    private static let log = Logger(subsystem: "com.dg21032.curator", category: "measure")

    private static func traits(of image: CGImage, asset: PHAsset) -> PhotoTraits? {
        guard let colors = pixels(image) else { return nil }
        let handler = VNImageRequestHandler(cgImage: image)
        let print = VNGenerateImageFeaturePrintRequest()
        let classify = VNClassifyImageRequest()
        let beauty = VNCalculateImageAestheticsScoresRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        // One at a time, because a request that can't run (some can't in the simulator) would stop the others.
        for request in [print, classify, beauty, faces, saliency] as [VNRequest] {
            #if targetEnvironment(simulator)
            // The simulator has no Neural Engine.
            if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { true } else { false } }) { request.setComputeDevice(cpu, for: .main) }
            #endif
            let start = Date()
            do { try handler.perform([request]) } catch { log.error("FAILED \(String(describing: type(of: request)), privacy: .public): \(error.localizedDescription, privacy: .public)") }
            log.info("TOOK \(String(describing: type(of: request)), privacy: .public) \(Date().timeIntervalSince(start), format: .fixed(precision: 2), privacy: .public)s")
        }

        let labels = (classify.results ?? []).filter { $0.hasMinimumPrecision(0.7, forRecall: 0.1) }.prefix(6).map(\.identifier)
        let score = beauty.results?.first
        // Apple also calls a photo "utility" when it only isn't memorable, such as a plain wall. Photographers post those.
        // So it takes paperwork in the picture to leave one out, and the rest only rank lower.
        let isPaperwork = (classify.results ?? []).contains { $0.confidence > 0.4 && paperwork.contains($0.identifier) }
        let isDull = score?.isUtility ?? false
        #if DEBUG
        log.notice("TRAITS \(asset.originalFilename, privacy: .public) score \(score?.overallScore ?? -9, privacy: .public) utility \(isDull, privacy: .public) paperwork \(isPaperwork, privacy: .public) print \(print.results?.first?.elementCount ?? 0, privacy: .public) labels \(labels.joined(separator: " "), privacy: .public)")
        #endif
        let found = (faces.results ?? []).filter { $0.confidence > 0.5 }
        // Crops keep faces first, then whatever draws the eye. Vision counts from the bottom left.
        var focus = CGPoint(x: 0.5, y: 0.5)
        if let first = found.first {
            let all = found.reduce(first.boundingBox) { $0.union($1.boundingBox) }
            focus = CGPoint(x: all.midX, y: 1 - all.midY)
        } else if let object = saliency.results?.first?.salientObjects?.max(by: { $0.confidence < $1.confidence }) {
            focus = CGPoint(x: object.boundingBox.midX, y: 1 - object.boundingBox.midY)
        }
        var content = print.results?.first.flatMap(numbers)
        var beautyScore = score?.overallScore ?? 0
        #if targetEnvironment(simulator)
        // The simulator's models answer the same for every photo, which would make them all duplicates. A tiny copy of the
        // picture stands in. tools/vision_check.swift runs the real ones on a Mac.
        let small = pixels(image, side: 8) ?? []
        var seed = asset.localIdentifier.utf8.reduce(UInt64(7)) { $0 &* 31 &+ UInt64($1) }
        let own = (0..<96).map { _ -> Float in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / 16777216 - 0.5 }
        content = ContentPrint(small.flatMap { [$0.l - 0.5, $0.a * 3, $0.b * 3] } + own)
        beautyScore = Grade(pixels: colors).contrast
        #endif
        return PhotoTraits(
            id: asset.localIdentifier, date: asset.creationDate,
            aspect: Float(asset.pixelWidth) / Float(max(asset.pixelHeight, 1)),
            palette: Palette.extract(from: colors), grade: Grade(pixels: colors),
            content: content, labels: Array(labels),
            quality: min(1, beautyScore + (asset.isFavorite ? 0.3 : 0) - (isDull ? 0.15 : 0)), isUtility: isDull && isPaperwork,
            faces: found.count, focusX: Float(focus.x), focusY: Float(focus.y)
        )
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

private extension PHAsset {
    /// Only for the log of a test on sample photos.
    var originalFilename: String {
        #if DEBUG
        PHAssetResource.assetResources(for: self).first?.originalFilename ?? ""
        #else
        ""
        #endif
    }
}
