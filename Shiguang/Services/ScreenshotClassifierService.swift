import CoreGraphics
import Foundation
import Photos
import UIKit
import Vision

enum ScreenshotClassifierService {
    private struct CachedOCRRecord: Codable {
        let category: ScreenshotCategory
        let text: String
        let hasBarcode: Bool
    }

    private nonisolated static var indexFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Shiguang", isDirectory: true)
            .appendingPathComponent("ocr_index.json")
    }

    // MARK: - Pure Testable Classifier

    nonisolated static func classify(recognizedText: String, hasBarcode: Bool) -> ScreenshotCategory {
        if hasBarcode {
            return .qrCode
        }

        let normalized = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else {
            return .other
        }

        let qrKeywords = [
            "二维码", "扫码", "扫一扫", "qr code", "qrcode",
            "收款码", "付款码", "健康码", "乘车码"
        ]
        if qrKeywords.contains(where: { normalized.contains($0) }) {
            return .qrCode
        }

        let receiptKeywords = [
            "¥", "￥", "订单", "支付", "实付", "收据", "发票", "账单",
            "转账", "收款", "付款", "合计", "总计", "余额", "消费", "交易",
            "运费", "优惠券", "已付款", "total", "subtotal", "invoice",
            "receipt", "payment", "order #"
        ]
        if receiptKeywords.contains(where: { normalized.contains($0) }) {
            return .receipt
        }

        let chatKeywords = [
            "微信", "语音通话", "视频通话", "撤回了一条消息", "按住说话",
            "输入消息", "正在输入", "朋友圈", "群聊", "发送", "回复",
            "imessage", "delivered", "whatsapp", "telegram"
        ]
        if chatKeywords.contains(where: { normalized.contains($0) }) {
            return .chat
        }

        let documentKeywords = [
            "http://", "https://", "www.", "目录", "摘要", "章节",
            "备忘录", "文档", "网页", "登录", "验证码", "教程", "pdf",
            "wikipedia", "article", "chapter", "document", "settings"
        ]
        if documentKeywords.contains(where: { normalized.contains($0) }) || normalized.count >= 120 {
            return .document
        }

        return .other
    }

    // MARK: - Local-Only Scanner + Persistent OCR Index

    static func scanScreenshots(
        items: [MediaItem],
        photoService: PhotoLibraryService,
        onProgress: @escaping @MainActor (Int, Int) -> Void
    ) async -> [ScreenshotScanItem] {
        let total = items.count
        guard total > 0 else {
            await onProgress(0, 0)
            return []
        }

        await onProgress(0, total)

        var cache = await Task.detached(priority: .utility) {
            Self.loadCache()
        }.value

        var results: [ScreenshotScanItem] = []
        results.reserveCapacity(total)
        var newlyCachedCount = 0
        let targetSize = CGSize(width: 720, height: 1_280)

        for (index, item) in items.enumerated() {
            if Task.isCancelled {
                break
            }

            if let cached = cache[item.id] {
                results.append(
                    ScreenshotScanItem(
                        id: item.id,
                        item: item,
                        category: cached.category,
                        recognizedText: cached.text,
                        hasBarcode: cached.hasBarcode
                    )
                )
            } else if let image = await photoService.requestImage(
                for: item.asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                allowNetwork: false
            ) {
                let record = await analyzeImageOffMain(image)
                cache[item.id] = record
                newlyCachedCount += 1
                results.append(
                    ScreenshotScanItem(
                        id: item.id,
                        item: item,
                        category: record.category,
                        recognizedText: record.text,
                        hasBarcode: record.hasBarcode
                    )
                )

                if newlyCachedCount % 25 == 0 {
                    let snapshot = cache
                    await Task.detached(priority: .utility) {
                        Self.saveCache(snapshot)
                    }.value
                }
            }

            let done = index + 1
            if done == total || done % 3 == 0 {
                await onProgress(done, total)
            }
        }

        if newlyCachedCount > 0 {
            let finalSnapshot = cache
            await Task.detached(priority: .utility) {
                Self.saveCache(finalSnapshot)
            }.value
        }

        return results
    }

    private static func analyzeImageOffMain(_ image: UIImage) async -> CachedOCRRecord {
        await Task.detached(priority: .utility) { () -> CachedOCRRecord in
            autoreleasepool {
                guard let cgImage = normalizedCGImage(from: image) else {
                    return CachedOCRRecord(category: .other, text: "", hasBarcode: false)
                }

                let barcodeRequest = VNDetectBarcodesRequest()
                let textRequest = VNRecognizeTextRequest()
                textRequest.recognitionLevel = .fast
                textRequest.recognitionLanguages = ["zh-Hans", "en-US"]
                textRequest.usesLanguageCorrection = false

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([barcodeRequest, textRequest])
                } catch {
                    return CachedOCRRecord(category: .other, text: "", hasBarcode: false)
                }

                let hasBarcode = !(barcodeRequest.results?.isEmpty ?? true)
                let lines = (textRequest.results ?? []).compactMap { observation in
                    observation.topCandidates(1).first?.string
                }
                let joined = String(lines.joined(separator: "\n").prefix(800))
                let category = classify(recognizedText: joined, hasBarcode: hasBarcode)
                return CachedOCRRecord(category: category, text: joined, hasBarcode: hasBarcode)
            }
        }.value
    }

    private nonisolated static func normalizedCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let direct = image.cgImage {
            return direct
        }
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return image.cgImage
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    private nonisolated static func loadCache() -> [String: CachedOCRRecord] {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? JSONDecoder().decode([String: CachedOCRRecord].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private nonisolated static func saveCache(_ cache: [String: CachedOCRRecord]) {
        let url = indexFileURL
        var dirURL = url.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: dirURL.path) {
            try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dirURL.setResourceValues(values)

        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: url, options: [.atomic])
            var fileValues = URLResourceValues()
            fileValues.isExcludedFromBackup = true
            var mutableURL = url
            try? mutableURL.setResourceValues(fileValues)
        }
    }
}
