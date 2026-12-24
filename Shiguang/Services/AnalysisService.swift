import CoreGraphics
import Foundation
import Photos
import UIKit
import Vision

enum AnalysisService {
    // MARK: - Pure Testable Helpers

    nonisolated static func computeLaplacianVariance(grayscale: [UInt8], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, grayscale.count >= width * height else { return 0 }

        var sum: Double = 0
        var sumSq: Double = 0
        var count: Int = 0

        for y in 1..<(height - 1) {
            let rowOffset = y * width
            let upOffset = (y - 1) * width
            let downOffset = (y + 1) * width
            for x in 1..<(width - 1) {
                let center = Int(grayscale[rowOffset + x])
                let laplacian = Double(
                    Int(grayscale[upOffset + x]) +
                    Int(grayscale[downOffset + x]) +
                    Int(grayscale[rowOffset + x - 1]) +
                    Int(grayscale[rowOffset + x + 1]) -
                    4 * center
                )
                sum += laplacian
                sumSq += laplacian * laplacian
                count += 1
            }
        }

        guard count > 0 else { return 0 }
        let n = Double(count)
        let mean = sum / n
        let variance = (sumSq / n) - (mean * mean)
        guard variance.isFinite else { return 0 }
        return max(0, variance)
    }

    nonisolated static func computeMeanLuminance(grayscale: [UInt8], width: Int, height: Int) -> Double {
        guard width > 0, height > 0 else { return 0 }
        let pixelCount = min(grayscale.count, width * height)
        guard pixelCount > 0 else { return 0 }

        var total: Double = 0
        for index in 0..<pixelCount {
            total += Double(grayscale[index])
        }
        let mean = total / (Double(pixelCount) * 255.0)
        guard mean.isFinite else { return 0 }
        return min(1.0, max(0.0, mean))
    }

    nonisolated static func classifyQuality(
        sharpness: Double,
        luminance: Double,
        sensitivity: BlurSensitivity
    ) -> ImageQualityIssue? {
        guard sharpness.isFinite, luminance.isFinite else { return nil }

        let blurThreshold: Double
        let darkThreshold: Double
        let brightThreshold: Double

        switch sensitivity {
        case .strict:
            blurThreshold = 35
            darkThreshold = 0.08
            brightThreshold = 0.94
        case .balanced:
            blurThreshold = 75
            darkThreshold = 0.12
            brightThreshold = 0.90
        case .loose:
            blurThreshold = 135
            darkThreshold = 0.17
            brightThreshold = 0.85
        }

        if luminance < darkThreshold {
            return .dark
        }
        if luminance > brightThreshold {
            return .bright
        }
        if sharpness < blurThreshold {
            return .blurry
        }
        return nil
    }

    nonisolated static func clusterByDistance(
        ids: [String],
        distances: (Int, Int) -> Float?,
        maxDistance: Float
    ) -> [[Int]] {
        let count = ids.count
        guard count >= 2, maxDistance.isFinite, maxDistance >= 0 else { return [] }

        var parent = Array(0..<count)
        var rank = [Int](repeating: 0, count: count)

        func find(_ x: Int) -> Int {
            var root = x
            while parent[root] != root {
                root = parent[root]
            }
            var node = x
            while parent[node] != root {
                let next = parent[node]
                parent[node] = root
                node = next
            }
            return root
        }

        func union(_ a: Int, _ b: Int) {
            let rootA = find(a)
            let rootB = find(b)
            guard rootA != rootB else { return }
            if rank[rootA] < rank[rootB] {
                parent[rootA] = rootB
            } else if rank[rootA] > rank[rootB] {
                parent[rootB] = rootA
            } else {
                parent[rootB] = rootA
                rank[rootA] += 1
            }
        }

        for i in 0..<count {
            for j in (i + 1)..<count {
                if let distance = distances(i, j),
                   distance.isFinite,
                   distance >= 0,
                   distance <= maxDistance {
                    union(i, j)
                }
            }
        }

        var buckets: [Int: [Int]] = [:]
        for index in 0..<count {
            let root = find(index)
            buckets[root, default: []].append(index)
        }

        return buckets.values
            .filter { $0.count >= 2 }
            .map { $0.sorted() }
            .sorted { ($0.first ?? 0) < ($1.first ?? 0) }
    }

    // MARK: - On-Device Scanning (Strictly Local, Zero iCloud Downloads)

