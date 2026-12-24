import CoreLocation
import MapKit
import Photos
import SwiftUI
import UIKit

struct FootprintMapView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @Environment(\.dismiss) private var dismiss

    @State private var clusters: [FootprintCluster] = []
    @State private var resolvedNames: [String: String] = [:]
    @State private var isLoading: Bool = true
    @State private var selectedCluster: FootprintCluster? = nil
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737),
        span: MKCoordinateSpan(latitudeDelta: 30, longitudeDelta: 30)
    )

    @State private var loadTask: Task<Void, Never>? = nil
    @State private var geocodeTask: Task<Void, Never>? = nil

    init() {}

    private var validClusters: [FootprintCluster] {
        clusters.filter { cluster in
            cluster.latitude.isFinite &&
                cluster.longitude.isFinite &&
                CLLocationCoordinate2DIsValid(
                    CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude)
                )
        }
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            if isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                    Text("正在汇聚拍摄足迹…")
                        .font(.system(size: 13.5))
                        .foregroundColor(DesignTokens.textSecondary)
                }
            } else if validClusters.isEmpty {
                VStack(spacing: 16) {
                    headerBar
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(DesignTokens.surfaceElevated)
                            .frame(width: 72, height: 72)
                        Image(systemName: "map")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundColor(DesignTokens.accentBlue)
                    }
                    Text("相册中暂无包含位置信息的照片")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(DesignTokens.textPrimary)
                    Text("开启相机定位拍摄后，足迹会自动点亮在地图上")
                        .font(.system(size: 13))
                        .foregroundColor(DesignTokens.textSecondary)
                    Spacer()
                }
            } else {
                Map(coordinateRegion: $region, annotationItems: validClusters) { cluster in
                    MapAnnotation(
                        coordinate: CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude)
                    ) {
                        Button {
                            focusAndOpen(cluster)
                        } label: {
                            FootprintPinBadge(count: cluster.count)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .ignoresSafeArea()

                VStack {
                    headerBar
                    Spacer()
                    cityChipsStrip
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $selectedCluster) { cluster in
            FootprintClusterSheet(
                cluster: cluster,
                locationTitle: displayName(for: cluster)
            )
            .environmentObject(photoService)
            .environmentObject(settingsStore)
            .environmentObject(trashStore)
            .environmentObject(statsStore)
            .environmentObject(bookmarkStore)
            .environmentObject(flightPackService)
        }
        .onAppear {
            loadClusters()
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
            geocodeTask?.cancel()
            geocodeTask = nil
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("足迹地图")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text(
                    validClusters.isEmpty
                        ? "按拍摄位置浏览与整理"
                        : "已点亮 \(validClusters.count) 处足迹"
                )
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassCapsule()

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 38)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭足迹地图")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var cityChipsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(validClusters) { cluster in
                    Button {
                        focusAndOpen(cluster)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.system(size: 13))
                                .foregroundColor(DesignTokens.freedLime)
                            Text(displayName(for: cluster))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text("\(cluster.count)")
                                .font(.system(size: 11.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundColor(DesignTokens.accentBlue)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .glassCapsule()
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 22)
        }
    }

    // MARK: - Data & Helpers

    private func displayName(for cluster: FootprintCluster) -> String {
        if let resolved = resolvedNames[cluster.id], !resolved.isEmpty {
            return resolved
        }
        let latText = String(format: "%.1f°", locale: Locale(identifier: "en_US_POSIX"), cluster.latitude)
        let lonText = String(format: "%.1f°", locale: Locale(identifier: "en_US_POSIX"), cluster.longitude)
        return "\(latText), \(lonText)"
    }

    private func focusAndOpen(_ cluster: FootprintCluster) {
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        withAnimation(.easeInOut(duration: 0.35)) {
            region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude),
                span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.6)
            )
        }
        selectedCluster = cluster
    }

    private func loadClusters() {
        loadTask?.cancel()
        isLoading = true

        guard photoService.authorizationState.canReadAssets else {
            isLoading = false
            return
        }

        let excludedAlbums = settingsStore.excludedAlbumIDs
        let excludeAlbumOrganized = settingsStore.featureFlags.excludeAlbumOrganized
        let excludeFavorites = settingsStore.featureFlags.excludeFavorites

        loadTask = Task {
            let excludedAssetIDs = await Task.detached(priority: .userInitiated) { () -> Set<String> in
                var ids = excludedAlbums.isEmpty
                    ? Set<String>()
                    : AlbumService.fetchAssetIDs(inAlbumIDs: excludedAlbums)
                if excludeAlbumOrganized {
                    ids.formUnion(AlbumService.fetchAllOrganizedAssetIDs())
                }
                return ids
            }.value

            guard !Task.isCancelled else {
                isLoading = false
                return
            }

            let fetched = await FootprintService.fetchClusters(
                excludedAssetIDs: excludedAssetIDs,
                excludeFavorites: excludeFavorites
            )
            guard !Task.isCancelled else {
                isLoading = false
                return
            }

            clusters = fetched.sorted { $0.count > $1.count }
            fitRegionToClusters()
            isLoading = false
            startReverseGeocodingIfAllowed()
        }
    }

    private func fitRegionToClusters() {
        let points = validClusters
        guard let first = points.first else { return }

        if points.count == 1 {
            region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude),
                span: MKCoordinateSpan(latitudeDelta: 1.5, longitudeDelta: 1.5)
            )
            return
        }

        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude

        for p in points {
            minLat = min(minLat, p.latitude)
            maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude)
            maxLon = max(maxLon, p.longitude)
        }

        let centerLat = (minLat + maxLat) / 2.0
        let centerLon = (minLon + maxLon) / 2.0
        let latDelta = min(140.0, max(0.8, (maxLat - minLat) * 1.35))
        let lonDelta = min(140.0, max(0.8, (maxLon - minLon) * 1.35))

        guard centerLat.isFinite, centerLon.isFinite, latDelta.isFinite, lonDelta.isFinite else { return }
        region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: centerLat, longitude: centerLon),
            span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta)
        )
    }

    private func startReverseGeocodingIfAllowed() {
        guard !flightPackService.isFlightModeActive else { return }
        geocodeTask?.cancel()
        let targets = Array(validClusters.prefix(20))
        guard !targets.isEmpty else { return }

        geocodeTask = Task {
            for cluster in targets {
                if Task.isCancelled { break }
                if resolvedNames[cluster.id] != nil { continue }
                let loc = CLLocation(latitude: cluster.latitude, longitude: cluster.longitude)
                if let resolved = await LocationGeocoderService.shared.resolve(location: loc),
                   !resolved.shortText.isEmpty {
                    resolvedNames[cluster.id] = resolved.shortText
                }
            }
        }
    }
}

