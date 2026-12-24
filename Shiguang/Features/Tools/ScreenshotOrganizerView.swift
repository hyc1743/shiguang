import Photos
import SwiftUI
import UIKit

private enum ScreenshotFilterTab: Equatable, Identifiable {
    case all
    case category(ScreenshotCategory)

    var id: String {
        switch self {
        case .all:
            return "all"
        case let .category(cat):
            return cat.rawValue
        }
    }

    var displayName: String {
        switch self {
        case .all:
            return "全部"
        case let .category(cat):
            return cat.displayName
        }
    }

    func matches(_ item: ScreenshotScanItem) -> Bool {
        switch self {
        case .all:
            return true
        case let .category(cat):
            return item.category == cat
        }
    }
}

private struct ScreenshotAlbumTarget: Identifiable {
    let id = UUID()
    let assetIDs: [String]
}

struct ScreenshotOrganizerView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var scanItems: [ScreenshotScanItem] = []
    @State private var selectedFilter: ScreenshotFilterTab = .all
    @State private var searchText: String = ""
    @State private var selectedIDs: Set<String> = []
    @State private var isScanning: Bool = false
    @State private var hasScannedOnce: Bool = false
    @State private var processedCount: Int = 0
    @State private var totalCount: Int = 0
    @State private var isEnqueuing: Bool = false
    @State private var previewItem: ScreenshotScanItem? = nil
    @State private var albumPickerTarget: ScreenshotAlbumTarget? = nil
    @State private var toastMessage: String? = nil

    @State private var scanTask: Task<Void, Never>? = nil
    @State private var enqueueTask: Task<Void, Never>? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    init() {}

    private var filterTabs: [ScreenshotFilterTab] {
        [.all] + ScreenshotCategory.allCases.map { .category($0) }
    }

    private var progressFraction: Double {
        guard totalCount > 0 else { return 0 }
        let ratio = Double(processedCount) / Double(totalCount)
        guard ratio.isFinite else { return 0 }
        return min(1, max(0, ratio))
    }

    private var filteredItems: [ScreenshotScanItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return scanItems.filter { item in
            guard selectedFilter.matches(item) else { return false }
            if query.isEmpty { return true }
            return item.recognizedText.localizedCaseInsensitiveContains(query) ||
                item.category.displayName.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        controlsCard

                        if isScanning {
                            progressCard
                        }

                        if !scanItems.isEmpty {
                            searchBar
                            categoryChipsRow

                            if filteredItems.isEmpty {
                                Text("没有匹配筛选或关键词的截图")
                                    .font(.system(size: 13.5))
                                    .foregroundColor(DesignTokens.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 36)
                            } else {
                                selectionInfoRow

                                LazyVGrid(columns: columns, spacing: 6) {
                                    ForEach(filteredItems) { scanItem in
                                        ScreenshotGridTile(
                                            scanItem: scanItem,
                                            isSelected: selectedIDs.contains(scanItem.id),
                                            photoService: photoService,
                                            allowNetwork: !settingsStore.featureFlags.dataSaverMode,
                                            onTapToggle: {
                                                toggleSelection(scanItem.id)
                                            },
                                            onPreview: {
                                                previewItem = scanItem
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
                    .padding(.bottom, selectedIDs.isEmpty ? 36 : 124)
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
        .sheet(item: $previewItem) { scanItem in
            ScreenshotPreviewSheet(
                scanItem: scanItem,
                isSelected: selectedIDs.contains(scanItem.id),
                photoService: photoService,
                allowNetwork: !settingsStore.featureFlags.dataSaverMode,
                hapticsEnabled: settingsStore.hapticsEnabled,
                onToggleSelection: {
                    toggleSelection(scanItem.id)
                },
                onCopied: {
                    showToast("已复制识别文字")
                }
            )
        }
        .sheet(item: $albumPickerTarget) { target in
            AlbumPickerSheet(assetIDs: target.assetIDs) { albumTitle in
                selectedIDs.removeAll()
                showToast("已加入「\(albumTitle)」")
            }
            .environmentObject(settingsStore)
        }
        .onDisappear {
            cancelAllTasks()
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("截图智能整理")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("本地 OCR 识别文字与二维码 · 支持关键词搜索")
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 13.5))
                    .foregroundColor(DesignTokens.accentBlue)
                Text("100% 本地 Vision OCR，索引缓存在应用沙盒且不联网")
                    .font(.system(size: 12))
                    .foregroundColor(DesignTokens.textSecondary)
                Spacer(minLength: 0)
            }

            Button {
                if isScanning {
                    stopScan()
                } else {
                    startScan()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isScanning ? "stop.fill" : "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                    Text(isScanning ? "停止扫描" : (hasScannedOnce ? "重新扫描截图" : "开始智能扫描"))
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

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已识别 \(processedCount) / \(totalCount) 张 · 本地 OCR")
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

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(DesignTokens.textTertiary)

            TextField("搜索文字，如：验证码、快递、订单…", text: $searchText)
                .font(.system(size: 14))
                .foregroundColor(DesignTokens.textPrimary)
                .tint(DesignTokens.accentIndigo)
                .autocorrectionDisabled(true)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(DesignTokens.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除关键词")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .shiguangCard(cornerRadius: 12, fill: DesignTokens.surfaceElevated, borderColor: DesignTokens.cardBorder)
    }

    private var categoryChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filterTabs) { tab in
                    let count = scanItems.filter { tab.matches($0) }.count
                    let isSelected = selectedFilter == tab
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        selectedFilter = tab
                    } label: {
                        HStack(spacing: 4) {
                            Text(tab.displayName)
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

    private var selectionInfoRow: some View {
        HStack {
            Text("共 \(filteredItems.count) 张（默认不勾选）")
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textSecondary)
            Spacer()
            if !filteredItems.isEmpty {
                let allVisibleSelected = filteredItems.allSatisfy { selectedIDs.contains($0.id) }
                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    if allVisibleSelected {
                        for item in filteredItems { selectedIDs.remove(item.id) }
                    } else {
                        for item in filteredItems { selectedIDs.insert(item.id) }
                    }
                } label: {
                    Text(allVisibleSelected ? "取消全选" : "全选当前")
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
                Image(systemName: hasScannedOnce ? "checkmark.circle" : "camera.viewfinder")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundColor(hasScannedOnce ? DesignTokens.freedLime : DesignTokens.accentBlue)
            }
            Text(
                !photoService.authorizationState.canReadAssets
                    ? "请先授予相册访问权限"
                    : (hasScannedOnce ? "未找到可整理的截图" : "点击「开始智能扫描」分类截图")
            )
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundColor(DesignTokens.textPrimary)
            Text("自动归类二维码、收据账单、聊天记录与文档网页")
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
        HStack(spacing: 10) {
            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                albumPickerTarget = ScreenshotAlbumTarget(assetIDs: Array(selectedIDs))
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("加入相册 (\(selectedIDs.count))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Capsule().fill(DesignTokens.accentIndigo))
            }
            .buttonStyle(.plain)
            .disabled(isEnqueuing)

            Button {
                enqueueSelectedItems()
            } label: {
                HStack(spacing: 6) {
                    if isEnqueuing {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    Text(isEnqueuing ? "估算中…" : "加入待删 (\(selectedIDs.count))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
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
        scanItems = []
        selectedIDs.removeAll()
        selectedFilter = .all
        processedCount = 0
        totalCount = 0
        hasScannedOnce = false
        isScanning = true

        let service = photoService
        let excludedAlbums = settingsStore.excludedAlbumIDs
        let excludeAlbumOrganized = settingsStore.featureFlags.excludeAlbumOrganized
        let excludeFavorites = settingsStore.featureFlags.excludeFavorites
        let queuedTrashIDs = trashStore.idSet

        scanTask = Task {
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
                isScanning = false
                return
            }

            let rawAssets = service.fetchAssets(in: .screenshots)
            let filtered = rawAssets
                .map { MediaItem(asset: $0, category: .screenshots) }
                .filter { item in
                    if queuedTrashIDs.contains(item.id) { return false }
                    if excludedAlbumAssets.contains(item.id) { return false }
                    if excludeFavorites && item.isFavorite { return false }
                    return true
                }

            totalCount = filtered.count
            processedCount = 0

            if filtered.isEmpty {
                isScanning = false
                hasScannedOnce = true
                return
            }

            let scanned = await ScreenshotClassifierService.scanScreenshots(
                items: filtered,
                photoService: service
            ) { done, total in
                processedCount = done
                totalCount = total
            }

            guard !Task.isCancelled else {
                isScanning = false
                return
            }

            scanItems = scanned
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
        let targets = scanItems.filter { selectedIDs.contains($0.id) }.map(\.item)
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
                trashStore.enqueue(item: item, estimatedBytes: estimatedMap[item.id] ?? item.estimatedBytes)
                enqueuedSet.insert(item.id)
            }

            selectedIDs.subtract(enqueuedSet)
            scanItems.removeAll { enqueuedSet.contains($0.id) }
            isEnqueuing = false
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            showToast("已将 \(enqueuedSet.count) 张加入待删列表")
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
                if bytes > 0 { results[id] = bytes }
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

private struct ScreenshotGridTile: View {
    let scanItem: ScreenshotScanItem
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
                    Image(systemName: scanItem.category.sfSymbol)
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
                Text(scanItem.category.displayName)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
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
                if scanItem.hasBarcode {
                    Image(systemName: "qrcode")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(hex: 0xFFD166))
                        .padding(4.5)
                        .background(Circle().fill(Color.black.opacity(0.62)))
                        .padding(5)
                        .allowsHitTesting(false)
                }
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
                .accessibilityLabel("预览截图与识别文字")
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
            .task(id: scanItem.id) {
                let image = await photoService.requestImage(
                    for: scanItem.item.asset,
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

private struct ScreenshotPreviewSheet: View {
    let scanItem: ScreenshotScanItem
    let photoService: PhotoLibraryService
    let allowNetwork: Bool
    let hapticsEnabled: Bool
    let onToggleSelection: () -> Void
    let onCopied: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var fullImage: UIImage? = nil
    @State private var isLoading: Bool = true
    @State private var allowOneTimeNetwork: Bool = false
    @State private var loadAttempt: Int = 0
    @State private var localSelected: Bool

    init(
        scanItem: ScreenshotScanItem,
        isSelected: Bool,
        photoService: PhotoLibraryService,
        allowNetwork: Bool,
        hapticsEnabled: Bool,
        onToggleSelection: @escaping () -> Void,
        onCopied: @escaping () -> Void
    ) {
        self.scanItem = scanItem
        self.photoService = photoService
        self.allowNetwork = allowNetwork
        self.hapticsEnabled = hapticsEnabled
        self.onToggleSelection = onToggleSelection
        self.onCopied = onCopied
        self._localSelected = State(initialValue: isSelected)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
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

                    HStack(spacing: 5) {
                        Image(systemName: scanItem.category.sfSymbol)
                            .font(.system(size: 11.5))
                        Text(scanItem.category.displayName)
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .glassCapsule()
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)

                ZStack {
                    if let fullImage = fullImage {
                        Image(uiImage: fullImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isLoading {
                        ProgressView()
                            .tint(.white)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "photo")
                                .font(.system(size: 32))
                                .foregroundColor(DesignTokens.textSecondary)
                            Text("预览加载失败")
                                .font(.system(size: 14))
                                .foregroundColor(DesignTokens.textPrimary)
                            Button {
                                allowOneTimeNetwork = true
                                loadAttempt += 1
                            } label: {
                                Text("重试")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 18)
                                    .frame(height: 34)
                                    .background(Capsule().fill(DesignTokens.accentIndigo))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 10) {
                    if !scanItem.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack {
                            Text("识别文字")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(DesignTokens.textSecondary)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = scanItem.recognizedText
                                HapticService.notification(.success, enabled: hapticsEnabled)
                                onCopied()
                            } label: {
                                Label("复制文字", systemImage: "doc.on.doc")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(DesignTokens.accentBlue)
                            }
                            .buttonStyle(.plain)
                        }

                        ScrollView(.vertical, showsIndicators: true) {
                            Text(scanItem.recognizedText)
                                .font(.system(size: 12.5))
                                .foregroundColor(DesignTokens.textPrimary.opacity(0.92))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 88)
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
                    fill: DesignTokens.canvasBackground.opacity(0.94),
                    borderColor: DesignTokens.glassBorder
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
        .task(id: "\(scanItem.id)-\(loadAttempt)") {
            isLoading = true
            let loaded = await photoService.requestImage(
                for: scanItem.item.asset,
                targetSize: CGSize(width: 1400, height: 1400),
                contentMode: .aspectFit,
                allowNetwork: allowNetwork || allowOneTimeNetwork
            )
            if !Task.isCancelled {
                fullImage = loaded
                isLoading = false
            }
        }
    }
}