    static func scanSimilarPhotos(
        items: [MediaItem],
        threshold: SimilarityThreshold,
        photoService: PhotoLibraryService,
        onProgress: @escaping @MainActor (Int, Int) -> Void
    ) async -> [SimilarityGroup] {
        let photos = items.filter { !$0.isVideo }
        let total = photos.count
        guard total >= 2 else {
            await onProgress(total, total)
            return []
        }

        await onProgress(0, total)

        var burstBuckets: [String: [MediaItem]] = [:]
        var nonBurstPhotos: [MediaItem] = []
        nonBurstPhotos.reserveCapacity(total)

        for item in photos {
            if let burstID = item.asset.burstIdentifier, !burstID.isEmpty {
                burstBuckets[burstID, default: []].append(item)
            } else {
                nonBurstPhotos.append(item)
            }
        }

        var groups: [SimilarityGroup] = []
        var processed = 0
        let thumbSize = CGSize(width: 256, height: 256)

        // Phase 1: Native burst groups
        for (burstID, burstItems) in burstBuckets {
            guard !Task.isCancelled else { return groups }
            if burstItems.count < 2 {
                nonBurstPhotos.append(contentsOf: burstItems)
                continue
            }

            var scores: [String: Double] = [:]
            for item in burstItems {
                guard !Task.isCancelled else { return groups }
                if let image = await photoService.requestImage(
                    for: item.asset,
                    targetSize: thumbSize,
                    contentMode: .aspectFit,
                    allowNetwork: false
                ) {
                    let metrics = await computeMetricsOffMain(for: image, includeFeaturePrint: false)
                    scores[item.id] = metrics.sharpness
                } else {
                    scores[item.id] = 0
                }
                processed += 1
                if processed == total || processed % 4 == 0 {
                    await onProgress(min(processed, total), total)
                }
            }

            let ordered = burstItems.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
            let bestID = pickBestItemID(in: ordered, scores: scores)
            groups.append(
                SimilarityGroup(
                    id: "burst-\(burstID)",
                    reason: "连拍",
                    items: ordered,
                    bestPickID: bestID,
                    sharpnessScores: scores
                )
            )
        }

        // Phase 2: Vision feature prints for non-burst photos
        let orderedCandidates = nonBurstPhotos.sorted {
            ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast)
        }

        var analyzed: [AnalyzedFeature] = []
        analyzed.reserveCapacity(orderedCandidates.count)

        for item in orderedCandidates {
            guard !Task.isCancelled else { return groups }
            if let image = await photoService.requestImage(
                for: item.asset,
                targetSize: thumbSize,
                contentMode: .aspectFit,
                allowNetwork: false
            ) {
                let metrics = await computeMetricsOffMain(for: image, includeFeaturePrint: true)
                if let observation = metrics.featurePrint {
                    analyzed.append(
                        AnalyzedFeature(
                            item: item,
                            sharpness: metrics.sharpness,
                            observation: observation
                        )
                    )
                }
            }
            processed += 1
            if processed == total || processed % 4 == 0 {
                await onProgress(min(processed, total), total)
            }
        }

        guard !Task.isCancelled else { return groups }
        await onProgress(total, total)

        if analyzed.count >= 2 {
            let ids = analyzed.map { $0.item.id }
            let useWindow = analyzed.count > 1_000
            let windowSize = 80
            let maxDistance = threshold.maxDistance

            let clusters = clusterByDistance(
                ids: ids,
                distances: { i, j in
                    if useWindow && abs(j - i) > windowSize {
                        return nil
                    }
                    var distance: Float = .greatestFiniteMagnitude
                    do {
                        try analyzed[i].observation.computeDistance(&distance, to: analyzed[j].observation)
                        return distance.isFinite ? distance : nil
                    } catch {
                        return nil
                    }
                },
                maxDistance: maxDistance
            )

            for cluster in clusters {
                let clusterItems = cluster.map { analyzed[$0].item }
                var scores: [String: Double] = [:]
                scores.reserveCapacity(cluster.count)
                for index in cluster {
                    scores[analyzed[index].item.id] = analyzed[index].sharpness
                }
                let bestID = pickBestItemID(in: clusterItems, scores: scores)
                let seedID = clusterItems.first?.id ?? UUID().uuidString
                groups.append(
                    SimilarityGroup(
                        id: "sim-\(seedID)",
                        reason: "相似照片",
                        items: clusterItems,
                        bestPickID: bestID,
                        sharpnessScores: scores
                    )
                )
            }
        }

