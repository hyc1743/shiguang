import CoreLocation
import Foundation

actor LocationGeocoderService {
    static let shared = LocationGeocoderService()

    private var cache: [String: ResolvedLocation] = [:]
    private var negativeCache: [String: Date] = [:]
    private var inFlight: [String: Task<ResolvedLocation?, Never>] = [:]
    private var lastRequestDate: Date?
    private let minInterval: TimeInterval = 1.2
    private let negativeCacheTTL: TimeInterval = 60.0
    private let preferredLocale = Locale(identifier: "zh_CN")

    func resolve(location: CLLocation?) async -> ResolvedLocation? {
        guard !Task.isCancelled, let location else { return nil }
        let coord = location.coordinate
        guard CLLocationCoordinate2DIsValid(coord) else { return nil }

        let key = Self.cacheKey(for: coord)
        if let cached = cache[key] {
            return cached
        }
        if let expiry = negativeCache[key] {
            if expiry > Date() {
                return nil
            }
            negativeCache.removeValue(forKey: key)
        }
        if let existingTask = inFlight[key] {
            return await existingTask.value
        }

        let task = Task<ResolvedLocation?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.performGeocode(for: location, key: key)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    private func performGeocode(for location: CLLocation, key: String) async -> ResolvedLocation? {
        guard !Task.isCancelled else { return nil }

        let now = Date()
        if let last = lastRequestDate, last.timeIntervalSince(now) > 30 {
            lastRequestDate = nil
        }
        let earliestNext = (lastRequestDate ?? .distantPast).addingTimeInterval(minInterval)
        let rawDelay = earliestNext.timeIntervalSince(now)
        let delay = min(max(0, rawDelay), minInterval * 5)
        lastRequestDate = now.addingTimeInterval(delay)

        if delay > 0 {
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return nil
            }
        }

        guard !Task.isCancelled else { return nil }

        do {
            let geocoder = CLGeocoder()
            let placemarks = try await geocoder.reverseGeocodeLocation(
                location,
                preferredLocale: preferredLocale
            )
            guard let placemark = placemarks.first,
                  let resolved = Self.buildResolvedLocation(from: placemark) else {
                negativeCache[key] = Date().addingTimeInterval(negativeCacheTTL)
                return nil
            }
            negativeCache.removeValue(forKey: key)
            cache[key] = resolved
            return resolved
        } catch is CancellationError {
            return nil
        } catch {
            negativeCache[key] = Date().addingTimeInterval(negativeCacheTTL)
            return nil
        }
    }

    private static func cacheKey(for coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.3f,%.3f", locale: Locale(identifier: "en_US_POSIX"), coordinate.latitude, coordinate.longitude)
    }

    private static func buildResolvedLocation(from placemark: CLPlacemark) -> ResolvedLocation? {
        let admin = clean(placemark.administrativeArea)
        let city = clean(placemark.locality)
        let district = clean(placemark.subLocality)

        var regionParts: [String] = []
        for candidate in [admin, city, district].compactMap({ $0 }) {
            if !regionParts.contains(candidate) {
                regionParts.append(candidate)
            }
        }

        let regionText = regionParts.isEmpty ? nil : regionParts.joined()

        let rawLandmark = clean(placemark.areasOfInterest?.first)
            ?? clean(placemark.name)
            ?? clean(placemark.thoroughfare)

        let landmarkText: String?
        if let rawLandmark,
           rawLandmark != regionText,
           !regionParts.contains(rawLandmark) {
            landmarkText = rawLandmark
        } else {
            landmarkText = nil
        }

        let fallback = clean(placemark.country)
        guard let shortText = regionText ?? landmarkText ?? fallback else {
            return nil
        }

        return ResolvedLocation(
            shortText: shortText,
            landmarkText: landmarkText,
            regionText: regionText
        )
    }

    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
