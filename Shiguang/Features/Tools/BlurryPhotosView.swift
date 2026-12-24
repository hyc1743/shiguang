import Photos
import SwiftUI
import UIKit

private enum BlurScanRange: String, CaseIterable, Identifiable {
    case recent300
    case recent1000
    case all

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .recent300:
            return "最近 300 张"
        case .recent1000:
            return "最近 1000 张"
        case .all:
            return "全图库"
        }
    }

    var limit: Int? {
        switch self {
        case .recent300:
            return 300
        case .recent1000:
            return 1000
        case .all:
            return nil
        }
    }
}

private enum BlurIssueFilter: String, CaseIterable, Identifiable {
    case all
    case blurry
    case dark
    case bright

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all:
            return "全部"
        case .blurry:
            return "疑似模糊"
        case .dark:
            return "画面过暗"
        case .bright:
            return "画面过曝"
        }
    }

    func matches(_ issue: ImageQualityIssue) -> Bool {
        switch self {
        case .all:
            return true
        case .blurry:
            return issue == .blurry
        case .dark:
            return issue == .dark
        case .bright:
            return issue == .bright
        }
    }
}

struct BlurryPhotosView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var scanRange: BlurScanRange = .recent300
    @State private var sensitivity: BlurSensitivity = .balanced
    @State private var issueFilter: BlurIssueFilter = .all
    @State private var isScanning: Bool = false
    @State private var hasScannedOnce: Bool = false
    @State private var processedCount: Int = 0
    @State private var totalCount: Int = 0
    @State private var candidates: [BlurCandidate] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isEnqueuing: Bool = false
    @State private var toastMessage: String? = nil
    @State private var previewCandidate: BlurCandidate? = nil

    @State private var scanTask: Task<Void, Never>? = nil
    @State private var enqueueTask: Task<Void, Never>? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    init() {}

    private var progressFraction: Double {
        guard totalCount > 0 else { return 0 }
        let ratio = Double(processedCount) / Double(totalCount)
        guard ratio.isFinite else { return 0 }
        return min(1, max(0, ratio))
    }

    private var filteredCandidates: [BlurCandidate] {
        candidates.filter { issueFilter.matches($0.issue) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        controlsCard

                        infoBanner

                        if isScanning {
                            progressCard
                        }

                        if !candidates.isEmpty {
                            issueFilterRow

                            if filteredCandidates.isEmpty {
                                Text("当前分类下没有候选照片")
                                    .font(.system(size: 13.5))
                                    .foregroundColor(DesignTokens.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 36)
                            } else {
                                LazyVGrid(columns: columns, spacing: 6) {
                                    ForEach(filteredCandidates) { candidate in
                                        BlurCandidateTile(
                                            candidate: candidate,
                                            isSelected: selectedIDs.contains(candidate.id),
                                            photoService: photoService,
                                            allowNetwork: !settingsStore.featureFlags.dataSaverMode,
                                            onTapToggle: {
                                                toggleSelection(candidate.id)
                                            },
                                            onPreview: {
                                                previewCandidate = candidate
                                            }
                                        )
                                    }
                                }
                            }
                        } else if !isScanning {
                            emptyOrIdleView
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, selectedIDs.isEmpty ? 36 : 120)
                }
            }

            if !selectedIDs.isEmpty {
                stickyBottomBar
            }

            if let toastMessage = toastMessage {
                toastBanner(toastMessage)
                    .padding(.bottom, selectedIDs.isEmpty ? 28 : 96)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $previewCandidate) { candidate in
            BlurCandidatePreviewSheet(
                candidate: candidate,
                isSelected: selectedIDs.contains(candidate.id),
                photoService: photoService,
                allowNetwork: !settingsStore.featureFlags.dataSaverMode,
                onToggleSelection: {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    toggleSelection(candidate.id)
                }
            )
        }
        .onDisappear {
            cancelAllTasks()
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("模糊废片筛查")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("本地检测清晰度与曝光 · 仅读取缩略图")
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
                    .foregroundColor(.white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("扫描范围")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)

                HStack(spacing: 8) {
                    ForEach(BlurScanRange.allCases) { range in
                        let isSelected = scanRange == range
                        Button {
                            guard !isSelected else { return }
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            scanRange = range
                        } label: {
                            Text(range.displayName)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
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
                        .disabled(isScanning)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("检测灵敏度")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)

                HStack(spacing: 8) {
                    ForEach(BlurSensitivity.allCases) { option in
                        let isSelected = sensitivity == option
                        Button {
                            guard !isSelected else { return }
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            sensitivity = option
                        } label: {
                            Text(option.displayName)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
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
                        .disabled(isScanning)
                    }
                }
            }

            Button {
                if isScanning {
                    stopScan()
                } else {
                    startScan()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isScanning ? "stop.fill" : "aqi.medium")
                        .font(.system(size: 14, weight: .semibold))
                    Text(isScanning ? "停止" : "开始扫描")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    Capsule()
                        .fill(isScanning ? DesignTokens.destructiveRed.opacity(0.86) : DesignTokens.accentIndigo)
                )
            }
            .buttonStyle(.plain)
            .disabled(!photoService.authorizationState.canReadAssets || isEnqueuing)
        }
        .padding(14)
        .shiguangCard(cornerRadius: 18)
    }

    private var infoBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundColor(DesignTokens.accentBlue)
            Text("仅供人工复核，默认不勾选任何照片")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(DesignTokens.textPrimary.opacity(0.88))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .shiguangCard(
            cornerRadius: 12,
            fill: Color(hex: 0x141926),
            borderColor: DesignTokens.accentBlue.opacity(0.28)
        )
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已分析 \(processedCount) / \(totalCount) 张 · 仅读取本地缩略图")
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textPrimary)
                Spacer()
                Text("\(Int((progressFraction * 100).rounded()))%")
                    .font(.system(size: 12, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.accentBlue)
            }

            ProgressView(value: progressFraction)
                .tint(DesignTokens.accentIndigo)
        }
        .padding(14)
        .shiguangCard(cornerRadius: 16)
    }

    private var issueFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BlurIssueFilter.allCases) { filter in
                    let count = candidates.filter { filter.matches($0.issue) }.count
                    let isSelected = issueFilter == filter
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        issueFilter = filter
                    } label: {
                        HStack(spacing: 4) {
                            Text(filter.displayName)
                            Text("\(count)")
                                .monospacedDigit()
                                .foregroundColor(isSelected ? Color.white.opacity(0.86) : DesignTokens.textTertiary)
                        }
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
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
                }
            }
        }
    }

    private var emptyOrIdleView: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(DesignTokens.surfaceElevated)
                    .frame(width: 68, height: 68)
                Image(systemName: hasScannedOnce ? "checkmark.circle" : "aqi.medium")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundColor(hasScannedOnce ? DesignTokens.freedLime : Color(hex: 0xFFB74D))
            }

            Text(
                !photoService.authorizationState.canReadAssets
                    ? "请先授予相册访问权限"
                    : (hasScannedOnce ? "没有筛查出明显的模糊或过曝照片" : "点击「开始扫描」筛查疑似废片")
            )
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundColor(DesignTokens.textPrimary)
            .multilineTextAlignment(.center)

            Text(
                hasScannedOnce
                    ? "可尝试调宽灵敏度，或扩大扫描范围"
                    : "点击图片勾选，长按或点右下角图标可全屏复核"
            )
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
        HStack(spacing: 12) {
            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                selectedIDs.removeAll()
            } label: {
                Text("清空选择")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(Capsule().fill(DesignTokens.surfaceElevated))
                    .overlay(Capsule().strokeBorder(DesignTokens.cardBorder, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(isEnqueuing)

            Button {
                enqueueSelectedItems()
            } label: {
                HStack(spacing: 8) {
                    if isEnqueuing {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(isEnqueuing ? "正在估算体积…" : "加入待删 (\(selectedIDs.count))")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Capsule().fill(DesignTokens.destructiveRed))
            }
            .buttonStyle(.plain)
            .disabled(isEnqueuing)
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

    private func toastBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13.5))
                .foregroundColor(DesignTokens.freedLime)
            Text(message)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassCapsule()
    }

    // MARK: - Actions

    private func startScan() {
        scanTask?.cancel()
        candidates = []
        selectedIDs.removeAll()
        issueFilter = .all
        processedCount = 0
        totalCount = 0
        hasScannedOnce = false
        isScanning = true

        let selectedRange = scanRange
        let activeSensitivity = sensitivity
        let service = photoService
        let excludedAlbums = settingsStore.excludedAlbumIDs
        let excludeFavorites = settingsStore.featureFlags.excludeFavorites
        let excludeAlbumOrganized = settingsStore.featureFlags.excludeAlbumOrganized
        let queuedTrashIDs = trashStore.idSet

        scanTask = Task {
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
                isScanning = false
                return
            }

            let rawItems = service.fetchAssets(
                inScope: .all,
                isVideo: false,
                limit: selectedRange.limit
            )
            let filtered = rawItems.filter { item in
                if queuedTrashIDs.contains(item.id) { return false }
                if excludedAssetIDs.contains(item.id) { return false }
                if excludeFavorites && item.isFavorite { return false }
                return true
            }

            guard !Task.isCancelled else {
                isScanning = false
                return
            }

            totalCount = filtered.count
            processedCount = 0

            if filtered.isEmpty {
                isScanning = false
                hasScannedOnce = true
                return
            }

            let found = await AnalysisService.scanBlurryPhotos(
                items: filtered,
                sensitivity: activeSensitivity,
                photoService: service
            ) { done, total in
                processedCount = done
                totalCount = total
            }

            guard !Task.isCancelled else {
                isScanning = false
                return
            }

            candidates = found
            selectedIDs.removeAll()
            isScanning = false
            hasScannedOnce = true
            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
        }
    }

    private func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    private func toggleSelection(_ id: String) {
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func enqueueSelectedItems() {
        guard !isEnqueuing, !selectedIDs.isEmpty else { return }
        let targets = candidates.filter { selectedIDs.contains($0.id) }.map(\.item)
        guard !targets.isEmpty else {
            selectedIDs.removeAll()
            return
        }

        isEnqueuing = true
        let service = photoService
        enqueueTask?.cancel()
        enqueueTask = Task {
            let estimatedMap = await estimateSizesConcurrently(for: targets, service: service)
            guard !Task.isCancelled else {
                isEnqueuing = false
                return
            }

            var enqueuedSet = Set<String>()
            for item in targets {
                let bytes = estimatedMap[item.id] ?? item.estimatedBytes
                trashStore.enqueue(item: item, estimatedBytes: bytes)
                enqueuedSet.insert(item.id)
            }

            selectedIDs.subtract(enqueuedSet)
            candidates.removeAll { enqueuedSet.contains($0.id) }
            isEnqueuing = false
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            showToast("已将 \(enqueuedSet.count) 项加入待删列表")
        }
    }

    private func estimateSizesConcurrently(
        for items: [MediaItem],
        service: PhotoLibraryService
    ) async -> [String: Int64] {
        var results: [String: Int64] = [:]
        let maxConcurrent = min(6, items.count)
        guard maxConcurrent > 0 else { return results }

        await withTaskGroup(of: (String, Int64).self) { group in
            var iterator = items.makeIterator()
            for _ in 0..<maxConcurrent {
                if let next = iterator.next() {
                    group.addTask { @MainActor in
                        let bytes = await service.estimateFileSize(for: next.asset)
                        return (next.id, bytes)
                    }
                }
            }

            while let (id, bytes) = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if bytes > 0 {
                    results[id] = bytes
                }
                if let next = iterator.next() {
                    group.addTask { @MainActor in
                        let bytes = await service.estimateFileSize(for: next.asset)
                        return (next.id, bytes)
                    }
                }
            }
        }
        return results
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                toastMessage = nil
            }
        }
    }

    private func cancelAllTasks() {
        scanTask?.cancel()
        scanTask = nil
        enqueueTask?.cancel()
        enqueueTask = nil
        toastTask?.cancel()
        toastTask = nil
        isScanning = false
        isEnqueuing = false
    }
}

