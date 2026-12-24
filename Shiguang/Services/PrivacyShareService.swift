import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

enum PrivacyShareService {
    private nonisolated static let tempFolderName = "ShiguangPrivacyShare"

    nonisolated static func strippedImageProperties(from source: [CFString: Any]) -> [CFString: Any] {
        let allowedKeys: Set<CFString> = [
            kCGImagePropertyOrientation,
            kCGImagePropertyDPIWidth,
            kCGImagePropertyDPIHeight,
            kCGImagePropertyColorModel,
            kCGImagePropertyProfileName,
            kCGImagePropertyPixelWidth,
            kCGImagePropertyPixelHeight,
            kCGImagePropertyDepth,
            kCGImagePropertyHasAlpha
        ]

        var sanitized: [CFString: Any] = [:]
        for (key, value) in source where allowedKeys.contains(key) {
            sanitized[key] = value
        }
        return sanitized
    }

    static func exportCleanShareItems(for asset: PHAsset) async -> [Any] {
        guard !Task.isCancelled else { return [] }

        let shareRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(tempFolderName, isDirectory: true)
        await Task.detached(priority: .utility) {
            Self.cleanupStaleFiles(in: shareRoot, olderThan: 600)
        }.value

        guard !Task.isCancelled else { return [] }

        if asset.mediaType == .video {
            if let url = await exportCleanVideo(asset: asset, shareRoot: shareRoot) {
                return [url]
            }
            return []
        }

        if let url = await exportCleanImage(asset: asset, shareRoot: shareRoot) {
            return [url]
        }
        return []
    }

    private static func exportCleanImage(asset: PHAsset, shareRoot: URL) async -> URL? {
        guard let rawData = await requestImageData(for: asset), !Task.isCancelled else {
            return nil
        }

        let dirURL = shareRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outputURL = dirURL.appendingPathComponent("shared_photo.jpg")

        return await Task.detached(priority: .utility) { () -> URL? in
            guard let source = CGImageSourceCreateWithData(rawData as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return nil
            }
            let rawProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
            var cleanProps = Self.strippedImageProperties(from: rawProps)
            cleanProps[kCGImageDestinationLossyCompressionQuality] = 0.90

            let fm = FileManager.default
            do {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
            } catch {
                return nil
            }

            guard let destination = CGImageDestinationCreateWithURL(
                outputURL as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                try? fm.removeItem(at: dirURL)
                return nil
            }

            CGImageDestinationAddImage(destination, cgImage, cleanProps as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                try? fm.removeItem(at: dirURL)
                return nil
            }
            return outputURL
        }.value
    }

    private static func determineCompatibility(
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

    private static func exportCleanVideo(asset: PHAsset, shareRoot: URL) async -> URL? {
        guard let avAsset = await requestAVAsset(for: asset), !Task.isCancelled else {
            return nil
        }

        let preset: String
        if await determineCompatibility(
            preset: AVAssetExportPresetPassthrough,
            asset: avAsset,
            outputFileType: .mp4
        ) {
            preset = AVAssetExportPresetPassthrough
        } else {
            preset = AVAssetExportPresetHighestQuality
        }

        guard let session = AVAssetExportSession(asset: avAsset, presetName: preset) else {
            return nil
        }

        let dirURL = shareRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outputURL = dirURL.appendingPathComponent("shared_video.mp4")
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.metadata = []
        session.metadataItemFilter = AVMetadataItemFilter.forSharing()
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

        guard status == .completed, !Task.isCancelled else {
            try? fm.removeItem(at: dirURL)
            return nil
        }
        return outputURL
    }

    private static func requestImageData(for asset: PHAsset) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        let manager = PHImageManager.default()
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<Data?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    once.resume(returning: isCancelled ? nil : data)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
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

    private nonisolated static func cleanupStaleFiles(in rootURL: URL, olderThan maxAge: TimeInterval) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-maxAge)
        for child in children {
            let modified = (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff {
                try? fm.removeItem(at: child)
            }
        }
    }
}
