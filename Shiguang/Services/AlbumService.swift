import Foundation
import Photos
import UIKit

enum AlbumService {
    static func fetchUserAlbums(onlyEditable: Bool = false) -> [AlbumSummary] {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized ||
              PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited else {
            return []
        }

        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .any,
            options: nil
        )

        let mediaOptions = PHFetchOptions()
        mediaOptions.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        var summaries: [AlbumSummary] = []
        summaries.reserveCapacity(collections.count)
        collections.enumerateObjects { collection, _, _ in
            let isEditable = collection.canPerform(.addContent)
            if onlyEditable && !isEditable {
                return
            }
            let assetCount = PHAsset.fetchAssets(in: collection, options: mediaOptions).count
            let rawTitle = collection.localizedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle?.isEmpty == false) ? (rawTitle ?? "未命名相册") : "未命名相册"
            summaries.append(
                AlbumSummary(
                    id: collection.localIdentifier,
                    title: title,
                    count: assetCount,
                    isEditable: isEditable,
                    collection: collection
                )
            )
        }

        summaries.sort { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return summaries
    }

    static func fetchAssetIDs(inAlbumIDs albumIDs: Set<String>) -> Set<String> {
        guard !albumIDs.isEmpty else { return [] }
        let collections = PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: Array(albumIDs),
            options: nil
        )

        let mediaOptions = PHFetchOptions()
        mediaOptions.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        var ids = Set<String>()
        collections.enumerateObjects { collection, _, _ in
            let assets = PHAsset.fetchAssets(in: collection, options: mediaOptions)
            assets.enumerateObjects { asset, _, _ in
                ids.insert(asset.localIdentifier)
            }
        }
        return ids
    }

    static func fetchAllOrganizedAssetIDs() -> Set<String> {
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .any,
            options: nil
        )

        let mediaOptions = PHFetchOptions()
        mediaOptions.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        var ids = Set<String>()
        collections.enumerateObjects { collection, _, _ in
            let assets = PHAsset.fetchAssets(in: collection, options: mediaOptions)
            assets.enumerateObjects { asset, _, _ in
                ids.insert(asset.localIdentifier)
            }
        }
        return ids
    }

    static func addAssets(localIdentifiers: [String], toAlbumID albumID: String) async throws {
        guard !localIdentifiers.isEmpty else { return }

        let collections = PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: [albumID],
            options: nil
        )
        guard let collection = collections.firstObject else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.album",
                code: 2001,
                userInfo: [NSLocalizedDescriptionKey: "未找到目标相册"]
            )
        }
        guard collection.canPerform(.addContent) else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.album",
                code: 2002,
                userInfo: [NSLocalizedDescriptionKey: "此相册不支持添加照片"]
            )
        }

        let assetsResult = PHAsset.fetchAssets(withLocalIdentifiers: localIdentifiers, options: nil)
        var assets: [PHAsset] = []
        assets.reserveCapacity(assetsResult.count)
        assetsResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        guard !assets.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.album",
                code: 2003,
                userInfo: [NSLocalizedDescriptionKey: "未找到可添加的媒体项目"]
            )
        }

        try await PHPhotoLibrary.shared().performChanges {
            guard let request = PHAssetCollectionChangeRequest(for: collection) else { return }
            request.addAssets(assets as NSArray)
        }
    }

    static func createAlbum(title: String, addingAssetIDs ids: [String]) async throws -> AlbumSummary {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.album",
                code: 2004,
                userInfo: [NSLocalizedDescriptionKey: "请输入有效的相册名称"]
            )
        }

        var assetsToAdd: [PHAsset] = []
        if !ids.isEmpty {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            assetsToAdd.reserveCapacity(fetchResult.count)
            fetchResult.enumerateObjects { asset, _, _ in
                assetsToAdd.append(asset)
            }
        }

        var createdIdentifier: String?
        let capturedAssets = assetsToAdd
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: trimmed)
            createdIdentifier = request.placeholderForCreatedAssetCollection.localIdentifier
            if !capturedAssets.isEmpty {
                request.addAssets(capturedAssets as NSArray)
            }
        }

        guard let identifier = createdIdentifier,
              let collection = PHAssetCollection.fetchAssetCollections(
                  withLocalIdentifiers: [identifier],
                  options: nil
              ).firstObject else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.album",
                code: 2005,
                userInfo: [NSLocalizedDescriptionKey: "相册创建失败，请重试"]
            )
        }

        return AlbumSummary(
            id: collection.localIdentifier,
            title: collection.localizedTitle ?? trimmed,
            count: capturedAssets.count,
            isEditable: collection.canPerform(.addContent),
            collection: collection
        )
    }

    static func fetchAlbumCover(collection: PHAssetCollection, targetSize: CGSize) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1

        guard let asset = PHAsset.fetchAssets(in: collection, options: options).firstObject else {
            return nil
        }

        let safeSize: CGSize
        if targetSize.width.isFinite, targetSize.height.isFinite, targetSize.width > 0, targetSize.height > 0 {
            safeSize = targetSize
        } else {
            safeSize = CGSize(width: 240, height: 240)
        }

        let requestOptions = PHImageRequestOptions()
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.resizeMode = .fast
        requestOptions.isNetworkAccessAllowed = false

        let manager = PHImageManager.default()
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<UIImage?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestImage(
                    for: asset,
                    targetSize: safeSize,
                    contentMode: .aspectFill,
                    options: requestOptions
                ) { image, info in
                    let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    let hasError = info?[PHImageErrorKey] != nil
                    if isDegraded && !isCancelled && !hasError {
                        return
                    }
                    once.resume(returning: isCancelled ? nil : image)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }
}