        groups.sort { lhs, rhs in
            if lhs.reason != rhs.reason {
                return lhs.reason == "连拍"
            }
            let leftDate = lhs.items.compactMap(\.creationDate).max() ?? .distantPast
            let rightDate = rhs.items.compactMap(\.creationDate).max() ?? .distantPast
            return leftDate > rightDate
        }
        return groups
    }

    static func scanBlurryPhotos(
        items: [MediaItem],
        sensitivity: BlurSensitivity,
        photoService: PhotoLibraryService,
        onProgress: @escaping @MainActor (Int, Int) -> Void
    ) async -> [BlurCandidate] {
        // Skip videos and screenshots (dark-mode UI screenshots produce false dark hits).
        let eligible = items.filter { item in
            !item.isVideo && !item.asset.mediaSubtypes.contains(.photoScreenshot)
        }
        let total = eligible.count
        guard total > 0 else {
            await onProgress(0, 0)
            return []
        }

        await onProgress(0, total)

        var candidates: [BlurCandidate] = []
        let thumbSize = CGSize(width: 256, height: 256)

        for (index, item) in eligible.enumerated() {
            guard !Task.isCancelled else { return candidates }
            if let image = await photoService.requestImage(
                for: item.asset,
                targetSize: thumbSize,
                contentMode: .aspectFit,
                allowNetwork: false
            ) {
                let metrics = await computeMetricsOffMain(for: image, includeFeaturePrint: false)
                if let issue = classifyQuality(
                    sharpness: metrics.sharpness,
                    luminance: metrics.luminance,
                    sensitivity: sensitivity
                ) {
                    candidates.append(
                        BlurCandidate(
                            id: item.id,
                            item: item,
                            sharpnessScore: metrics.sharpness,
                            meanLuminance: metrics.luminance,
                            issue: issue
                        )
                    )
                }
            }

            let done = index + 1
            if done == total || done % 5 == 0 {
                await onProgress(done, total)
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.issue != rhs.issue {
                return lhs.issue.rawValue < rhs.issue.rawValue
            }
            switch lhs.issue {
            case .dark:
                return lhs.meanLuminance < rhs.meanLuminance
            case .bright:
                return lhs.meanLuminance > rhs.meanLuminance
            case .blurry:
                return lhs.sharpnessScore < rhs.sharpnessScore
            }
        }

        return candidates
    }

    // MARK: - Private Image Metrics

    private static func pickBestItemID(in items: [MediaItem], scores: [String: Double]) -> String {
        let best = items.max { lhs, rhs in
            let leftScore = scores[lhs.id] ?? 0
            let rightScore = scores[rhs.id] ?? 0
            if abs(leftScore - rightScore) > 0.01 {
                return leftScore < rightScore
            }
            if lhs.isFavorite != rhs.isFavorite {
                return !lhs.isFavorite && rhs.isFavorite
            }
            return (lhs.pixelWidth * lhs.pixelHeight) < (rhs.pixelWidth * rhs.pixelHeight)
        }
        return best?.id ?? items.first?.id ?? ""
    }

    private static func computeMetricsOffMain(
        for image: UIImage,
        includeFeaturePrint: Bool
    ) async -> ImageMetrics {
        await Task.detached(priority: .utility) { () -> ImageMetrics in
            autoreleasepool {
                guard let normalizedCG = normalizedCGImage(from: image, maxDimension: 160) else {
                    return ImageMetrics(sharpness: 0, luminance: 0.5, featurePrint: nil)
                }

                let grayscale = extractGrayscale(from: normalizedCG)
                let sharpness: Double
                let luminance: Double
                if let grayscale {
                    sharpness = computeLaplacianVariance(
                        grayscale: grayscale.pixels,
                        width: grayscale.width,
                        height: grayscale.height
                    )
                    luminance = computeMeanLuminance(
                        grayscale: grayscale.pixels,
                        width: grayscale.width,
                        height: grayscale.height
                    )
                } else {
                    sharpness = 0
                    luminance = 0.5
                }

                let featurePrint: VNFeaturePrintObservation?
                if includeFeaturePrint {
                    featurePrint = computeFeaturePrint(for: normalizedCG)
                } else {
                    featurePrint = nil
                }

                return ImageMetrics(
                    sharpness: sharpness,
                    luminance: luminance,
                    featurePrint: featurePrint
                )
            }
        }.value
    }

    private nonisolated static func normalizedCGImage(from image: UIImage, maxDimension: Int) -> CGImage? {
        let rawSize = image.size
        guard rawSize.width.isFinite, rawSize.height.isFinite, rawSize.width > 0, rawSize.height > 0 else {
            return image.cgImage
        }

        let maxSide = max(rawSize.width, rawSize.height)
        let targetScale = min(1.0, CGFloat(maxDimension) / maxSide)
        let targetWidth = max(3, Int((rawSize.width * targetScale).rounded()))
        let targetHeight = max(3, Int((rawSize.height * targetScale).rounded()))
        let targetSize = CGSize(width: targetWidth, height: targetHeight)

        if image.imageOrientation == .up,
           let direct = image.cgImage,
           direct.width <= maxDimension,
           direct.height <= maxDimension,
           direct.width >= 3,
           direct.height >= 3 {
            return direct
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.cgImage
    }

    private nonisolated static func extractGrayscale(
        from cgImage: CGImage
    ) -> (pixels: [UInt8], width: Int, height: Int)? {
        let width = cgImage.width
        let height = cgImage.height
        guard width >= 3, height >= 3 else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (pixels, width, height)
    }

    private nonisolated static func computeFeaturePrint(for cgImage: CGImage) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            return request.results?.first as? VNFeaturePrintObservation
        } catch {
            return nil
        }
    }
}

private struct ImageMetrics: @unchecked Sendable {
    let sharpness: Double
    let luminance: Double
    let featurePrint: VNFeaturePrintObservation?
}

private struct AnalyzedFeature: @unchecked Sendable {
    let item: MediaItem
    let sharpness: Double
    let observation: VNFeaturePrintObservation
}