// MARK: - Grid Tile & Fullscreen Preview

private func issueBadgeColor(_ issue: ImageQualityIssue) -> Color {
    switch issue {
    case .blurry:
        return Color(hex: 0xFF8A50)
    case .dark:
        return DesignTokens.accentIndigo
    case .bright:
        return Color(hex: 0xFFD166)
    }
}

private func formatSharpnessScore(_ score: Double) -> String {
    guard score.isFinite else { return "--" }
    let clamped = max(0, score)
    if clamped < 10 {
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), clamped)
    }
    return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), clamped)
}

private struct BlurCandidateTile: View {
    let candidate: BlurCandidate
    let isSelected: Bool
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let onTapToggle: () -> Void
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
                    Image(systemName: "photo")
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
                onTapToggle()
            }
            .onLongPressGesture(minimumDuration: 0.35) {
                onPreview()
            }
            .overlay(alignment: .topLeading) {
                Text(candidate.issue.displayName)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(candidate.issue == .bright ? Color(hex: 0x0B0B0F) : .white)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(issueBadgeColor(candidate.issue).opacity(0.92)))
                    .padding(5)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                ZStack {
                    Circle()
                        .fill(isSelected ? DesignTokens.destructiveRed : Color.black.opacity(0.45))
                        .frame(width: 22, height: 22)
                    Circle()
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.85) : Color.white.opacity(0.55),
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
                HStack(spacing: 3) {
                    if candidate.item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9))
                            .foregroundColor(DesignTokens.favoriteRed)
                    }
                    Text(formatSharpnessScore(candidate.sharpnessScore))
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.black.opacity(0.6)))
                .padding(5)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: onPreview) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel("查看详情预览")
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? DesignTokens.destructiveRed : DesignTokens.cardBorder,
                        lineWidth: isSelected ? 2.1 : 0.75
                    )
            )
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

