import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

enum CompressionService {
    static func compress(item: MediaItem, preset: MediaCompressionPreset) async throws -> MediaCompressionResult {
        guard !Task.isCancelled else { throw CancellationError() }
        guard preset.isVideo == item.isVideo else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4001,
                userInfo: [NSLocalizedDescriptionKey: "压缩预设与媒体类型不匹配"]
            )
        }

        if preset.isVideo {
            return try await compressVideo(item: item, preset: preset)
        } else {
            return try await compressPhoto(item: item, preset: preset)
        }
    }

    // MARK: - Video Compression

    private static func compressVideo(item: MediaItem, preset: MediaCompressionPreset) async throws -> MediaCompressionResult {
        let asset = item.asset
        let originalBytes = await readPrimaryResourceBytes(for: asset, isVideo: true)

        let avAsset = await requestAVAsset(for: asset)
        guard let avAsset else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4002,
                userInfo: [NSLocalizedDescriptionKey: "无法读取视频资源"]
            )
        }

        let candidates: [String]
        switch preset {
        case .videoHEVC1080p:
            candidates = [AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1920x1080, AVAssetExportPresetMediumQuality]
        case .video1080p:
            candidates = [AVAssetExportPreset1920x1080, AVAssetExportPresetMediumQuality]
        case .video720p:
            candidates = [AVAssetExportPreset1280x720, AVAssetExportPresetMediumQuality]
        case .photo2048, .photo1600:
            candidates = [AVAssetExportPresetMediumQuality]
        }

        var chosenPreset: String?
        for candidate in candidates {
            if await determineCompatibility(preset: candidate, asset: avAsset, outputFileType: .mp4) {
                chosenPreset = candidate
                break
            }
        }

        guard let exportPreset = chosenPreset,
              let session = AVAssetExportSession(asset: avAsset, presetName: exportPreset) else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4003,
                userInfo: [NSLocalizedDescriptionKey: "设备不支持该视频压缩格式"]
            )
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shiguang_comp_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        session.outputURL = tempURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        let exportBox = ExportSessionBox(session: session)
        let once = ResumeOnce<AVAssetExportSession.Status>()
        let status = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    exportBox.cancel()
                    once.resume(returning: .cancelled)
                    return
                }
                session.exportAsynchronously {
                    once.resume(returning: exportBox.status)
                }
            }
        } onCancel: {
            exportBox.cancel()
            once.resume(returning: .cancelled)
        }

        if Task.isCancelled || status == .cancelled {
            throw CancellationError()
        }
        guard status == .completed else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4004,
                userInfo: [NSLocalizedDescriptionKey: "视频压缩失败，请重试"]
            )
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
        let compressedBytes = max(0, (attrs?[.size] as? NSNumber)?.int64Value ?? 0)
        guard compressedBytes > 0 else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4005,
                userInfo: [NSLocalizedDescriptionKey: "压缩输出文件为空"]
            )
        }
        if originalBytes > 0 && compressedBytes >= originalBytes {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4006,
                userInfo: [NSLocalizedDescriptionKey: "压缩后体积未减小，已自动跳过"]
            )
        }

        let editableAlbums = fetchEditableContainingAlbums(for: asset)
        let originalDate = asset.creationDate
        let originalLocation = asset.location
        let originalFavorite = asset.isFavorite
        var createdID: String?

        try await PHPhotoLibrary.shared().performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            let resourceOptions = PHAssetResourceCreationOptions()
            resourceOptions.shouldMoveFile = false
            creation.addResource(with: .video, fileURL: tempURL, options: resourceOptions)
            if let originalDate {
                creation.creationDate = originalDate
            }
            if let originalLocation {
                creation.location = originalLocation
            }
            creation.isFavorite = originalFavorite

            if let placeholder = creation.placeholderForCreatedAsset {
                createdID = placeholder.localIdentifier
                for album in editableAlbums {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
        }

        guard let finalID = createdID, !finalID.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4007,
                userInfo: [NSLocalizedDescriptionKey: "保存压缩视频失败"]
            )
        }

        // Never deletes the original asset — caller queues it in PendingTrashStore.
        return MediaCompressionResult(
            originalID: item.id,
            createdID: finalID,
            originalBytes: max(originalBytes, compressedBytes),
            compressedBytes: compressedBytes
        )
    }

    // MARK: - Photo Compression (Preserves EXIF / TIFF / GPS / Orientation)

    private static func compressPhoto(item: MediaItem, preset: MediaCompressionPreset) async throws -> MediaCompressionResult {
        let asset = item.asset
        let resources = await Task.detached(priority: .utility) {
            PHAssetResource.assetResources(for: asset)
        }.value

        let photoResource = resources.first(where: { $0.type == .fullSizePhoto })
            ?? resources.first(where: { $0.type == .photo })
            ?? resources.first(where: { $0.type == .alternatePhoto })

        guard let photoResource else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4010,
                userInfo: [NSLocalizedDescriptionKey: "未找到照片原始资源"]
            )
        }

        let originalData = try await readResourceData(for: photoResource)
        guard !originalData.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4011,
                userInfo: [NSLocalizedDescriptionKey: "照片原始数据为空"]
            )
        }

        let kvcBytes = resourceFileSize(for: photoResource)
        let originalBytes = max(kvcBytes, Int64(originalData.count))
        let maxLongEdge: CGFloat = (preset == .photo2048) ? 2_048 : 1_600
        let quality: Double = (preset == .photo2048) ? 0.80 : 0.72
        let sourceUTI = photoResource.uniformTypeIdentifier

        let encoded = await Task.detached(priority: .utility) { () -> (data: Data, uti: String)? in
            Self.reencodePhotoPreservingMetadata(
                from: originalData,
                sourceUTI: sourceUTI,
                maxLongEdge: maxLongEdge,
                quality: quality
            )
        }.value

        guard let encoded, !encoded.data.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4012,
                userInfo: [NSLocalizedDescriptionKey: "照片压缩编码失败"]
            )
        }

        let compressedBytes = Int64(encoded.data.count)
        if originalBytes > 0 && compressedBytes >= originalBytes {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4013,
                userInfo: [NSLocalizedDescriptionKey: "压缩后体积未减小，已自动跳过"]
            )
        }

        let editableAlbums = fetchEditableContainingAlbums(for: asset)
        let originalDate = asset.creationDate
        let originalLocation = asset.location
        let originalFavorite = asset.isFavorite
        let baseName = (photoResource.originalFilename as NSString).deletingPathExtension
        let ext = (encoded.uti == UTType.heic.identifier) ? "HEIC" : "JPG"
        let newFilename = baseName.isEmpty ? "compressed.\(ext)" : "\(baseName).\(ext)"
        var createdID: String?

        try await PHPhotoLibrary.shared().performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            let resourceOptions = PHAssetResourceCreationOptions()
            resourceOptions.uniformTypeIdentifier = encoded.uti
            resourceOptions.originalFilename = newFilename
            creation.addResource(with: .photo, data: encoded.data, options: resourceOptions)
            if let originalDate {
                creation.creationDate = originalDate
            }
            if let originalLocation {
                creation.location = originalLocation
            }
            creation.isFavorite = originalFavorite

            if let placeholder = creation.placeholderForCreatedAsset {
                createdID = placeholder.localIdentifier
                for album in editableAlbums {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
        }

        guard let finalID = createdID, !finalID.isEmpty else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.compression",
                code: 4014,
                userInfo: [NSLocalizedDescriptionKey: "保存压缩照片失败"]
            )
        }

        return MediaCompressionResult(
            originalID: item.id,
            createdID: finalID,
            originalBytes: originalBytes,
            compressedBytes: compressedBytes
        )
    }

    private nonisolated static func reencodePhotoPreservingMetadata(
        from data: Data,
        sourceUTI: String,
        maxLongEdge: CGFloat,
        quality: Double
    ) -> (data: Data, uti: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let sourceProperties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxLongEdge,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let supportedTypes = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        let targetUTI: String
        if sourceUTI == UTType.heic.identifier && supportedTypes.contains(UTType.heic.identifier) {
            targetUTI = UTType.heic.identifier
        } else {
            targetUTI = UTType.jpeg.identifier
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            targetUTI as CFString,
            1,
            nil
        ) else {
            return nil
        }

        var mergedProperties = sourceProperties
        mergedProperties[kCGImageDestinationLossyCompressionQuality] = quality
        mergedProperties[kCGImagePropertyPixelWidth] = cgImage.width
        mergedProperties[kCGImagePropertyPixelHeight] = cgImage.height
        if var exif = mergedProperties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if exif[kCGImagePropertyExifPixelXDimension] != nil {
                exif[kCGImagePropertyExifPixelXDimension] = cgImage.width
            }
            if exif[kCGImagePropertyExifPixelYDimension] != nil {
                exif[kCGImagePropertyExifPixelYDimension] = cgImage.height
            }
            mergedProperties[kCGImagePropertyExifDictionary] = exif
        }

        CGImageDestinationAddImage(destination, cgImage, mergedProperties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return (mutableData as Data, targetUTI)
    }

    // MARK: - Helpers

    private nonisolated static func determineCompatibility(
        preset: String,
        asset: AVAsset,
        outputFileType: AVFileType
    ) async -> Bool {
        let once = ResumeOnce<Bool>()
        return await withCheckedContinuation { continuation in
            once.attach(continuation)
            AVAssetExportSession.determineCompatibility(
                ofExportPreset: preset,
                with: asset,
                outputFileType: outputFileType
            ) { compatible in
                once.resume(returning: compatible)
            }
        }
    }

    private static func fetchEditableContainingAlbums(for asset: PHAsset) -> [PHAssetCollection] {
        let collections = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        var result: [PHAssetCollection] = []
        collections.enumerateObjects { collection, _, _ in
            if collection.canPerform(.addContent) {
                result.append(collection)
            }
        }
        return result
    }

    private static func readPrimaryResourceBytes(for asset: PHAsset, isVideo: Bool) async -> Int64 {
        await Task.detached(priority: .utility) {
            let resources = PHAssetResource.assetResources(for: asset)
            let preferred: PHAssetResource?
            if isVideo {
                preferred = resources.first(where: { $0.type == .fullSizeVideo })
                    ?? resources.first(where: { $0.type == .video })
            } else {
                preferred = resources.first(where: { $0.type == .fullSizePhoto })
                    ?? resources.first(where: { $0.type == .photo })
            }
            return preferred.map(resourceFileSize(for:)) ?? 0
        }.value
    }

    private static func readResourceData(for resource: PHAssetResource) async throws -> Data {
        guard !Task.isCancelled else { throw CancellationError() }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let cancellation = AssetResourceCancellation()
        let buffer = CompressionDataBuffer()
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

    private static func requestAVAsset(for asset: PHAsset) async -> AVAsset? {
        guard !Task.isCancelled else { return nil }
        let options = PHVideoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        let manager = PHImageManager.default()
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<AVAsset?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    once.resume(returning: isCancelled ? nil : avAsset)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }

    private nonisolated static func resourceFileSize(for resource: PHAssetResource) -> Int64 {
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

private final class CompressionDataBuffer: @unchecked Sendable {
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
