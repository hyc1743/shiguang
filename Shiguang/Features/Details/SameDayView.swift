import AVFoundation
import AVKit
import SwiftUI
import UIKit

struct SameDayView: View {
    let date: Date

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var items: [MediaItem] = []
    @State private var isLoading: Bool = true
    @State private var viewerSelectionID: String? = nil
    @State private var showViewer: Bool = false
    @State private var detailItem: MediaItem? = nil
    @State private var sharePayload: SharePayload? = nil
    @State private var preparingShareID: String? = nil
    @State private var favoriteInFlightIDs: Set<String> = []
    @State private var burstTriggerID: UUID? = nil

    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
    }

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    init(date: Date) {
        self.date = date
    }

    var body: some View {
        ZStack {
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
                    emptyStateView
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(items) { item in
                                SameDayGridCell(
                                    item: item,
                                    isQueuedForTrash: trashStore.contains(item.id),
                                    photoService: photoService
                                ) {
                                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                                    viewerSelectionID = item.id
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                        showViewer = true
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .padding(.bottom, 32)
                    }
                }
            }

            if showViewer, let activeID = viewerSelectionID {
                quickViewerOverlay(initialID: activeID)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
            }
        }
        .task(id: photoService.libraryRevision) {
            await loadItems()
        }
        .sheet(item: $detailItem) { item in
            PhotoDetailSheet(item: item) { _ in
                detailItem = nil
            }
            .environmentObject(photoService)
            .environmentObject(statsStore)
            .environmentObject(trashStore)
            .environmentObject(settingsStore)
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Formatters.formatDayHeader(date))
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text("\(items.count) 张回忆")
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textSecondary)
            }

            Spacer(minLength: 12)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "calendar")
                .font(.system(size: 34, weight: .medium))
                .foregroundColor(DesignTokens.textTertiary)
            Text("这一天暂无可展示的照片或视频")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 28)
    }

    private var activeViewerItem: MediaItem? {
        guard let id = viewerSelectionID else { return items.first }
        return items.first(where: { $0.id == id }) ?? items.first
    }

    private func quickViewerOverlay(initialID: String) -> some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            TabView(
                selection: Binding(
                    get: { viewerSelectionID ?? initialID },
                    set: { viewerSelectionID = $0 }
                )
            ) {
                ForEach(items) { item in
                    SameDayPreviewPage(
                        item: item,
                        isActive: viewerSelectionID == item.id && detailItem == nil && sharePayload == nil && scenePhase == .active,
                        photoService: photoService
                    )
                    .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HeartBurstOverlay(triggerID: burstTriggerID)

            // Top and bottom controls
            VStack {
                HStack {
                    if let current = activeViewerItem {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Formatters.formatFullDate(current.creationDate))
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .shadow(color: .black.opacity(0.6), radius: 4, y: 1)

                            if let idx = items.firstIndex(where: { $0.id == current.id }) {
                                Text("\(idx + 1) / \(items.count)")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundColor(Color.white.opacity(0.75))
                            }
                        }
                    }

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            showViewer = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .glassCircle(size: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("退出预览")
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                Spacer()

                if let current = activeViewerItem {
                    quickViewerActionBar(for: current)
                }
            }
        }
    }

    private func quickViewerActionBar(for item: MediaItem) -> some View {
        let isQueued = trashStore.contains(item.id)

        return HStack(spacing: 4) {
            viewerActionButton(
                icon: item.isFavorite ? "heart.fill" : "heart",
                label: item.isFavorite ? "已收藏" : "收藏",
                tint: item.isFavorite ? DesignTokens.favoriteRed : .white
            ) {
                Task {
                    await toggleFavorite(for: item)
                }
            }

            viewerActionButton(
                icon: "square.and.arrow.up",
                label: "分享",
                tint: .white,
                isLoading: preparingShareID == item.id
            ) {
                Task {
                    await share(item: item)
                }
            }

            viewerActionButton(
                icon: isQueued ? "arrow.uturn.backward" : "trash",
                label: isQueued ? "挽回" : "待删",
                tint: isQueued ? DesignTokens.freedLime : DesignTokens.destructiveRed
            ) {
                toggleTrash(for: item)
            }

            viewerActionButton(
                icon: "info.circle",
                label: "详情",
                tint: .white
            ) {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                detailItem = item
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .glassCapsule()
        .padding(.horizontal, 14)
        .padding(.bottom, 18)
    }

    private func viewerActionButton(
        icon: String,
        label: String,
        tint: Color,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(tint)
                        .frame(width: 22, height: 22)
                }
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(minWidth: 44, maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }

    private func loadItems() async {
        let fetched = photoService.fetchAssetsOnSameDay(as: date)
        let sorted: [MediaItem]
        if fetched.count > 80 {
            let keyed = fetched.map { ($0.id, $0.creationDate ?? .distantPast) }
            let orderedIDs = await Task.detached(priority: .userInitiated) {
                keyed.sorted { $0.1 < $1.1 }.map(\.0)
            }.value
            guard !Task.isCancelled else { return }
            let lookup = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            sorted = orderedIDs.compactMap { lookup[$0] }
        } else {
            sorted = fetched.sorted {
                ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast)
            }
        }
        items = sorted
        isLoading = false

        if let currentID = viewerSelectionID, !items.contains(where: { $0.id == currentID }) {
            viewerSelectionID = items.first?.id
            if items.isEmpty {
                showViewer = false
            }
        }
    }

    private func toggleFavorite(for item: MediaItem) async {
        guard !favoriteInFlightIDs.contains(item.id) else { return }
        favoriteInFlightIDs.insert(item.id)
        defer { favoriteInFlightIDs.remove(item.id) }

        let currentFavorite = items.first(where: { $0.id == item.id })?.isFavorite ?? item.isFavorite
        let newValue = !currentFavorite
        do {
            try await photoService.setFavorite(newValue, for: item.asset)
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index] = items[index].withFavorite(newValue)
            }
            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
            if newValue {
                burstTriggerID = UUID()
            }
        } catch {
            HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
        }
    }

    private func share(item: MediaItem) async {
        guard preparingShareID == nil else { return }
        preparingShareID = item.id
        defer {
            if preparingShareID == item.id {
                preparingShareID = nil
            }
        }

        let shareItems = await photoService.requestShareItems(for: item.asset)
        guard showViewer, scenePhase == .active, viewerSelectionID == item.id else { return }
        if !shareItems.isEmpty {
            sharePayload = SharePayload(items: shareItems)
        } else {
            HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
        }
    }

    private func toggleTrash(for item: MediaItem) {
        if trashStore.contains(item.id) {
            trashStore.remove(id: item.id)
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
        } else {
            trashStore.enqueue(item: item, estimatedBytes: item.estimatedBytes > 0 ? item.estimatedBytes : nil)
            HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)
            if item.estimatedBytes <= 0 {
                Task {
                    let bytes = await photoService.estimateFileSize(for: item.asset)
                    if bytes > 0 && trashStore.contains(item.id) {
                        trashStore.updateEstimatedBytes(for: item.id, bytes: bytes)
                    }
                }
            }
        }
    }
}

