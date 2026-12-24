import Photos
import SwiftUI
import UIKit

struct BookmarksView: View {
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @Environment(\.dismiss) private var dismiss

    @State private var items: [MediaItem] = []
    @State private var isLoading: Bool = true
    @State private var previewItem: MediaItem? = nil
    @State private var showClearAlert: Bool = false
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    init() {}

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
                    emptyStateView
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("暂未决定的照片与视频会保存在这里，点击即可复核处理。")
                                .font(.system(size: 12.5))
                                .foregroundColor(DesignTokens.textSecondary)

                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(items) { item in
                                    BookmarkGridTile(
                                        item: item,
                                        photoService: photoService,
                                        flightPackService: flightPackService,
                                        allowNetwork: !settingsStore.featureFlags.dataSaverMode && !flightPackService.isFlightModeActive
                                    ) {
                                        previewItem = item
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        .padding(.bottom, 32)
                    }
                }
            }

            if let toastMessage = toastMessage {
                Text(toastMessage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassCapsule()
                    .padding(.bottom, 26)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $previewItem) { item in
            BookmarkPreviewSheet(
                item: item,
                onItemUpdated: { updated in
                    if let idx = items.firstIndex(where: { $0.id == updated.id }) {
                        items[idx] = updated
                    }
                },
                onResolved: { message in
                    showToast(message)
                    loadItems()
                }
            )
            .environmentObject(bookmarkStore)
            .environmentObject(photoService)
            .environmentObject(settingsStore)
            .environmentObject(trashStore)
            .environmentObject(statsStore)
            .environmentObject(flightPackService)
        }
        .alert("清空全部待定？", isPresented: $showClearAlert) {
            Button("取消", role: .cancel) {}
            Button("确认清空", role: .destructive) {
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                bookmarkStore.clear()
                items.removeAll()
                showToast("已清空待定清单")
            }
        } message: {
            Text("仅移出待定标记，不会删除相册中的任何照片或视频。")
        }
        .onAppear {
            loadItems()
        }
        .onChange(of: bookmarkStore.bookmarkedIDs) { _ in
            loadItems()
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("待定清单")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("共 \(bookmarkStore.count) 项待复核")
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(Color(hex: 0xFFD166))
            }

            Spacer()

            if bookmarkStore.count > 0 {
                Button {
                    showClearAlert = true
                } label: {
                    Text("清空全部待定")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(DesignTokens.destructiveRed)
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(Capsule().fill(DesignTokens.destructiveRed.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭待定清单")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color(hex: 0xFFD166).opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: "bookmark")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundColor(Color(hex: 0xFFD166))
            }
            Text("待定清单是空的")
                .font(.system(size: 16.5, weight: .semibold))
                .foregroundColor(DesignTokens.textPrimary)
            Text("整理时遇到拿不准的照片或视频，轻点书签即可先放到这里")
                .font(.system(size: 13))
                .foregroundColor(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
    }

    private func loadItems() {
        let ids = Array(bookmarkStore.bookmarkedIDs)
        guard !ids.isEmpty else {
            items = []
            isLoading = false
            return
        }
        let fetched = photoService.fetchMediaItems(byLocalIdentifiers: ids)
        items = fetched.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        isLoading = false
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

private struct BookmarkGridTile: View {
    let item: MediaItem
    let photoService: PhotoLibraryService
    let flightPackService: FlightPackService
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
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(hex: 0xFFD166))
                        .padding(5)
                        .background(Circle().fill(Color.black.opacity(0.6)))
                        .padding(5)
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
                    } else if item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9.5))
                            .foregroundColor(DesignTokens.favoriteRed)
                            .padding(4.5)
                            .background(Circle().fill(Color.black.opacity(0.56)))
                            .padding(5)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(hex: 0xFFD166).opacity(0.32), lineWidth: 0.85)
                )
        }
        .buttonStyle(.plain)
        .task(id: item.id) {
            if let local = await flightPackService.loadLocalImage(for: item.id) {
                if !Task.isCancelled { thumbnail = local }
                return
            }
            let image = await photoService.requestImage(
                for: item.asset,
                targetSize: CGSize(width: 280, height: 280),
                contentMode: .aspectFill,
                allowNetwork: allowNetwork
            )
            if !Task.isCancelled {
                thumbnail = image
            }
        }
    }
}

private struct BookmarkPreviewSheet: View {
    @State var item: MediaItem
    let onItemUpdated: (MediaItem) -> Void
    let onResolved: (String) -> Void

    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @Environment(\.dismiss) private var dismiss

