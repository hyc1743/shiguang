import CoreLocation
import Foundation
import Photos

enum FootprintService {
    nonisolated static func clusterLocations(
        points: [(id: String, lat: Double, lon: Double)],
        cellDegrees: Double = 0.25
    ) -> [FootprintCluster] {
        guard cellDegrees.isFinite, cellDegrees > 0, !points.isEmpty else {
            return []
        }

        struct Bucket {
            var latSum: Double = 0
            var lonSum: Double = 0
            var ids: [String] = []
        }

        var buckets: [String: Bucket] = [:]
        let posix = Locale(identifier: "en_US_POSIX")

        for point in points {
            guard !point.id.isEmpty,
                  point.lat.isFinite,
                  point.lon.isFinite else {
                continue
            }
            let coord = CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
            guard CLLocationCoordinate2DIsValid(coord) else { continue }

            let rawLatCell = (point.lat / cellDegrees).rounded()
            let rawLonCell = (point.lon / cellDegrees).rounded()
            guard rawLatCell.isFinite,
                  rawLonCell.isFinite,
                  abs(rawLatCell) < Double(Int.max / 2),
                  abs(rawLonCell) < Double(Int.max / 2) else {
                continue
            }

            let latKey = Double(Int(rawLatCell)) * cellDegrees
            let lonKey = Double(Int(rawLonCell)) * cellDegrees
            let cellKey = String(format: "%.2f,%.2f", locale: posix, latKey, lonKey)

            var bucket = buckets[cellKey] ?? Bucket()
            bucket.latSum += point.lat
            bucket.lonSum += point.lon
            bucket.ids.append(point.id)
            buckets[cellKey] = bucket
        }

        let clusters = buckets.compactMap { key, bucket -> FootprintCluster? in
            guard let representative = bucket.ids.first, !bucket.ids.isEmpty else { return nil }
            let count = Double(bucket.ids.count)
            let avgLat = bucket.latSum / count
            let avgLon = bucket.lonSum / count
            guard avgLat.isFinite, avgLon.isFinite,
                  CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: avgLat, longitude: avgLon)) else {
                return nil
            }
            return FootprintCluster(
                id: key,
                latitude: avgLat,
                longitude: avgLon,
                assetIDs: bucket.ids,
                representativeID: representative
            )
        }

        return clusters.sorted { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs.id < rhs.id
        }
    }

    static func fetchClusters(
        excludedAssetIDs: Set<String> = [],
        excludeFavorites: Bool = false
    ) async -> [FootprintCluster] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return []
        }

        return await Task.detached(priority: .userInitiated) { () -> [FootprintCluster] in
            let options = PHFetchOptions()
            options.predicate = NSPredicate(
                format: "mediaType == %d OR mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

            let result = PHAsset.fetchAssets(with: options)
            var points: [(id: String, lat: Double, lon: Double)] = []
            result.enumerateObjects { asset, _, _ in
                let id = asset.localIdentifier
                if !excludedAssetIDs.isEmpty && excludedAssetIDs.contains(id) {
                    return
                }
                if excludeFavorites && asset.isFavorite {
                    return
                }
                guard let location = asset.location else { return }
                let coord = location.coordinate
                guard CLLocationCoordinate2DIsValid(coord) else { return }
                points.append((id: id, lat: coord.latitude, lon: coord.longitude))
            }

            return Self.clusterLocations(points: points, cellDegrees: 0.25)
        }.value
    }
}
