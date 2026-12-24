import CoreLocation
import Foundation
import Photos
import UIKit
import WidgetKit

enum WidgetBridgeService {
    static let appGroupID = "group.io.github.hyc1743.shiguang"
    static let snapshotFilename = "widget_snapshot.json"
    static let imageFilename = "widget_photo.jpg"

    static func updateSnapshot(using photoService: PhotoLibraryService, enabled: Bool) async {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) else {
            return
        }

        let jsonURL = containerURL.appendingPathComponent(snapshotFilename)
        let imageURL = containerURL.appendingPathComponent(imageFilename)

        if !enabled {
            await Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: jsonURL)
                try? FileManager.default.removeItem(at: imageURL)
            }.value
            WidgetCenter.shared.reloadAllTimelines()
            return
        }

        let canRead = await MainActor.run { photoService.authorizationState.canReadAssets }
        guard canRead else { return }

        let pick: (item: MediaItem, isOnThisDay: Bool)? = await MainActor.run {
            let history = photoService.fetchOnThisDayHistory()
            if let memory = history.first(where: { !$0.isVideo }) {
                return (memory, true)
            }
            if let random = photoService.sampleBatch(
                category: .photos,
                size: 1,
                seenIDs: [],
                prioritizeUnseen: false
            ).first {
                return (random, false)
            }
            return nil
        }

        guard let pick else { return }

        guard let image = await photoService.requestImage(
            for: pick.item.asset,
            targetSize: CGSize(width: 600, height: 600),
            contentMode: .aspectFill,
            allowNetwork: false
        ) else {
            return
        }

        let locationText: String?
        if let location = pick.item.asset.location,
           CLLocationCoordinate2DIsValid(location.coordinate) {
            locationText = await LocationGeocoderService.shared.resolve(location: location)?.shortText
        } else {
            locationText = nil
        }

        let payload = WidgetSnapshotPayload(
            assetID: pick.item.id,
            dateText: Formatters.formatDayHeader(pick.item.creationDate ?? Date()),
            relativeText: pick.item.relativeDateText,
            locationText: locationText,
            isOnThisDay: pick.isOnThisDay,
            updatedAt: Date()
        )

        let didWrite = await Task.detached(priority: .utility) { () -> Bool in
            let resized = downscaleIfNeeded(image, maxDimension: 600)
            guard let jpegData = resized.jpegData(compressionQuality: 0.78),
                  let jsonData = try? JSONEncoder().encode(payload) else {
                return false
            }
            do {
                try jpegData.write(to: imageURL, options: [.atomic])
                try jsonData.write(to: jsonURL, options: [.atomic])
                return true
            } catch {
                return false
            }
        }.value

        if didWrite {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private nonisolated static func downscaleIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return image
        }
        let maxSide = max(size.width, size.height)
        guard maxSide > maxDimension else { return image }
        let ratio = maxDimension / maxSide
        let targetSize = CGSize(width: max(1, (size.width * ratio).rounded()), height: max(1, (size.height * ratio).rounded()))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