    @State private var fullImage: UIImage? = nil
    @State private var isLoading: Bool = true
    @State private var allowOneTimeNetwork: Bool = false
    @State private var loadAttempt: Int = 0
    @State private var showAlbumPicker: Bool = false
    @State private var showDetailSheet: Bool = false

    private var baseAllowNetwork: Bool {
        !settingsStore.featureFlags.dataSaverMode && !flightPackService.isFlightModeActive
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let fullImage = fullImage {
                Image(uiImage: fullImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isLoading {
                ProgressView()
                    .tint(.white)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: (!baseAllowNetwork && !allowOneTimeNetwork) ? "icloud.slash" : "photo")
                        .font(.system(size: 34))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text((!baseAllowNetwork && !allowOneTimeNetwork) ? "离线或省流量模式下未下载原图" : "预览加载失败")
                        .font(.system(size: 14.5))
                        .foregroundColor(DesignTokens.textPrimary)
                    if !flightPackService.isFlightModeActive {
                        Button {
                            allowOneTimeNetwork = true
                            loadAttempt += 1
                        } label: {
                            Text("重试加载")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 18)
                                .frame(height: 36)
                                .background(Capsule().fill(DesignTokens.accentIndigo))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .glassCircle(size: 38)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        showDetailSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 13))
                            Text("详情")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .glassCapsule()
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                Spacer()

                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            toggleFavorite()
                        } label: {
                            Label(item.isFavorite ? "已收藏" : "收藏", systemImage: item.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(item.isFavorite ? DesignTokens.favoriteRed : .white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Capsule().fill(DesignTokens.surfaceElevated))
                        }
                        .buttonStyle(.plain)

                        Button {
                            showAlbumPicker = true
                        } label: {
                            Label("加入相册", systemImage: "folder.badge.plus")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Capsule().fill(DesignTokens.accentIndigo))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 10) {
                        Button {
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            bookmarkStore.remove(item.id)
                            onResolved("已保留并移出待定")
                            dismiss()
                        } label: {
                            Text("保留并移出待定")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(DesignTokens.freedLime)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(Capsule().fill(DesignTokens.freedLime.opacity(0.16)))
                                .overlay(Capsule().strokeBorder(DesignTokens.freedLime.opacity(0.32), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)

                        Button {
                            enqueueAndRemove()
                        } label: {
                            Text("加入待删")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(Capsule().fill(DesignTokens.destructiveRed))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .shiguangCard(
                    cornerRadius: 20,
                    fill: DesignTokens.canvasBackground.opacity(0.92),
                    borderColor: DesignTokens.glassBorder
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 26)
            }
        }
        .sheet(isPresented: $showAlbumPicker) {
            AlbumPickerSheet(assetIDs: [item.id]) { albumTitle in
                onResolved("已加入「\(albumTitle)」")
            }
            .environmentObject(settingsStore)
        }
        .sheet(isPresented: $showDetailSheet) {
            PhotoDetailSheet(item: item)
                .environmentObject(photoService)
                .environmentObject(statsStore)
                .environmentObject(trashStore)
                .environmentObject(settingsStore)
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .task(id: "\(item.id)-\(loadAttempt)") {
            isLoading = true
            if let local = await flightPackService.loadLocalImage(for: item.id) {
                if !Task.isCancelled {
                    fullImage = local
                    isLoading = false
                }
                return
            }
            let loaded = await photoService.requestImage(
                for: item.asset,
                targetSize: CGSize(width: 1400, height: 1400),
                contentMode: .aspectFit,
                allowNetwork: baseAllowNetwork || allowOneTimeNetwork
            )
            if !Task.isCancelled {
                fullImage = loaded
                isLoading = false
            }
        }
    }

    private func toggleFavorite() {
        let newValue = !item.isFavorite
        Task {
            if (try? await photoService.setFavorite(newValue, for: item.asset)) != nil {
                let updated = item.withFavorite(newValue)
                item = updated
                onItemUpdated(updated)
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
            }
        }
    }

    private func enqueueAndRemove() {
        Task {
            let bytes = await photoService.estimateFileSize(for: item.asset)
            trashStore.enqueue(item: item, estimatedBytes: bytes > 0 ? bytes : item.estimatedBytes)
            bookmarkStore.remove(item.id)
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            onResolved("已加入待删列表")
            dismiss()
        }
    }
}