private struct SameDayGridCell: View {
    let item: MediaItem
    let isQueuedForTrash: Bool
    let photoService: PhotoLibraryService
    let onTap: () -> Void

    @State private var thumbnail: UIImage? = nil

    var body: some View {
        Button(action: onTap) {
            Color(hex: 0x181820)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let thumbnail = thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: item.isVideo ? "video.fill" : "photo")
                            .font(.system(size: 18))
                            .foregroundColor(Color.white.opacity(0.26))
                    }
                }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 4) {
                        if item.isVideo {
                            Text(item.formattedDuration)
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.black.opacity(0.62)))
                        } else if item.isLivePhoto {
                            Image(systemName: "livephoto")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(3.5)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                        }

                        Spacer()

                        if item.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(DesignTokens.favoriteRed)
                                .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
                        }
                    }
                    .padding(6)
                }
                .overlay {
                    if isQueuedForTrash {
                        Color(hex: 0xF2555A).opacity(0.32)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isQueuedForTrash {
                        HStack(spacing: 3) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text("待删")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(DesignTokens.destructiveRed))
                        .padding(6)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .task(id: item.id) {
            let image = await photoService.requestImage(
                for: item.asset,
                targetSize: CGSize(width: 280, height: 280),
                contentMode: .aspectFill,
                allowNetwork: true
            )
            if !Task.isCancelled {
                thumbnail = image
            }
        }
    }
}