private struct FootprintPinBadge: View {
    let count: Int

    private var badgeSize: CGFloat {
        if count >= 100 { return 40 }
        if count >= 10 { return 34 }
        return 28
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(DesignTokens.accentIndigo.opacity(0.32))
                .frame(width: badgeSize + 10, height: badgeSize + 10)
            Circle()
                .fill(
                    LinearGradient(
                        colors: [DesignTokens.accentIndigo, DesignTokens.accentBlue],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: badgeSize, height: badgeSize)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5))
            Text(count > 999 ? "999+" : "\(count)")
                .font(.system(size: count >= 100 ? 10 : 11.5, weight: .bold))
                .monospacedDigit()
                .foregroundColor(.white)
        }
        .shadow(color: DesignTokens.accentIndigo.opacity(0.55), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Cluster Sheet

private struct FootprintAlbumTarget: Identifiable {
    let id = UUID()
    let assetIDs: [String]
}

private struct FootprintClusterSheet: View {
    let cluster: FootprintCluster
    let locationTitle: String

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @Environment(\.dismiss) private var dismiss

    @State private var items: [MediaItem] = []
    @State private var isLoading: Bool = true
    @State private var isSelecting: Bool = false
    @State private var selectedIDs: Set<String> = []
    @State private var detailItem: MediaItem? = nil
    @State private var albumTarget: FootprintAlbumTarget? = nil
    @State private var isWorking: Bool = false
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                if isLoading {
                    Spacer()
                    ProgressView()
                        .tint(.white)
                    Spacer()
                } else if items.isEmpty {
                    Spacer()
                    Text("该位置的媒体已全部移出或删除")
                        .font(.system(size: 14.5))
                        .foregroundColor(DesignTokens.textSecondary)
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(items) { item in
                                FootprintGridTile(
                                    item: item,
                                    isSelecting: isSelecting,
                                    isSelected: selectedIDs.contains(item.id),
                                    photoService: photoService,
                                    allowNetwork: !settingsStore.featureFlags.dataSaverMode && !flightPackService.isFlightModeActive
                                ) {
                                    if isSelecting {
                                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                                        if selectedIDs.contains(item.id) {
                                            selectedIDs.remove(item.id)
                                        } else {
                                            selectedIDs.insert(item.id)
                                        }
                                    } else {
                                        detailItem = item
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        .padding(.bottom, (isSelecting && !selectedIDs.isEmpty) ? 112 : 28)
                    }
                }
            }

            if isSelecting && !selectedIDs.isEmpty {
                batchActionBar
            }

            if let toastMessage = toastMessage {
                Text(toastMessage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassCapsule()
                    .padding(.bottom, (isSelecting && !selectedIDs.isEmpty) ? 88 : 24)
            }
        }
        .sheet(item: $detailItem) { item in
            PhotoDetailSheet(item: item)
                .environmentObject(photoService)
                .environmentObject(statsStore)
                .environmentObject(trashStore)
                .environmentObject(settingsStore)
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .sheet(item: $albumTarget) { target in
            AlbumPickerSheet(assetIDs: target.assetIDs) { albumTitle in
                selectedIDs.removeAll()
                isSelecting = false
                showToast("已加入「\(albumTitle)」")
            }
            .environmentObject(settingsStore)
        }
        .task {
            let fetched = photoService.fetchMediaItems(byLocalIdentifiers: cluster.assetIDs)
            items = fetched.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            isLoading = false
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(locationTitle)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                    .lineLimit(1)
                Text("\(items.count) 项拍摄记录")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textSecondary)
            }

            Spacer()

            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                withAnimation(.easeInOut(duration: 0.2)) {
                    isSelecting.toggle()
                    if !isSelecting { selectedIDs.removeAll() }
                }
            } label: {
                Text(isSelecting ? "完成" : "选择")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .glassCapsule()
            }
            .buttonStyle(.plain)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var batchActionBar: some View {
        HStack(spacing: 8) {
            Button {
                favoriteSelected()
            } label: {
                Text("收藏 (\(selectedIDs.count))")
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Capsule().fill(DesignTokens.favoriteRed.opacity(0.86)))
            }
            .buttonStyle(.plain)
            .disabled(isWorking)

            Button {
                albumTarget = FootprintAlbumTarget(assetIDs: Array(selectedIDs))
            } label: {
                Text("加入相册")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Capsule().fill(DesignTokens.accentIndigo))
            }
            .buttonStyle(.plain)
            .disabled(isWorking)

            Button {
                enqueueSelected()
            } label: {
                Text("加入待删")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Capsule().fill(DesignTokens.destructiveRed))
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(
            DesignTokens.canvasBackground.opacity(0.95)
                .overlay(alignment: .top) {
                    Rectangle().fill(DesignTokens.subtleDivider).frame(height: 0.75)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func favoriteSelected() {
        let targets = items.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        isWorking = true
        Task {
            var count = 0
            for target in targets {
                if (try? await photoService.setFavorite(true, for: target.asset)) != nil {
                    if let index = items.firstIndex(where: { $0.id == target.id }) {
                        items[index] = items[index].withFavorite(true)
                    }
                    count += 1
                }
            }
            isWorking = false
            selectedIDs.removeAll()
            isSelecting = false
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            showToast("已收藏 \(count) 项")
        }
    }

    private func enqueueSelected() {
        let targets = items.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        isWorking = true
        Task {
            for target in targets {
                let bytes = await photoService.estimateFileSize(for: target.asset)
                trashStore.enqueue(item: target, estimatedBytes: bytes > 0 ? bytes : target.estimatedBytes)
            }
            let removed = Set(targets.map(\.id))
            items.removeAll { removed.contains($0.id) }
            selectedIDs.removeAll()
            isSelecting = false
            isWorking = false
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            showToast("已将 \(removed.count) 项加入待删列表")
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }
}

private struct FootprintGridTile: View {
    let item: MediaItem
    let isSelecting: Bool
    let isSelected: Bool
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let onTap: () -> Void

    @State private var thumbnail: UIImage? = nil

    var body: some View {
        Button(action: onTap) {
            Color(hex: 0x1A1A22)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let thumbnail = thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: item.isVideo ? "video.fill" : "photo")
                            .font(.system(size: 18))
                            .foregroundColor(Color.white.opacity(0.28))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isSelecting {
                        ZStack {
                            Circle()
                                .fill(isSelected ? DesignTokens.accentIndigo : Color.black.opacity(0.45))
                                .frame(width: 22, height: 22)
                            Circle()
                                .strokeBorder(Color.white.opacity(0.8), lineWidth: 1.3)
                                .frame(width: 22, height: 22)
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .padding(5)
                    } else if item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9.5))
                            .foregroundColor(DesignTokens.favoriteRed)
                            .padding(4.5)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                            .padding(5)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if item.isVideo {
                        Text(item.formattedDuration)
                            .font(.system(size: 9.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundColor(.white)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.black.opacity(0.62)))
                            .padding(5)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            (isSelecting && isSelected) ? DesignTokens.accentIndigo : DesignTokens.cardBorder,
                            lineWidth: (isSelecting && isSelected) ? 2 : 0.75
                        )
                )
        }
        .buttonStyle(.plain)
        .task(id: item.id) {
            let image = await photoService.requestImage(
                for: item.asset,
                targetSize: CGSize(width: 260, height: 260),
                contentMode: .aspectFill,
                allowNetwork: allowNetwork
            )
            if !Task.isCancelled {
                thumbnail = image
            }
        }
    }
}
