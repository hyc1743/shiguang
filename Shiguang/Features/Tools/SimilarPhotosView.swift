import Photos
import SwiftUI
import UIKit

private enum ToolScanRange: String, CaseIterable, Identifiable {
    case recent300
    case recent1000
    case all
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .recent300:
            return "最近 300 张"
        case .recent1000:
            return "最近 1000 张"
        case .all:
            return "全图库"
        case .custom:
            return "按月份"
        }
    }

    var limit: Int? {
        switch self {
        case .recent300:
            return 300
        case .recent1000:
            return 1000
        case .all, .custom:
            return nil
        }
    }
}

private struct SimilarPreviewContext: Identifiable {
    let id: String
    let group: SimilarityGroup
    let initialItemID: String
}

struct SimilarPhotosView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @Environment(\.dismiss) private var dismiss

    @State private var scanRange: ToolScanRange = .recent300
    @State private var customScope: ReviewScope = .all
    @State private var dummyPhotoSort: PhotoSortMode = .newest
    @State private var dummyVideoFilter: VideoFilterMode = .all
    @State private var dummyVideoSort: VideoSortMode = .newest
    @State private var showScopeSheet: Bool = false

    @State private var threshold: SimilarityThreshold = .balanced
    @State private var isScanning: Bool = false
    @State private var hasScannedOnce: Bool = false
    @State private var processedCount: Int = 0
    @State private var totalCount: Int = 0
    @State private var groups: [SimilarityGroup] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isEnqueuing: Bool = false
    @State private var toastMessage: String? = nil
    @State private var previewContext: SimilarPreviewContext? = nil

    @State private var scanTask: Task<Void, Never>? = nil
    @State private var enqueueTask: Task<Void, Never>? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    init() {}

    private var progressFraction: Double {
        guard totalCount > 0 else { return 0 }
        let ratio = Double(processedCount) / Double(totalCount)
        guard ratio.isFinite else { return 0 }
        return min(1, max(0, ratio))
    }

    private var allItemsByID: [String: MediaItem] {
        var map: [String: MediaItem] = [:]
        for group in groups {
            for item in group.items {
                map[item.id] = item
            }
        }
        return map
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

                        reassuranceBanner

                        if isScanning {
                            progressCard
                        }

                        if !groups.isEmpty {
                            resultsHeader
                            LazyVStack(spacing: 14) {
                                ForEach(groups) { group in
                                    SimilarityGroupCard(
                                        group: group,
                                        selectedIDs: selectedIDs,
                                        photoService: photoService,
                                        allowNetwork: !settingsStore.featureFlags.dataSaverMode,
                                        onToggleSelect: { id in
                                            toggleSelection(id)
                                        },
                                        onKeepBestSelectRest: {
                                            toggleKeepBestSelectRest(for: group)
                                        },
                                        onKeepWholeGroup: {
                                            keepWholeGroup(group)
                                        },
                                        onPreview: { itemID in
                                            previewContext = SimilarPreviewContext(
                                                id: "\(group.id)-\(itemID)",
                                                group: group,
                                                initialItemID: itemID
                                            )
                                        }
                                    )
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
        .sheet(isPresented: $showScopeSheet) {
            ScopeFilterSheet(
                isVideo: false,
                scope: $customScope,
                photoSortMode: $dummyPhotoSort,
                videoFilterMode: $dummyVideoFilter,
                videoSortMode: $dummyVideoSort
            ) {
                if customScope.isAll {
                    scanRange = .recent300
                } else {
                    scanRange = .custom
                }
            }
            .environmentObject(settingsStore)
            .environmentObject(photoService)
            .environmentObject(seenStore)
        }
        .sheet(item: $previewContext) { context in
            SimilarComparisonPreviewSheet(
                group: context.group,
                initialItemID: context.initialItemID,
                selectedIDs: $selectedIDs,
                photoService: photoService,
                allowNetwork: !settingsStore.featureFlags.dataSaverMode,
                hapticsEnabled: settingsStore.hapticsEnabled
            )
        }
        .onDisappear {
            cancelAllTasks()
        }
    }

    // MARK: - Header & Controls

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("相似照片 / 连拍对比")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("本地 Vision 特征比对 · 不消耗云端流量")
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

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ToolScanRange.allCases) { range in
                            let isSelected = scanRange == range
                            let label: String = {
                                if range == .custom && !customScope.isAll {
                                    return customScope.displayName
                                }
                                return range.displayName
                            }()
                            Button {
                                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                                if range == .custom {
                                    showScopeSheet = true
                                } else {
                                    scanRange = range
                                }
                            } label: {
                                Text(label)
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
                            .disabled(isScanning)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("相似度灵敏度")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)

                HStack(spacing: 8) {
                    ForEach(SimilarityThreshold.allCases) { option in
                        let isSelected = threshold == option
                        Button {
                            guard !isSelected else { return }
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            threshold = option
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
                    Image(systemName: isScanning ? "stop.fill" : "sparkles.rectangle.stack")
                        .font(.system(size: 14, weight: .semibold))
                    Text(isScanning ? "停止扫描" : "开始本地扫描")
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

    private var reassuranceBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12.5))
                .foregroundColor(Color(hex: 0xFFD166))
            Text("仅推荐最佳保留项，绝不默认勾选或自动删除任何照片")
                .font(.system(size: 12))
                .foregroundColor(DesignTokens.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .shiguangCard(
            cornerRadius: 12,
            fill: Color(hex: 0x1A1822),
            borderColor: Color(hex: 0xFFD166).opacity(0.25)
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

    private var resultsHeader: some View {
        HStack {
            Text("发现 \(groups.count) 组相似 / 连拍")
                .font(.system(size: 14.5, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textPrimary)
            Spacer()
            if !selectedIDs.isEmpty {
                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    selectedIDs.removeAll()
                } label: {
                    Text("清空选择")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(DesignTokens.accentBlue)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 2)
    }

    private var emptyOrIdleView: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(DesignTokens.surfaceElevated)
                    .frame(width: 68, height: 68)
                Image(systemName: hasScannedOnce ? "checkmark.circle" : "square.on.square")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundColor(hasScannedOnce ? DesignTokens.freedLime : DesignTokens.accentIndigo)
            }

            Text(
                !photoService.authorizationState.canReadAssets
                    ? "请先授予相册访问权限"
                    : (hasScannedOnce ? "未发现明显的相似照片或连拍组" : "点击「开始本地扫描」查找相似与连拍")
            )
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundColor(DesignTokens.textPrimary)
            .multilineTextAlignment(.center)

            Text(
                hasScannedOnce
                    ? "你也可以调宽灵敏度或扩大扫描范围后再试"
                    : "全程在本机 Vision 引擎完成，不会上传任何照片"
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
                Text("清空")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)
                    .padding(.horizontal, 20)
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
        groups = []
        selectedIDs.removeAll()
        processedCount = 0
        totalCount = 0
        hasScannedOnce = false
        isScanning = true

        let selectedRange = scanRange
        let activeScope: ReviewScope = (selectedRange == .custom) ? customScope : .all
        let activeThreshold = threshold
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
                inScope: activeScope,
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

            if filtered.count < 2 {
                isScanning = false
                hasScannedOnce = true
                return
            }

            let foundGroups = await AnalysisService.scanSimilarPhotos(
                items: filtered,
                threshold: activeThreshold,
                photoService: service
            ) { done, total in
                processedCount = done
                totalCount = total
            }

            guard !Task.isCancelled else {
                isScanning = false
                return
            }

            groups = foundGroups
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

    private func toggleKeepBestSelectRest(for group: SimilarityGroup) {
        let nonBestIDs = group.items.map(\.id).filter { $0 != group.bestPickID }
        guard !nonBestIDs.isEmpty else { return }
        HapticService.selection(enabled: settingsStore.hapticsEnabled)

        let allNonBestSelected = nonBestIDs.allSatisfy { selectedIDs.contains($0) }
        if allNonBestSelected {
            for id in nonBestIDs {
                selectedIDs.remove(id)
            }
        } else {
            selectedIDs.remove(group.bestPickID)
            for id in nonBestIDs {
                selectedIDs.insert(id)
            }
        }
    }

    private func keepWholeGroup(_ group: SimilarityGroup) {
        let ids = group.items.map(\.id)
        seenStore.markSeen(ids)
        selectedIDs.subtract(ids)
        HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
        withAnimation(.easeInOut(duration: 0.25)) {
            groups.removeAll { $0.id == group.id }
        }
        showToast("已整组保留")
    }

    private func enqueueSelectedItems() {
        guard !isEnqueuing, !selectedIDs.isEmpty else { return }
        let lookup = allItemsByID
        let targets = selectedIDs.compactMap { lookup[$0] }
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
            groups = groups.compactMap { group in
                let remaining = group.items.filter { !enqueuedSet.contains($0.id) }
                guard remaining.count >= 2 else { return nil }
                let updatedBest = remaining.contains(where: { $0.id == group.bestPickID })
                    ? group.bestPickID
                    : (remaining.first?.id ?? group.bestPickID)
                return SimilarityGroup(
                    id: group.id,
                    reason: group.reason,
                    items: remaining,
                    bestPickID: updatedBest,
                    sharpnessScores: group.sharpnessScores
                )
            }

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

// MARK: - Group Card & Tile

private struct SimilarityGroupCard: View {
    let group: SimilarityGroup
    let selectedIDs: Set<String>
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let onToggleSelect: (String) -> Void
    let onKeepBestSelectRest: () -> Void
    let onKeepWholeGroup: () -> Void
    let onPreview: (String) -> Void

    private var allNonBestSelected: Bool {
        let nonBest = group.items.map(\.id).filter { $0 != group.bestPickID }
        return !nonBest.isEmpty && nonBest.allSatisfy { selectedIDs.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(group.reason)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(group.reason == "连拍" ? Color(hex: 0x0B0B0F) : .white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(group.reason == "连拍" ? Color(hex: 0xFFD166) : DesignTokens.accentIndigo)
                    )

                Text("\(group.items.count) 张")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textSecondary)

                Spacer(minLength: 4)

                Button(action: onKeepWholeGroup) {
                    Text("整组保留")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(DesignTokens.freedLime)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(DesignTokens.freedLime.opacity(0.14)))
                        .overlay(
                            Capsule()
                                .strokeBorder(DesignTokens.freedLime.opacity(0.3), lineWidth: 0.7)
                        )
                }
                .buttonStyle(.plain)

                Button(action: onKeepBestSelectRest) {
                    Text(allNonBestSelected ? "取消本组选择" : "保留最佳，其余待删")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(
                            allNonBestSelected ? DesignTokens.textSecondary : Color(hex: 0xFFD166)
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(
                                    allNonBestSelected
                                        ? DesignTokens.surfaceElevated
                                        : Color(hex: 0xFFD166).opacity(0.14)
                                )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    allNonBestSelected
                                        ? DesignTokens.cardBorder
                                        : Color(hex: 0xFFD166).opacity(0.32),
                                    lineWidth: 0.7
                                )
                        )
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(group.items) { item in
                        SimilarityThumbnailCard(
                            item: item,
                            isBestPick: item.id == group.bestPickID,
                            isSelected: selectedIDs.contains(item.id),
                            sharpnessScore: group.sharpnessScores[item.id],
                            photoService: photoService,
                            allowNetwork: allowNetwork,
                            onTapToggle: {
                                onToggleSelect(item.id)
                            },
                            onTapPreview: {
                                onPreview(item.id)
                            }
                        )
                    }
                }
            }
        }
        .padding(14)
        .shiguangCard(cornerRadius: 18)
    }
}

private struct SimilarityThumbnailCard: View {
    let item: MediaItem
    let isBestPick: Bool
    let isSelected: Bool
    let sharpnessScore: Double?
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let onTapToggle: () -> Void
    let onTapPreview: () -> Void

    @State private var thumbnail: UIImage? = nil

    private var formattedSharpness: String? {
        guard let score = sharpnessScore, score.isFinite else { return nil }
        let clamped = max(0, score)
        if clamped < 10 {
            return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), clamped)
        }
        return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), clamped)
    }

    var body: some View {
        ZStack {
            Color(hex: 0x1A1A24)
                .frame(width: 146, height: 182)
                .overlay {
                    if let thumbnail = thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 22))
                            .foregroundColor(Color.white.opacity(0.26))
                    }
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.68)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 52)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onTapToggle()
                }
                .onLongPressGesture(minimumDuration: 0.35) {
                    onTapPreview()
                }

            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    if isBestPick {
                        HStack(spacing: 3) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text("最佳推荐")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(Color(hex: 0x0B0B0F))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: 0xFFE082), Color(hex: 0xFFD166)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        )
                    } else if item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(DesignTokens.favoriteRed)
                            .padding(5)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }

                    Spacer()

                    ZStack {
                        Circle()
                            .fill(isSelected ? DesignTokens.destructiveRed : Color.black.opacity(0.45))
                            .frame(width: 24, height: 24)
                        Circle()
                            .strokeBorder(
                                isSelected ? Color.white.opacity(0.85) : Color.white.opacity(0.55),
                                lineWidth: 1.4
                            )
                            .frame(width: 24, height: 24)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .allowsHitTesting(false)
                }

                Spacer()

                HStack(alignment: .bottom) {
                    if let formattedSharpness = formattedSharpness {
                        HStack(spacing: 3) {
                            Image(systemName: "scope")
                                .font(.system(size: 9, weight: .semibold))
                            Text(formattedSharpness)
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .allowsHitTesting(false)
                    }

                    Spacer()

                    Button(action: onTapPreview) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.black.opacity(0.58)))
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看大图对比")
                }
            }
            .padding(8)
        }
        .frame(width: 146, height: 182)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? DesignTokens.destructiveRed
                        : (isBestPick ? Color(hex: 0xFFD166).opacity(0.85) : DesignTokens.cardBorder),
                    lineWidth: isSelected ? 2.2 : (isBestPick ? 1.5 : 0.8)
                )
        )
        .task(id: item.id) {
            let image = await photoService.requestImage(
                for: item.asset,
                targetSize: CGSize(width: 320, height: 320),
                contentMode: .aspectFill,
                allowNetwork: allowNetwork
            )
            if !Task.isCancelled {
                thumbnail = image
            }
        }
    }
}