private struct SameDayPreviewPage: View {
    let item: MediaItem
    let isActive: Bool
    let photoService: PhotoLibraryService

    @State private var fullImage: UIImage? = nil
    @State private var imageLoadFailed: Bool = false
    @State private var player: AVPlayer? = nil
    @State private var isLoadingVideo: Bool = false
    @State private var videoLoadFailed: Bool = false
    @State private var activeVideoLoadID: UUID? = nil
    @State private var retryToken: Int = 0

    var body: some View {
        ZStack {
            Color.black

            if item.isVideo, let player = player {
                VideoPlayer(player: player)
                    .padding(.top, 58)
                    .padding(.bottom, 88)
            } else if let fullImage = fullImage {
                Image(uiImage: fullImage)
                    .resizable()
                    .scaledToFit()
            } else if (!item.isVideo && imageLoadFailed) || (item.isVideo && videoLoadFailed) {
                retryPlaceholder(title: item.isVideo ? "视频加载失败" : "图片加载失败")
            } else {
                ProgressView()
                    .tint(.white)
            }

            if item.isVideo && isLoadingVideo {
                ProgressView()
                    .tint(.white)
                    .padding(14)
                    .glassCircle(size: 48)
            } else if item.isVideo && videoLoadFailed && fullImage != nil {
                retryPlaceholder(title: "视频加载失败")
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glassCapsule()
            }
        }
        .task(id: "\(item.id)-\(retryToken)") {
            imageLoadFailed = false
            let target = item.isVideo
                ? CGSize(width: 640, height: 640)
                : CGSize(width: 1440, height: 1440)
            let img = await photoService.requestImage(
                for: item.asset,
                targetSize: target,
                contentMode: .aspectFit,
                allowNetwork: true
            )
            guard !Task.isCancelled else { return }
            if let img = img {
                fullImage = img
            } else if !item.isVideo {
                imageLoadFailed = true
            }
        }
        .task(id: "\(isActive)-\(retryToken)") {
            guard item.isVideo else { return }
            if isActive {
                AudioSessionService.configureAmbient()
                videoLoadFailed = false
                let loadID = UUID()
                activeVideoLoadID = loadID
                isLoadingVideo = true

                let playerItem = await photoService.requestPlayerItem(for: item.asset)
                guard !Task.isCancelled, activeVideoLoadID == loadID else { return }
                isLoadingVideo = false

                guard let playerItem = playerItem else {
                    videoLoadFailed = true
                    return
                }
                let avPlayer = AVPlayer(playerItem: playerItem)
                player = avPlayer
                avPlayer.play()
            } else {
                activeVideoLoadID = nil
                isLoadingVideo = false
                player?.pause()
                player = nil
            }
        }
        .onDisappear {
            activeVideoLoadID = nil
            isLoadingVideo = false
            player?.pause()
            player = nil
        }
    }

    private func retryPlaceholder(title: String) -> some View {
        Button {
            retryToken += 1
        } label: {
            VStack(spacing: 8) {
                Image(systemName: item.isVideo ? "video.slash" : "photo")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("点击重试")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DesignTokens.accentBlue)
            }
            .padding(14)
        }
        .buttonStyle(.plain)
    }
}
