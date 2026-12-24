import Photos
import SwiftUI
import UIKit

private enum ScopeTab: String, CaseIterable, Identifiable {
    case all
    case month
    case album

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all:
            return "全部随机"
        case .month:
            return "按月份"
        case .album:
            return "指定相册"
        }
    }
}

struct ScopeFilterSheet: View {
    let isVideo: Bool
    @Binding var scope: ReviewScope
    @Binding var photoSortMode: PhotoSortMode
    @Binding var videoFilterMode: VideoFilterMode
    @Binding var videoSortMode: VideoSortMode
    let onApply: () -> Void

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: ScopeTab
    @State private var draftScope: ReviewScope
    @State private var draftPhotoSortMode: PhotoSortMode
    @State private var draftVideoFilterMode: VideoFilterMode
    @State private var draftVideoSortMode: VideoSortMode

    @State private var months: [MonthBucket] = []
    @State private var progressByMonthID: [String: MonthlyProgress] = [:]
    @State private var albums: [AlbumSummary] = []
    @State private var isLoadingSources: Bool = true

    private let monthColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private let pillColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    init(
        isVideo: Bool,
        scope: Binding<ReviewScope>,
        photoSortMode: Binding<PhotoSortMode>,
        videoFilterMode: Binding<VideoFilterMode>,
        videoSortMode: Binding<VideoSortMode>,
        onApply: @escaping () -> Void
    ) {
        self.isVideo = isVideo
        self._scope = scope
        self._photoSortMode = photoSortMode
        self._videoFilterMode = videoFilterMode
        self._videoSortMode = videoSortMode
        self.onApply = onApply

        let initialScope = scope.wrappedValue
        let initialTab: ScopeTab
        switch initialScope {
        case .all:
            initialTab = .all
        case .month:
            initialTab = .month
        case .album:
            initialTab = .album
        }
        self._selectedTab = State(initialValue: initialTab)
        self._draftScope = State(initialValue: initialScope)
        self._draftPhotoSortMode = State(initialValue: photoSortMode.wrappedValue)
        self._draftVideoFilterMode = State(initialValue: videoFilterMode.wrappedValue)
        self._draftVideoSortMode = State(initialValue: videoSortMode.wrappedValue)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        scopeSection
                        if isVideo {
                            videoFilterSection
                            videoSortSection
                        } else {
                            photoSortSection
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 108)
                }
            }

            bottomActionBar
        }
        .task {
            await loadScopeSources()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(isVideo ? "视频筛选与排序" : "照片筛选与排序")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("当前范围：\(draftScope.displayName)")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(DesignTokens.accentBlue)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭筛选")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Scope Picker

    private var scopeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("筛选范围")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    ForEach(ScopeTab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        Button {
                            guard !isSelected else { return }
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                selectedTab = tab
                                if tab == .all {
                                    draftScope = .all
                                }
                            }
                        } label: {
                            Text(tab.displayName)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            isSelected ? Color.white.opacity(0.2) : Color.white.opacity(0.06),
                                            lineWidth: 0.7
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                switch selectedTab {
                case .all:
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(DesignTokens.accentIndigo)
                        Text(isVideo ? "从全图库视频中抽取整理队列" : "从全图库照片中抽取整理队列")
                            .font(.system(size: 13.5))
                            .foregroundColor(DesignTokens.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)

                case .month:
                    monthGridView

                case .album:
                    albumListView
                }
            }
            .padding(14)
            .shiguangCard(cornerRadius: 18)
        }
    }

    private var monthGridView: some View {
        Group {
            if isLoadingSources {
                HStack {
                    Spacer()
                    ProgressView()
                        .tint(.white)
                        .padding(.vertical, 16)
                    Spacer()
                }
            } else if months.isEmpty {
                Text("暂无可选月份")
                    .font(.system(size: 13.5))
                    .foregroundColor(DesignTokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                LazyVGrid(columns: monthColumns, spacing: 8) {
                    ForEach(months) { bucket in
                        let bucketScope = ReviewScope.month(year: bucket.year, month: bucket.month)
                        let isSelected = draftScope == bucketScope
                        let progress = progressByMonthID[bucket.id]
                        let safeFraction: Double = {
                            guard let raw = progress?.fraction, raw.isFinite else { return 0 }
                            return min(1, max(0, raw))
                        }()
                        Button {
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            draftScope = bucketScope
                        } label: {
                            VStack(spacing: 4) {
                                Text(bucket.displayTitle)
                                    .font(.system(size: 12.5, weight: isSelected ? .bold : .semibold))
                                    .foregroundColor(isSelected ? .white : DesignTokens.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)

                                if let progress = progress {
                                    if progress.isComplete {
                                        HStack(spacing: 2) {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 8.5, weight: .bold))
                                            Text("已整理")
                                                .font(.system(size: 9.5, weight: .bold))
                                        }
                                        .foregroundColor(isSelected ? .white : DesignTokens.freedLime)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule()
                                                .fill(
                                                    isSelected
                                                        ? Color.white.opacity(0.22)
                                                        : DesignTokens.freedLime.opacity(0.16)
                                                )
                                        )
                                    } else {
                                        Text("\(progress.reviewedCount)/\(bucket.count)")
                                            .font(.system(size: 10.5))
                                            .monospacedDigit()
                                            .foregroundColor(isSelected ? Color.white.opacity(0.88) : DesignTokens.textTertiary)
                                    }

                                    GeometryReader { proxy in
                                        ZStack(alignment: .leading) {
                                            Capsule()
                                                .fill(Color.white.opacity(isSelected ? 0.25 : 0.12))
                                            Capsule()
                                                .fill(
                                                    progress.isComplete
                                                        ? DesignTokens.freedLime
                                                        : (isSelected ? Color.white : DesignTokens.accentBlue)
                                                )
                                                .frame(width: max(0, proxy.size.width * CGFloat(safeFraction)))
                                        }
                                    }
                                    .frame(height: 3)
                                    .padding(.top, 1)
                                } else {
                                    Text("\(bucket.count) 项")
                                        .font(.system(size: 10.5))
                                        .monospacedDigit()
                                        .foregroundColor(isSelected ? Color.white.opacity(0.88) : DesignTokens.textTertiary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        isSelected
                                            ? Color.white.opacity(0.24)
                                            : (progress?.isComplete == true ? DesignTokens.freedLime.opacity(0.32) : DesignTokens.cardBorder),
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var albumListView: some View {
        Group {
            if isLoadingSources {
                HStack {
                    Spacer()
                    ProgressView()
                        .tint(.white)
                        .padding(.vertical, 16)
                    Spacer()
                }
            } else if albums.isEmpty {
                Text("暂无自定义相册")
                    .font(.system(size: 13.5))
                    .foregroundColor(DesignTokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                        let albumScope = ReviewScope.album(id: album.id, title: album.title)
                        let isSelected = draftScope == albumScope
                        ScopeAlbumRow(album: album, isSelected: isSelected) {
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            draftScope = albumScope
                        }
                        if index < albums.count - 1 {
                            Rectangle()
                                .fill(DesignTokens.subtleDivider)
                                .frame(height: 0.75)
                                .padding(.leading, 56)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sort / Filter Pills

    private var photoSortSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("排序方式")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            LazyVGrid(columns: pillColumns, spacing: 8) {
                ForEach(PhotoSortMode.allCases) { mode in
                    pillButton(
                        title: mode.displayName,
                        icon: mode.sfSymbol,
                        isSelected: draftPhotoSortMode == mode
                    ) {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        draftPhotoSortMode = mode
                    }
                }
            }
            .padding(14)
            .shiguangCard(cornerRadius: 18)

            if draftPhotoSortMode == .largest {
                Text("大文件优先会读取本地资源元数据，仅用于本机排序。")
                    .font(.system(size: 12))
                    .foregroundColor(DesignTokens.textTertiary)
                    .padding(.leading, 4)
            }
        }
    }

    private var videoFilterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("视频筛选")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            LazyVGrid(columns: pillColumns, spacing: 8) {
                ForEach(VideoFilterMode.allCases) { mode in
                    pillButton(
                        title: mode.displayName,
                        icon: mode.sfSymbol,
                        isSelected: draftVideoFilterMode == mode
                    ) {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        draftVideoFilterMode = mode
                    }
                }
            }
            .padding(14)
            .shiguangCard(cornerRadius: 18)
        }
    }

    private var videoSortSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("排序方式")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            LazyVGrid(columns: pillColumns, spacing: 8) {
                ForEach(VideoSortMode.allCases) { mode in
                    pillButton(
                        title: mode.displayName,
                        icon: mode.sfSymbol,
                        isSelected: draftVideoSortMode == mode
                    ) {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        draftVideoSortMode = mode
                    }
                }
            }
            .padding(14)
            .shiguangCard(cornerRadius: 18)
        }
    }

    private func pillButton(
        title: String,
        icon: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                Capsule()
                    .fill(isSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.white.opacity(0.22) : DesignTokens.cardBorder,
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Bar

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Text("取消")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(DesignTokens.surfaceElevated))
                    .overlay(Capsule().strokeBorder(DesignTokens.cardBorder, lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            Button {
                applyChanges()
            } label: {
                Text("应用筛选")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(DesignTokens.accentIndigo))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .background(
            DesignTokens.canvasBackground.opacity(0.95)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(DesignTokens.subtleDivider)
                        .frame(height: 0.75)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Data & Actions

    private func loadScopeSources() async {
        let fetchedMonths = photoService.fetchAvailableMonths(isVideo: isVideo)
        let fetchedAlbums = AlbumService.fetchUserAlbums(onlyEditable: false)
        months = fetchedMonths
        albums = fetchedAlbums
        isLoadingSources = false

        let progressList = await photoService.fetchMonthlyProgress(
            isVideo: isVideo,
            seenIDs: seenStore.seenIDs
        )
        guard !Task.isCancelled else { return }
        var map: [String: MonthlyProgress] = [:]
        for entry in progressList {
            map[entry.id] = entry
        }
        progressByMonthID = map
    }

    private func applyChanges() {
        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
        scope = draftScope
        if isVideo {
            videoFilterMode = draftVideoFilterMode
            videoSortMode = draftVideoSortMode
        } else {
            photoSortMode = draftPhotoSortMode
        }
        onApply()
        dismiss()
    }
}

private struct ScopeAlbumRow: View {
    let album: AlbumSummary
    let isSelected: Bool
    let onTap: () -> Void

    @State private var coverImage: UIImage? = nil

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(DesignTokens.surfaceElevated)
                    .frame(width: 42, height: 42)
                    .overlay {
                        if let coverImage = coverImage {
                            Image(uiImage: coverImage)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 15))
                                .foregroundColor(DesignTokens.textTertiary)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(album.title)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                        .lineLimit(1)
                    Text("\(album.count) 项")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textSecondary)
                }

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(DesignTokens.accentIndigo)
                } else {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.4)
                        .frame(width: 20, height: 20)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: album.id) {
            let image = await AlbumService.fetchAlbumCover(
                collection: album.collection,
                targetSize: CGSize(width: 100, height: 100)
            )
            if !Task.isCancelled {
                coverImage = image
            }
        }
    }
}