// MARK: - Fullscreen Comparison Preview

private struct SimilarComparisonPreviewSheet: View {
    let group: SimilarityGroup
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let hapticsEnabled: Bool
    @Binding var selectedIDs: Set<String>

    @Environment(\.dismiss) private var dismiss
    @State private var currentID: String

    init(
        group: SimilarityGroup,
        initialItemID: String,
        selectedIDs: Binding<Set<String>>,
        photoService: PhotoLibraryService,
        allowNetwork: Bool,
        hapticsEnabled: Bool
    ) {
        self.group = group
        self._selectedIDs = selectedIDs
        self.photoService = photoService
        self.allowNetwork = allowNetwork
        self.hapticsEnabled = hapticsEnabled
        self._currentID = State(initialValue: initialItemID)
    }

    private var currentItem: MediaItem? {
        group.items.first(where: { $0.id == currentID }) ?? group.items.first
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentID) {
                ForEach(group.items) { item in
                    PreviewZoomImageCell(
                        item: item,
                        photoService: photoService,
                        allowNetwork: allowNetwork
                    )
                    .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))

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

                    if let currentItem = currentItem, currentItem.id == group.bestPickID {
                        HStack(spacing: 4) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 11))
                            Text("最佳推荐")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundColor(Color(hex: 0x0B0B0F))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(Color(hex: 0xFFD166)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                Spacer()

                if let currentItem = currentItem {
                    let isSelected = selectedIDs.contains(currentItem.id)
                    VStack(spacing: 12) {
                        HStack(spacing: 10) {
                            Text("\(currentItem.pixelWidth) × \(currentItem.pixelHeight)")
                                .font(.system(size: 12.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundColor(DesignTokens.textSecondary)

                            if let score = group.sharpnessScores[currentItem.id], score.isFinite {
                                Text("清晰度 \(score < 10 ? String(format: "%.1f", max(0, score)) : String(format: "%.0f", max(0, score)))")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundColor(Color(hex: 0xFFD166))
                            }

                            Spacer()

                            Text(currentItem.relativeDateText)
                                .font(.system(size: 12))
                                .foregroundColor(DesignTokens.textTertiary)
                        }

                        Button {
                            HapticService.selection(enabled: hapticsEnabled)
                            if isSelected {
                                selectedIDs.remove(currentItem.id)
                            } else {
                                selectedIDs.insert(currentItem.id)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "arrow.uturn.backward" : "trash")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(isSelected ? "取消待删选择" : "标记为待删")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                Capsule()
                                    .fill(isSelected ? DesignTokens.surfaceElevated : DesignTokens.destructiveRed)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .shiguangCard(
                        cornerRadius: 20,
                        fill: DesignTokens.canvasBackground.opacity(0.88),
                        borderColor: DesignTokens.glassBorder
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
        }
    }
}

private struct PreviewZoomImageCell: View {
    let item: MediaItem
    let photoService: PhotoLibraryService
    let allowNetwork: Bool

    @State private var image: UIImage? = nil
    @State private var isLoading: Bool = true
    @State private var allowOneTimeNetwork: Bool = false
    @State private var loadAttempt: Int = 0

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isLoading {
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
        }
        .task(id: "\(item.id)-\(loadAttempt)") {
            isLoading = true
            let loaded = await photoService.requestImage(
                for: item.asset,
                targetSize: CGSize(width: 1400, height: 1400),
                contentMode: .aspectFit,
                allowNetwork: allowNetwork || allowOneTimeNetwork
            )
            if !Task.isCancelled {
                image = loaded
                isLoading = false
            }
        }
    }
}
