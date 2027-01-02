import Photos
import UIKit

/// Everything Curator does with the photo library.
enum Library {
    static let albumName = "Curator"

    static var access: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }

    /// Newest first, without screenshots. Hidden photos are left out by iOS.
    static func photos() -> [PHAsset] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND NOT ((mediaSubtypes & %d) != 0)", PHAssetMediaType.image.rawValue, PHAssetMediaSubtype.photoScreenshot.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let found = PHAsset.fetchAssets(with: options)
        // Everything in Curator's album is a finished copy of a photo it already knows.
        let own = Set(saved().map(\.localIdentifier))
        var all: [PHAsset] = []
        all.reserveCapacity(found.count)
        found.enumerateObjects { asset, _, _ in
            if !own.contains(asset.localIdentifier) { all.append(asset) }
        }
        return all
    }

    static func asset(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }

    // MARK: Pictures

    /// The smallest thumbnail, which Photos usually keeps ready. When it has none, a bigger one made from the photo.
    static func tiny(_ asset: PHAsset) async -> CGImage? {
        if let quick = await request(asset, side: 96, mode: .fastFormat, network: false).flatMap(bitmap) { return quick }
        return await thumbnail(asset, side: 200)
    }

    /// Some thumbnails arrive without plain pixels, and have to be drawn to get them.
    private static func bitmap(_ image: UIImage) -> CGImage? {
        if let ready = image.cgImage { return ready }
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        return UIGraphicsImageRenderer(size: image.size).image { _ in image.draw(at: .zero) }.cgImage
    }

    /// A small picture for measuring, without downloading anything from iCloud.
    static func thumbnail(_ asset: PHAsset, side: CGFloat) async -> CGImage? {
        if let sharp = await request(asset, side: side, mode: .highQualityFormat, network: false) { return bitmap(sharp) }
        return await request(asset, side: side, mode: .fastFormat, network: false).flatMap(bitmap)
    }

    static func picture(_ id: String, side: CGFloat) async -> UIImage? {
        guard let asset = asset(id) else { return nil }
        return await request(asset, side: side, mode: .highQualityFormat, network: true)
    }

    private static func request(_ asset: PHAsset, side: CGFloat, mode: PHImageRequestOptionsDeliveryMode, network: Bool) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = mode
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = network
        // These two modes answer exactly once.
        return await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options) { image, info in
                #if DEBUG
                if image == nil { Analyzer.log.notice("FAILED thumbnail \(Int(side), privacy: .public): \(String(describing: info), privacy: .public)") }
                #endif
                done.resume(returning: image.map(upright))
            }
        }
    }

    /// Cropping and measuring work on the raw pixels, so they have to be the right way up.
    private static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
    }

    /// The whole photo with its edits, for exporting.
    static func full(_ id: String) async -> CIImage? {
        guard let asset = asset(id) else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.version = .current
        let found: (Data, CGImagePropertyOrientation)? = await withCheckedContinuation { done in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, _ in
                done.resume(returning: data.map { ($0, orientation) })
            }
        }
        guard let (data, orientation) = found, let image = CIImage(data: data) else { return nil }
        let upright = image.oriented(orientation)
        return upright.transformed(by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
    }

    // MARK: Saving

    private static func album() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }

    private static func saved() -> [PHAsset] {
        guard let album = album() else { return [] }
        let found = PHAsset.fetchAssets(in: album, options: nil)
        return (0..<found.count).map { found.object(at: $0) }
    }

    /// Saves finished pictures as new photos, in order, so the set is the newest thing in the library.
    static func save(_ files: [URL]) async throws {
        let existing = album()
        let start = Date()
        try await PHPhotoLibrary.shared().performChanges {
            let made = files.enumerated().map { i, file -> PHObjectPlaceholder? in
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: file, options: nil)
                request.creationDate = start.addingTimeInterval(Double(i) / 10)
                return request.placeholderForCreatedAsset
            }.compactMap { $0 }
            let target = existing.flatMap { PHAssetCollectionChangeRequest(for: $0) } ?? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
            target.addAssets(made as NSArray)
        }
    }
}
