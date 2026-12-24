import Photos
import SwiftUI
import UIKit

private enum CompressorMediaTab: String, CaseIterable, Identifiable {
    case video
    case photo

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .video:
            return "视频"
        case .photo:
            return "照片"
        }
    }

    var isVideo: Bool {
        self == .video
    }
}

struct MediaCompressorView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: CompressorMediaTab = .video
    @State private var selectedPreset: MediaCompressionPreset = .videoHEVC1080p
    @State private var candidates: [MediaItem] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isLoading: Bool = true
    @State private var isCompressing: Bool = false
    @State private var progressIndex: Int = 0
    @State private var progressTotal: Int = 0
    @State private var resultMessage: String? = nil
    @State private var resultIsError: Bool = false

    @State private var loadTask: Task<Void, Never>? = nil
    @State private var compressTask: Task<Void, Never>? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    init() {}

    private var availablePresets: [MediaCompressionPreset] {
        MediaCompressionPreset.allCases.filter { $0.isVideo == activeTab.isVideo }
    }

    private var activeEstimatedSourceBytes: Int64 {
        let targets = selectedIDs.isEmpty
            ? candidates
            : candidates.filter { selectedIDs.contains($0.id) }
        return targets.reduce(0) { partial, item in
            Self.saturatingAdd(partial, max(0, item.estimatedBytes))
        }
    }

    private var activeEstimatedSavedBytes: Int64 {
        Self.estimatedSavedBytes(for: activeEstimatedSourceBytes, preset: selectedPreset)
    }

    private var allSelected: Bool {
        !candidates.isEmpty && selectedIDs.count == candidates.count
    }

    private var progressFraction: Double {
        guard progressTotal > 0 else { return 0 }
        let ratio = Double(progressIndex) / Double(progressTotal)
        guard ratio.isFinite else { return 0 }
        return min(1, max(0, ratio))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        mediaTabSwitcher
                        presetSelectorRow
                        summaryCard
                        reassuranceBanner

                        if let resultMessage = resultMessage {
                            resultBanner(resultMessage, isError: resultIsError)
                        }

                        if isLoading {
                            HStack {
                                Spacer()
                                VStack(spacing: 10) {
                                    ProgressView()
                                        .tint(.white)
                                    Text(activeTab.isVideo ? "正在筛选大体积视频…" : "正在筛选大体积照片…")
                                        .font(.system(size: 13))
                                        .foregroundColor(DesignTokens.textSecondary)
                                }
                                .padding(.vertical, 48)
                                Spacer()
                            }
                        } else if candidates.isEmpty {
                            emptyStateView
                        } else {
                            selectionToolbar

                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(candidates) { item in
                                    CompressorTile(
                                        item: item,
                                        preset: selectedPreset,
                                        isSelected: selectedIDs.contains(item.id),
                                        isDisabled: isCompressing,
                                        photoService: photoService,
                                        allowNetwork: !settingsStore.featureFlags.dataSaverMode
                                    ) {
                                        toggleSelection(item.id)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, (selectedIDs.isEmpty && !isCompressing) ? 36 : 128)
                }
            }

            if !selectedIDs.isEmpty || isCompressing {
                stickyBottomBar
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveDismissDisabled(isCompressing)
        .onAppear {
            reloadCandidates()
        }
        .onDisappear {
            cancelAllTasks()
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("视频 / 大图压缩")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("无损感瘦身 · 保留原始拍摄参数与相册归属")
                    .font(.system(size: 12))
                    .foregroundColor(DesignTokens.textSecondary)
            }

            Spacer()

            Button {
                cancelAllTasks()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isCompressing ? Color.white.opacity(0.4) : .white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .disabled(isCompressing)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var mediaTabSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(CompressorMediaTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    guard !isSelected, !isCompressing else { return }
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        activeTab = tab
                        selectedPreset = tab.isVideo ? .videoHEVC1080p : .photo2048
                        selectedIDs.removeAll()
                        resultMessage = nil
                    }
                    reloadCandidates()
                } label: {
                    Text(tab.displayName)
                        .font(.system(size: 14, weight: isSelected ? .bold : .medium))
                        .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(
                            Capsule()
                                .fill(isSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.white.opacity(0.2) : DesignTokens.cardBorder,
                                    lineWidth: 0.7
                                )
                        )
                }
                .buttonStyle(.plain)
                .disabled(isCompressing)
            }
        }
    }

    private var presetSelectorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(availablePresets) { preset in
                    let isSelected = selectedPreset == preset
                    Button {
                        guard !isSelected, !isCompressing else { return }
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        selectedPreset = preset
                    } label: {
                        Text(preset.displayName)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(
                                Capsule()
                                    .fill(isSelected ? DesignTokens.accentBlue : DesignTokens.surfaceElevated)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isSelected ? Color.white.opacity(0.2) : DesignTokens.cardBorder,
                                        lineWidth: 0.7
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isCompressing)
                }
            }
        }
    }

    private var summaryCard: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(selectedIDs.isEmpty ? "预计总计可省空间" : "已选预计可省空间")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
                Text(Formatters.formatBytes(activeEstimatedSavedBytes))
                    .font(.system(size: 26, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.freedLime)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(selectedIDs.isEmpty ? "候选数量" : "已选原始体积")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
                Text(
                    selectedIDs.isEmpty
                        ? "\(candidates.count) 项"
                        : Formatters.formatBytes(activeEstimatedSourceBytes)
                )
                .font(.system(size: 18, weight: .bold))
                .monospacedDigit()
                .foregroundColor(.white)
            }
        }
        .padding(16)
        .shiguangCard(
            cornerRadius: 18,
            fill: Color(hex: 0x151A19),
            borderColor: DesignTokens.freedLime.opacity(0.24)
        )
    }

    private var reassuranceBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 14))
                .foregroundColor(DesignTokens.accentBlue)
            Text("保留拍摄时间、GPS、收藏与所属相册；原文件移入待删列表 30 天可恢复")
                .font(.system(size: 12))
                .foregroundColor(DesignTokens.textSecondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .shiguangCard(
            cornerRadius: 14,
            fill: Color(hex: 0x141824),
            borderColor: DesignTokens.accentBlue.opacity(0.26)
        )
    }

    private func resultBanner(_ message: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 13.5))
                .foregroundColor(isError ? Color(hex: 0xFFD166) : DesignTokens.freedLime)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(DesignTokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .shiguangCard(
            cornerRadius: 14,
            fill: isError ? Color(hex: 0x241B14) : Color(hex: 0x152218),
            borderColor: (isError ? Color(hex: 0xFFD166) : DesignTokens.freedLime).opacity(0.32)
        )
    }

    private var selectionToolbar: some View {
        HStack {
            Text(selectedIDs.isEmpty ? "按体积从大到小排列，默认不勾选" : "已选 \(selectedIDs.count) 项")
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textSecondary)

            Spacer()

            HStack(spacing: 14) {
                Button {
                    guard !isCompressing else { return }
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    if allSelected {
                        selectedIDs.removeAll()
                    } else {
                        selectedIDs = Set(candidates.map(\.id))
                    }
                } label: {
                    Text(allSelected ? "取消全选" : "全部选择")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(DesignTokens.accentBlue)
                }
                .buttonStyle(.plain)
                .disabled(isCompressing)

                if !selectedIDs.isEmpty {
                    Button {
                        guard !isCompressing else { return }
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        selectedIDs.removeAll()
                    } label: {
                        Text("清空")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isCompressing)
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(DesignTokens.surfaceElevated)
                    .frame(width: 68, height: 68)
                Image(systemName: activeTab.isVideo ? "video.slash" : "photo")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundColor(DesignTokens.accentIndigo)
            }
            Text(
                !photoService.authorizationState.canReadAssets
                    ? "请先授予相册访问权限"
                    : "暂无可压缩的大体积\(activeTab.displayName)"
            )
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundColor(DesignTokens.textPrimary)
            Text("已加入待删列表或排除白名单相册的内容会自动跳过")
                .font(.system(size: 12.5))
                .foregroundColor(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 20)
        .shiguangCard(cornerRadius: 18)
    }

    private var stickyBottomBar: some View {
        VStack(spacing: 10) {
            if isCompressing {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("正在压缩 \(progressIndex) / \(progressTotal)…")
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(.white)
                        Spacer()
                        Text("请勿退出应用")
                            .font(.system(size: 11.5))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    ProgressView(value: progressFraction)
                        .tint(DesignTokens.freedLime)
                }
            } else {
                HStack(spacing: 12) {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        selectedIDs.removeAll()
                    } label: {
                        Text("清空")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(DesignTokens.textSecondary)
                            .padding(.horizontal, 20)
                            .frame(height: 48)
                            .background(Capsule().fill(DesignTokens.surfaceElevated))
                            .overlay(Capsule().strokeBorder(DesignTokens.cardBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)

                    Button {
                        compressSelectedItems()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 14, weight: .semibold))
                            Text("安全压缩 (\(selectedIDs.count))")
                                .font(.system(size: 15, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(DesignTokens.accentIndigo))
                    }
                    .buttonStyle(.plain)
                }
            }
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

    // MARK: - Actions

    private func reloadCandidates() {
        loadTask?.cancel()
        isLoading = true
        candidates = []

        guard photoService.authorizationState.canReadAssets else {
            isLoading = false
            return
        }

        let isVideo = activeTab.isVideo
        let service = photoService
        let excludedAlbums = settingsStore.excludedAlbumIDs
        let excludeAlbumOrganized = settingsStore.featureFlags.excludeAlbumOrganized
        let excludeFavorites = settingsStore.featureFlags.excludeFavorites
        let queuedTrashIDs = trashStore.idSet

        loadTask = Task {
            let excludedAlbumAssets = await Task.detached(priority: .userInitiated) { () -> Set<String> in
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

            let combinedExcluded = queuedTrashIDs.union(excludedAlbumAssets)
            let fetched = await service.fetchCompressionCandidates(
                isVideo: isVideo,
                excludedAssetIDs: combinedExcluded,
                limit: 200
            )
            guard !Task.isCancelled else {
                isLoading = false
                return
            }

            let filtered = excludeFavorites ? fetched.filter { !$0.isFavorite } : fetched
            candidates = filtered
            isLoading = false
        }
    }

    private func toggleSelection(_ id: String) {
        guard !isCompressing else { return }
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func compressSelectedItems() {
        guard !isCompressing, !selectedIDs.isEmpty else { return }
        let targets = candidates.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else {
            selectedIDs.removeAll()
            return
        }

        let preset = selectedPreset
        isCompressing = true
        progressTotal = targets.count
        progressIndex = 0
        resultMessage = nil
        resultIsError = false

        compressTask?.cancel()
        compressTask = Task {
            var successCount = 0
            var failedCount = 0
            var savedTotal: Int64 = 0
            var completedIDs = Set<String>()

            for (index, item) in targets.enumerated() {
                if Task.isCancelled { break }
                progressIndex = index + 1
                do {
                    let result = try await CompressionService.compress(item: item, preset: preset)
                    let enqueueBytes = result.originalBytes > 0 ? result.originalBytes : item.estimatedBytes
                    trashStore.enqueue(item: item, estimatedBytes: enqueueBytes)
                    savedTotal = Self.saturatingAdd(savedTotal, result.savedBytes)
                    completedIDs.insert(item.id)
                    successCount += 1
                } catch {
                    failedCount += 1
                }
            }

            candidates.removeAll { completedIDs.contains($0.id) }
            selectedIDs.subtract(completedIDs)
            isCompressing = false
            progressTotal = 0
            progressIndex = 0

            if successCount > 0 && failedCount == 0 {
                resultIsError = false
                resultMessage = "已安全压缩 \(successCount) 项（实际节省 \(Formatters.formatBytes(savedTotal))），原文件已移入待删列表"
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            } else if successCount > 0 {
                resultIsError = true
                resultMessage = "已压缩 \(successCount) 项（省 \(Formatters.formatBytes(savedTotal))），另有 \(failedCount) 项失败已安全保留"
                HapticService.notification(.warning, enabled: settingsStore.hapticsEnabled)
            } else if failedCount > 0 {
                resultIsError = true
                resultMessage = "\(failedCount) 项压缩失败，可能是云端原件未下载或编码格式不支持，原文件已保留"
                HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            }
        }
    }

    private func cancelAllTasks() {
        loadTask?.cancel()
        loadTask = nil
        compressTask?.cancel()
        compressTask = nil
        isCompressing = false
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }

    private static func estimatedSavedBytes(for bytes: Int64, preset: MediaCompressionPreset) -> Int64 {
        guard bytes > 0, preset.estimatedRatio.isFinite else { return 0 }
        let ratio = min(1.0, max(0.0, preset.estimatedRatio))
        let saved = Double(bytes) * (1.0 - ratio)
        guard saved.isFinite, saved > 0 else { return 0 }
        return Int64(saved.rounded())
    }
}

private struct CompressorTile: View {
    let item: MediaItem
    let preset: MediaCompressionPreset
    let isSelected: Bool
    let isDisabled: Bool
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let onTap: () -> Void

    @State private var thumbnail: UIImage? = nil

    private var estimatedSaved: Int64 {
        guard item.estimatedBytes > 0, preset.estimatedRatio.isFinite else { return 0 }
        let ratio = min(1.0, max(0.0, preset.estimatedRatio))
        let saved = Double(item.estimatedBytes) * (1.0 - ratio)
        guard saved.isFinite, saved > 0 else { return 0 }
        return Int64(saved.rounded())
    }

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
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.72)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 50)
                }
                .overlay(alignment: .topLeading) {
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
                .overlay(alignment: .topTrailing) {
                    ZStack {
                        Circle()
                            .fill(isSelected ? DesignTokens.accentIndigo : Color.black.opacity(0.45))
                            .frame(width: 22, height: 22)
                        Circle()
                            .strokeBorder(
                                isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.55),
                                lineWidth: 1.3
                            )
                            .frame(width: 22, height: 22)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .padding(5)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 1) {
                        if item.estimatedBytes > 0 {
                            Text(Formatters.formatBytes(item.estimatedBytes))
                                .font(.system(size: 9.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundColor(.white.opacity(0.9))
                        }
                        if estimatedSaved > 0 {
                            Text("省 \(Formatters.formatBytes(estimatedSaved))")
                                .font(.system(size: 9.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundColor(DesignTokens.freedLime)
                        }
                    }
                    .padding(6)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isSelected ? DesignTokens.accentIndigo : DesignTokens.cardBorder,
                            lineWidth: isSelected ? 2.1 : 0.75
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.7 : 1.0)
        .task(id: item.id) {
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
