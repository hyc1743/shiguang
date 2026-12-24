import Foundation
import Photos

enum LiveToStillService {
    static func convertToStill(item: MediaItem) async throws -> LiveToStillResult {
        guard !Task.isCancelled else { throw CancellationError() }
        guard item.asset.mediaSubtypes.contains(.photoLive) else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.livetostill",
                code: 3001,
                userInfo: [NSLocalizedDescriptionKey: "该项目不是实况照片"]
            )
        }

        let asset = item.asset
        let resources = await Task.detached(priority: .utility) {
            PHAssetResource.assetResources(for: asset)
        }.value

        guard !Task.isCancelled else { throw CancellationError() }

        let photoResource = resources.first(where: { $0.type == .fullSizePhoto })
            ?? resources.first(where: { $0.type == .photo })
            ?? resources.first(where: { $0.type == .alternatePhoto })

        guard let photoResource else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.livetostill",
                code: 3002,
                userInfo: [NSLocalizedDescriptionKey: "未找到静态图像资源"]
            )
        }

        let pairedVideoResource = resources.first(where: { $0.type == .fullSizePairedVideo })
            ?? resources.first(where: { $0.type == .pairedVideo })
        let estimatedSavedBytes = pairedVideoResource.map(resourceFileSize(for:)) ?? 0

        let photoData = try await readResourceData(for: photoResource)
        guard !photoData.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.livetostill",
                code: 3003,
                userInfo: [NSLocalizedDescriptionKey: "静态图像数据为空"]
            )
        }

        guard !Task.isCancelled else { throw CancellationError() }

        // Collect editable custom albums containing the original Live Photo.
        let collectionsResult = PHAssetCollection.fetchAssetCollectionsContaining(
            asset,
            with: .album,
            options: nil
        )
        var targetAlbums: [PHAssetCollection] = []
        collectionsResult.enumerateObjects { collection, _, _ in
            if collection.canPerform(.addContent) {
                targetAlbums.append(collection)
            }
        }

        let originalDate = asset.creationDate
        let originalLocation = asset.location
        let originalFavorite = asset.isFavorite
        let uniformTypeIdentifier = photoResource.uniformTypeIdentifier
        let originalFilename = photoResource.originalFilename
        let albumsToUpdate = targetAlbums

        var createdLocalID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let creationRequest = PHAssetCreationRequest.forAsset()
            let resourceOptions = PHAssetResourceCreationOptions()
            if !uniformTypeIdentifier.isEmpty {
                resourceOptions.uniformTypeIdentifier = uniformTypeIdentifier
            }
            if !originalFilename.isEmpty {
                resourceOptions.originalFilename = originalFilename
            }
            creationRequest.addResource(with: .photo, data: photoData, options: resourceOptions)
            if let originalDate {
                creationRequest.creationDate = originalDate
            }
            if let originalLocation {
                creationRequest.location = originalLocation
            }
            creationRequest.isFavorite = originalFavorite

            if let placeholder = creationRequest.placeholderForCreatedAsset {
                createdLocalID = placeholder.localIdentifier
                for album in albumsToUpdate {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
        }

        guard let createdStillID = createdLocalID, !createdStillID.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.livetostill",
                code: 3004,
                userInfo: [NSLocalizedDescriptionKey: "创建静态照片失败"]
            )
        }

        // Never delete the original Live Photo here — caller queues it in PendingTrashStore.
        return LiveToStillResult(
            originalID: item.id,
            createdStillID: createdStillID,
            estimatedSavedBytes: estimatedSavedBytes
        )
    }

    private static func readResourceData(for resource: PHAssetResource) async throws -> Data {
        guard !Task.isCancelled else { throw CancellationError() }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let cancellation = AssetResourceCancellation()
        let buffer = DataBuffer()
        let once = ResumeOnce<Result<Data, Error>>()

        let result: Result<Data, Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: .failure(CancellationError()))
                    return
                }
                let requestID = PHAssetResourceManager.default().requestData(
                    for: resource,
                    options: options,
                    dataReceivedHandler: { chunk in
                        buffer.append(chunk)
                    },
                    completionHandler: { error in
                        if let error {
                            once.resume(returning: .failure(error))
                        } else {
                            once.resume(returning: .success(buffer.takeData()))
                        }
                    }
                )
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: .failure(CancellationError()))
        }

        return try result.get()
    }

    private static func resourceFileSize(for resource: PHAssetResource) -> Int64 {
        let selector = NSSelectorFromString("fileSize")
        guard resource.responds(to: selector),
              let rawValue = resource.value(forKey: "fileSize") else {
            return 0
        }
        if let int64Value = rawValue as? Int64 {
            return max(0, int64Value)
        }
        if let number = rawValue as? NSNumber {
            return max(0, number.int64Value)
        }
        return 0
    }
}

private final class DataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func takeData() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
