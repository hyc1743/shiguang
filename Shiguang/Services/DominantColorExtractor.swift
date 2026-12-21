import SwiftUI
import UIKit

enum DominantColorExtractor {
    private static let fallbackColors: [Color] = [
        Color(red: 0.11, green: 0.13, blue: 0.20),
        Color(red: 0.07, green: 0.08, blue: 0.12),
        Color(red: 0.04, green: 0.04, blue: 0.06)
    ]

    static func extractColors(from image: UIImage) async -> [Color] {
        return await Task.detached(priority: .userInitiated) {
            let orientedCGImage: CGImage?
            if image.imageOrientation == .up, let direct = image.cgImage {
                orientedCGImage = direct
            } else {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                format.opaque = false
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24), format: format)
                let normalized = renderer.image { _ in
                    image.draw(in: CGRect(x: 0, y: 0, width: 24, height: 24))
                }
                orientedCGImage = normalized.cgImage
            }

            guard let cgImage = orientedCGImage else {
                return fallbackColors
            }
            return Self.extractSync(from: cgImage)
        }.value
    }

    private static func extractSync(from cgImage: CGImage) -> [Color] {
        let width = 24
        let height = 24
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var rawData = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: &rawData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return fallbackColors
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let topBand = averageRGB(in: rawData, width: width, rows: 0..<8)
        let midBand = averageRGB(in: rawData, width: width, rows: 8..<16)
        let bottomBand = averageRGB(in: rawData, width: width, rows: 16..<24)

        let topColor = styledAmbientColor(from: topBand, minBrightness: 0.16, maxBrightness: 0.34)
        let midColor = styledAmbientColor(from: midBand, minBrightness: 0.12, maxBrightness: 0.26)
        let bottomColor = styledAmbientColor(from: bottomBand, minBrightness: 0.07, maxBrightness: 0.14)

        return [topColor, midColor, bottomColor]
    }

    private static func averageRGB(
        in pixels: [UInt8],
        width: Int,
        rows: Range<Int>
    ) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        var rSum: Double = 0
        var gSum: Double = 0
        var bSum: Double = 0
        var weightSum: Double = 0

        for y in rows {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let a = Double(pixels[offset + 3]) / 255.0
                guard a > 0.05 else { continue }

                // Convert premultiplied values back to straight RGB before averaging.
                let r = min(1.0, (Double(pixels[offset]) / 255.0) / a)
                let g = min(1.0, (Double(pixels[offset + 1]) / 255.0) / a)
                let b = min(1.0, (Double(pixels[offset + 2]) / 255.0) / a)

                rSum += r * a
                gSum += g * a
                bSum += b * a
                weightSum += a
            }
        }

        guard weightSum > 0 else {
            return (0.08, 0.09, 0.14)
        }

        return (
            r: CGFloat(rSum / weightSum),
            g: CGFloat(gSum / weightSum),
            b: CGFloat(bSum / weightSum)
        )
    }

    private static func styledAmbientColor(
        from rgb: (r: CGFloat, g: CGFloat, b: CGFloat),
        minBrightness: CGFloat,
        maxBrightness: CGFloat
    ) -> Color {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0

        let uiColor = UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
        uiColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        let tunedSaturation: CGFloat
        if saturation < 0.08 {
            tunedSaturation = saturation * 0.9
        } else {
            tunedSaturation = min(0.68, max(0.20, saturation * 1.18))
        }

        let tunedBrightness = min(maxBrightness, max(minBrightness, brightness * 0.55))
        return Color(
            uiColor: UIColor(
                hue: hue,
                saturation: tunedSaturation,
                brightness: tunedBrightness,
                alpha: 1.0
            )
        )
    }
}
