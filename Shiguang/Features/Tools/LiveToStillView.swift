import Photos
import SwiftUI
import UIKit

struct LiveToStillView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var candidates: [LiveToStillCandidate] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isLoading: Bool = true
    @State private var estimatedIDs: Set<String> = []
    @State private var isConverting: Bool = false
    @State private var convertedProgress: Int = 0
    @State private var convertingTotal: Int = 0
    @State private var resultMessage: String? = nil
    @State private var resultIsError: Bool = false
    @State private var previewCandidate: LiveToStillCandidate? = nil

    @State private var loadTask: Task<Void, Never>? = nil
    @State private var estimateTask: Task<Void, Never>? = nil
    @State private var convertTask: Task<Void, Never>? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    init() {}

    private var totalEstimatedSavings: Int64 {
        candidates.reduce(0) { partial, item in
            Self.saturatingAdd(partial, max(0, item.pairedVideoBytes))
        }
    }

    private var selectedEstimatedSavings: Int64 {
        candidates
            .filter { selectedIDs.contains($0.id) }
            .reduce(0) { partial, item in
                Self.saturatingAdd(partial, max(0, item.pairedVideoBytes))
            }
    }

    private var allSelected: Bool {
        !candidates.isEmpty && selectedIDs.count == candidates.count
    }

    private var convertProgressFraction: Double {
        guard convertingTotal > 0 else { return 0 }
        let ratio = Double(convertedProgress) / Double(convertingTotal)
        guard ratio.isFinite else { return 0 }
        return min(1, max(0, ratio))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                if isLoading {
                    Spacer()
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white)
                        Text("正在读取实况照片…")
                            .font(.system(size: 13.5))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            summarySavingsCard

                            reassuranceBanner

                            if let resultMessage = resultMessage {
                                resultBanner(resultMessage, isError: resultIsError)
                            }

                            if candidates.isEmpty {
                                emptyStateView
                            } else {
                                selectionToolbar

                                LazyVGrid(columns: columns, spacing: 6) {
                                    ForEach(candidates) { candidate in
                                        LiveToStillTile(
                                            candidate: candidate,
                                            isEstimated: estimatedIDs.contains(candidate.id),
                                            isSelected: selectedIDs.contains(candidate.id),
                                            isDisabled: isConverting,
                                            photoService: photoService,
                                            allowNetwork: !settingsStore.featureFlags.dataSaverMode,
                                            onToggleSelect: {
                                                toggleSelection(candidate.id)
                                            },
                                            onPreview: {
                                                previewCandidate = candidate
                                            }
                                        )
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, (selectedIDs.isEmpty && !isConverting) ? 36 : 132)
                    }
                }
            }

            if !selectedIDs.isEmpty || isConverting {
                stickyBottomBar
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveDismissDisabled(isConverting)
        .sheet(item: $previewCandidate) { candidate in
            LiveToStillPreviewSheet(
                candidate: candidate,
                isSelected: selectedIDs.contains(candidate.id),
                photoService: photoService,
                allowNetwork: !settingsStore.featureFlags.dataSaverMode
            ) {
                toggleSelection(candidate.id)
            }
        }
        .onAppear {
            startLoadingCandidates()
        }
        .onDisappear {
            cancelAllTasks()
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live Photo 实况转静态")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("移除附带短视频 · 保留静态原画")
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
                    .foregroundColor(isConverting ? Color.white.opacity(0.4) : .white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .disabled(isConverting)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var summarySavingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedIDs.isEmpty ? "预计总计可省空间" : "已选预计可省空间")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text(
                        Formatters.formatBytes(
                            selectedIDs.isEmpty ? totalEstimatedSavings : selectedEstimatedSavings
                        )
                    )
                    .font(.system(size: 26, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.freedLime)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("实况照片")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text("\(candidates.count) 张")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(.white)
                }
            }

            if estimatedIDs.count < candidates.count && !candidates.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.75)
                        .tint(DesignTokens.accentBlue)
                    Text("正在估算体积 \(estimatedIDs.count) / \(candidates.count)…")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textTertiary)
                }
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
            Text("将保留拍摄时间、地点、EXIF 与所属相册；原实况图移入待删列表（系统最近删除 30 天可恢复）")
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
            Text(selectedIDs.isEmpty ? "轻点照片手动选择" : "已选 \(selectedIDs.count) 张")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textSecondary)

            Spacer()

            HStack(spacing: 14) {
                Button {
                    guard !isConverting else { return }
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
                .disabled(isConverting)

                if !selectedIDs.isEmpty {
                    Button {
                        guard !isConverting else { return }
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        selectedIDs.removeAll()
                    } label: {
                        Text("清空")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isConverting)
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
                Image(systemName: "livephoto")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundColor(DesignTokens.accentIndigo)
            }

            Text(
                !photoService.authorizationState.canReadAssets
                    ? "请先授予相册访问权限"
                    : "暂无可转换的实况照片"
            )
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundColor(DesignTokens.textPrimary)

            Text("已加入待删列表或白名单相册的实况照片会自动跳过")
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
            if isConverting {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("正在转换 \(convertedProgress) / \(convertingTotal)…")
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(.white)
                        Spacer()
                        Text("请勿退出应用")
                            .font(.system(size: 11.5))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    ProgressView(value: convertProgressFraction)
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
                        convertSelectedItems()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 14, weight: .semibold))
                            Text("安全转为静态 (\(selectedIDs.count))")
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

    // MARK: - Data & Conversion

    private func startLoadingCandidates() {
        guard loadTask == nil else { return }
        guard photoService.authorizationState.canReadAssets else {
            isLoading = false
            return
        }

        let service = photoService
        let excludedAlbums = settingsStore.excludedAlbumIDs
        let queuedTrashIDs = trashStore.idSet

        loadTask = Task {
            let excludedAlbumAssets = excludedAlbums.isEmpty
                ? Set<String>()
                : AlbumService.fetchAssetIDs(inAlbumIDs: excludedAlbums)
            let combinedExcluded = queuedTrashIDs.union(excludedAlbumAssets)

            let liveItems = service.fetchLivePhotoCandidates(excludedAssetIDs: combinedExcluded)
            guard !Task.isCancelled else {
                isLoading = false
                loadTask = nil
                return
            }

            candidates = liveItems.map { item in
                LiveToStillCandidate(
                    id: item.id,
                    item: item,
                    photoBytes: 0,
                    pairedVideoBytes: 0
                )
            }
            estimatedIDs.removeAll()
            isLoading = false
            loadTask = nil

            startEstimatingSavings(for: liveItems)
        }
    }

    private func startEstimatingSavings(for items: [MediaItem]) {
        estimateTask?.cancel()
        guard !items.isEmpty else { return }

        let service = photoService
        let maxConcurrent = min(6, items.count)

        estimateTask = Task {
            await withTaskGroup(of: (String, Int64, Int64).self) { group in
                var iterator = items.makeIterator()
                for _ in 0..<maxConcurrent {
                    if let next = iterator.next() {
                        group.addTask { @MainActor in
                            let savings = await service.estimateLivePhotoSavings(for: next.asset)
                            return (next.id, max(0, savings.photoBytes), max(0, savings.videoBytes))
                        }
                    }
                }

                while let (id, photoBytes, videoBytes) = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    if let index = candidates.firstIndex(where: { $0.id == id }) {
                        let existing = candidates[index]
                        candidates[index] = LiveToStillCandidate(
                            id: existing.id,
                            item: existing.item,
                            photoBytes: photoBytes,
                            pairedVideoBytes: videoBytes
                        )
                    }
                    estimatedIDs.insert(id)

                    if let next = iterator.next() {
                        group.addTask { @MainActor in
                            let savings = await service.estimateLivePhotoSavings(for: next.asset)
                            return (next.id, max(0, savings.photoBytes), max(0, savings.videoBytes))
                        }
                    }
                }
            }
        }
    }

    private func toggleSelection(_ id: String) {
        guard !isConverting else { return }
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func convertSelectedItems() {
        guard !isConverting, !selectedIDs.isEmpty else { return }
        let targets = candidates.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else {
            selectedIDs.removeAll()
            return
        }

        estimateTask?.cancel()
        isConverting = true
        convertingTotal = targets.count
        convertedProgress = 0
        resultMessage = nil
        resultIsError = false

        convertTask?.cancel()
        convertTask = Task {
            var successCount = 0
            var failedCount = 0
            var netSavedBytes: Int64 = 0
            var convertedIDs = Set<String>()

            for (index, candidate) in targets.enumerated() {
                if Task.isCancelled { break }
                convertedProgress = index + 1

                do {
                    let result = try await LiveToStillService.convertToStill(item: candidate.item)
                    let originalTotal = Self.saturatingAdd(
                        max(0, candidate.photoBytes),
                        max(0, candidate.pairedVideoBytes)
                    )
                    let enqueueBytes = originalTotal > 0 ? originalTotal : max(0, result.estimatedSavedBytes)
                    trashStore.enqueue(item: candidate.item, estimatedBytes: enqueueBytes)

                    let saved = result.estimatedSavedBytes > 0
                        ? result.estimatedSavedBytes
                        : max(0, candidate.pairedVideoBytes)
                    netSavedBytes = Self.saturatingAdd(netSavedBytes, saved)
                    convertedIDs.insert(candidate.id)
                    successCount += 1
                } catch {
                    failedCount += 1
                }
            }

            candidates.removeAll { convertedIDs.contains($0.id) }
            selectedIDs.subtract(convertedIDs)
            estimatedIDs.subtract(convertedIDs)
            isConverting = false
            convertingTotal = 0
            convertedProgress = 0

            let unestimatedRemaining = candidates
                .filter { !estimatedIDs.contains($0.id) }
                .map(\.item)
            if !unestimatedRemaining.isEmpty && !Task.isCancelled {
                startEstimatingSavings(for: unestimatedRemaining)
            }

            if successCount > 0 && failedCount == 0 {
                resultIsError = false
                resultMessage = "已安全转换 \(successCount) 张（预计净省 \(Formatters.formatBytes(netSavedBytes))），原实况图已移入待删列表"
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            } else if successCount > 0 {
                resultIsError = true
                resultMessage = "已转换 \(successCount) 张（净省 \(Formatters.formatBytes(netSavedBytes))），另有 \(failedCount) 张转换失败已保留"
                HapticService.notification(.warning, enabled: settingsStore.hapticsEnabled)
            } else if failedCount > 0 {
                resultIsError = true
                resultMessage = "\(failedCount) 张转换失败，可能位于 iCloud 云端尚未下载，原图已安全保留"
                HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            }
        }
    }

    private func cancelAllTasks() {
        loadTask?.cancel()
        loadTask = nil
        estimateTask?.cancel()
        estimateTask = nil
        convertTask?.cancel()
        convertTask = nil
        isConverting = false
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

// MARK: - Grid Tile & Preview

private struct LiveToStillTile: View {
    let candidate: LiveToStillCandidate
    let isEstimated: Bool
    let isSelected: Bool
    let isDisabled: Bool
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let onToggleSelect: () -> Void
    let onPreview: () -> Void

    @State private var thumbnail: UIImage? = nil

    var body: some View {
        Color(hex: 0x1A1A22)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail = thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "livephoto")
                        .font(.system(size: 18))
                        .foregroundColor(Color.white.opacity(0.28))
                }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.68)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 44)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !isDisabled else { return }
                onToggleSelect()
            }
            .onLongPressGesture(minimumDuration: 0.35) {
                guard !isDisabled else { return }
                onPreview()
            }
            .overlay(alignment: .topLeading) {
                Image(systemName: "livephoto")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(hex: 0xFFD166))
                    .padding(4.5)
                    .background(Circle().fill(Color.black.opacity(0.58)))
                    .padding(5)
                    .allowsHitTesting(false)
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
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                Text(
                    candidate.pairedVideoBytes > 0
                        ? "省 \(Formatters.formatBytes(candidate.pairedVideoBytes))"
                        : (isEstimated ? "未检测到视频" : "估算中")
                )
                .font(.system(size: 9.5, weight: .bold))
                .monospacedDigit()
                .foregroundColor(
                    candidate.pairedVideoBytes > 0
                        ? DesignTokens.freedLime
                        : (isEstimated ? DesignTokens.textTertiary : DesignTokens.textSecondary)
                )
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.black.opacity(0.62)))
                .padding(5)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: onPreview) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.black.opacity(0.56)))
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .padding(4)
                .accessibilityLabel("预览实况照片")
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
            .opacity(isDisabled ? 0.72 : 1.0)
            .task(id: candidate.id) {
                let image = await photoService.requestImage(
                    for: candidate.item.asset,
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

private struct LiveToStillPreviewSheet: View {
    let candidate: LiveToStillCandidate
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let onToggleSelection: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var fullImage: UIImage? = nil
    @State private var isLoadingImage: Bool = true
    @State private var allowOneTimeNetwork: Bool = false
    @State private var loadAttempt: Int = 0
    @State private var localSelected: Bool

    init(
        candidate: LiveToStillCandidate,
        isSelected: Bool,
        photoService: PhotoLibraryService,
        allowNetwork: Bool,
        onToggleSelection: @escaping () -> Void
    ) {
        self.candidate = candidate
        self.photoService = photoService
        self.allowNetwork = allowNetwork
        self.onToggleSelection = onToggleSelection
        self._localSelected = State(initialValue: isSelected)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let fullImage = fullImage {
                Image(uiImage: fullImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isLoadingImage {
                ProgressView()
                    .tint(.white)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: (!allowNetwork && !allowOneTimeNetwork) ? "icloud.slash" : "photo")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text((!allowNetwork && !allowOneTimeNetwork) ? "省流量模式下未下载 iCloud 原图" : "预览加载失败")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    Button {
                        allowOneTimeNetwork = true
                        loadAttempt += 1
                    } label: {
                        Text((!allowNetwork && !allowOneTimeNetwork) ? "本次联网加载" : "重试")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 36)
                            .background(Capsule().fill(DesignTokens.accentIndigo))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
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

                    if candidate.pairedVideoBytes > 0 {
                        Text("预计省 \(Formatters.formatBytes(candidate.pairedVideoBytes))")
                            .font(.system(size: 12.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundColor(DesignTokens.freedLime)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .glassCapsule()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                Spacer()

                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("静态图 \(Formatters.formatBytes(candidate.photoBytes)) · 实况视频 \(Formatters.formatBytes(candidate.pairedVideoBytes))")
                                .font(.system(size: 12.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundColor(.white)
                            Text("\(candidate.item.pixelWidth) × \(candidate.item.pixelHeight) · \(candidate.item.relativeDateText)")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundColor(DesignTokens.textSecondary)
                        }
                        Spacer()
                    }

                    Button {
                        localSelected.toggle()
                        onToggleSelection()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: localSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 15, weight: .semibold))
                            Text(localSelected ? "已选为待转换" : "选择此实况照片")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            Capsule()
                                .fill(localSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
                .shiguangCard(
                    cornerRadius: 20,
                    fill: DesignTokens.canvasBackground.opacity(0.9),
                    borderColor: DesignTokens.glassBorder
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
        }
        .task(id: "\(candidate.id)-\(loadAttempt)") {
            isLoadingImage = true
            let loaded = await photoService.requestImage(
                for: candidate.item.asset,
                targetSize: CGSize(width: 1400, height: 1400),
                contentMode: .aspectFit,
                allowNetwork: allowNetwork || allowOneTimeNetwork
            )
            if !Task.isCancelled {
                fullImage = loaded
                isLoadingImage = false
            }
        }
    }
}