private struct BlurCandidatePreviewSheet: View {
    let candidate: BlurCandidate
    let isSelected: Bool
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
        candidate: BlurCandidate,
        isSelected: Bool,
        photoService: PhotoLibraryService,
        allowNetwork: Bool,
        onToggleSelection: @escaping () -> Void
    ) {
        self.candidate = candidate
        self.isSelected = isSelected
        self.photoService = photoService
        self.allowNetwork = allowNetwork
        self.onToggleSelection = onToggleSelection
        self._localSelected = State(initialValue: isSelected)
    }

    private var luminanceText: String {
        guard candidate.meanLuminance.isFinite else { return "--" }
        let percent = min(100, max(0, candidate.meanLuminance * 100))
        return String(format: "%.0f%%", locale: Locale(identifier: "en_US_POSIX"), percent)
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

                    Text(candidate.issue.displayName)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(candidate.issue == .bright ? Color(hex: 0x0B0B0F) : .white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(issueBadgeColor(candidate.issue)))
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                Spacer()

                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("清晰度 \(formatSharpnessScore(candidate.sharpnessScore))")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundColor(.white)
                            Text(
                                "亮度 \(luminanceText) · \(candidate.item.pixelWidth) × \(candidate.item.pixelHeight)"
                            )
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundColor(DesignTokens.textSecondary)
                        }
                        Spacer()
                        Text(candidate.item.relativeDateText)
                            .font(.system(size: 12))
                            .foregroundColor(DesignTokens.textTertiary)
                    }

                    Button {
                        localSelected.toggle()
                        onToggleSelection()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: localSelected ? "arrow.uturn.backward" : "trash")
                                .font(.system(size: 14, weight: .semibold))
                            Text(localSelected ? "取消待删选择" : "标记为待删")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            Capsule()
                                .fill(localSelected ? DesignTokens.surfaceElevated : DesignTokens.destructiveRed)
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
