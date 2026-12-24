import AVFoundation
import AVKit
import SwiftUI
import UIKit

struct SameDayView: View {
    let date: Date?
    let isOnThisDayMode: Bool

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var items: [MediaItem] = []
    @State private var yearSections: [YearSection] = []
    @State private var isLoading: Bool = true
    @State private var viewerSelectionID: String? = nil
    @State private var showViewer: Bool = false
    @State private var detailItem: MediaItem? = nil
    @State private var sharePayload: SharePayload? = nil
    @State private var preparingShareID: String? = nil
    @State private var favoriteInFlightIDs: Set<String> = []
    @State private var burstTriggerID: UUID? = nil

    // Multi-select batch mode
    @State private var isSelectionMode: Bool = false
    @State private var selectedIDs: Set<String> = []
    @State private var showBatchAlbumPicker: Bool = false
    @State private var isBatchFavoriting: Bool = false
    @State private var toastMessage: String? = nil
    @State private var toastIsError: Bool = false
    @State private var toastTask: Task<Void, Never>? = nil

    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
    }

    private struct YearSection: Identifiable {
        let year: Int
        let items: [MediaItem]
        var id: Int { year }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    init(date: Date) {
        self.date = date
        self.isOnThisDayMode = false
    }

    init(isOnThisDayMode: Bool) {
        self.date = isOnThisDayMode ? nil : Date()
        self.isOnThisDayMode = isOnThisDayMode
    }

    private var headerTitle: String {
        if isOnThisDayMode {
            return "那年今日"
        }
        return Formatters.formatDayHeader(date ?? Date())
    }

    private var headerSubtitle: String {
        if isSelectionMode {
            return selectedIDs.isEmpty ? "请选择照片或视频" : "已选 \(selectedIDs.count) 项"
        }
        if isOnThisDayMode {
            if items.isEmpty {
                return "暂无往年同日回忆"
            }
            return "\(items.count) 项往年回忆 · 跨越 \(yearSections.count) 年"
        }
        return "\(items.count) 张回忆"
    }

    private var allSelected: Bool {
        !items.isEmpty && selectedIDs.count == items.count
    }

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
                        if isOnThisDayMode {
                            LazyVStack(alignment: .leading, spacing: 18) {
                                ForEach(yearSections) { section in
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text("\(section.year)年")
                                                .font(.system(size: 18, weight: .bold))
                                                .monospacedDigit()
                                                .foregroundColor(DesignTokens.textPrimary)
                                            Text("\(section.items.count) 项")
                                                .font(.system(size: 12.5, weight: .medium))
                                                .monospacedDigit()
                                                .foregroundColor(DesignTokens.textSecondary)
                                        }
                                        .padding(.horizontal, 4)

                                        LazyVGrid(columns: columns, spacing: 4) {
                                            ForEach(section.items) { item in
                                                gridCell(for: item)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                            .padding(.bottom, isSelectionMode ? 110 : 32)
                        } else {
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(items) { item in
                                    gridCell(for: item)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                            .padding(.bottom, isSelectionMode ? 110 : 32)
                        }
                    }
                }
            }

            if isSelectionMode && !showViewer && !items.isEmpty {
                batchActionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if showViewer, let activeID = viewerSelectionID {
                quickViewerOverlay(initialID: activeID)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
            }

            if let toastMessage = toastMessage {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: toastIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(toastIsError ? DesignTokens.destructiveRed : DesignTokens.freedLime)
                        Text(toastMessage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassCapsule()
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                    .padding(.horizontal, 20)
                    .padding(.top, 66)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(20)
            }
        }
        .task(id: photoService.libraryRevision) {
            await loadItems()
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
        .sheet(item: $detailItem) { item in
            PhotoDetailSheet(item: item) { _ in
                detailItem = nil
            }
            .environmentObject(photoService)
            .environmentObject(statsStore)
            .environmentObject(trashStore)
            .environmentObject(settingsStore)
            .environmentObject(flightPackService)
            .environmentObject(bookmarkStore)
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
        }
        .sheet(isPresented: $showBatchAlbumPicker) {
            AlbumPickerSheet(assetIDs: Array(selectedIDs)) { albumTitle in
                let count = selectedIDs.count
                exitSelectionMode()
                showToast("已将 \(count) 项加入「\(albumTitle)」", isError: false)
            }
            .environmentObject(settingsStore)
            .environmentObject(photoService)
        }
    }

    private func gridCell(for item: MediaItem) -> some View {
        SameDayGridCell(
            item: item,
            isQueuedForTrash: trashStore.contains(item.id),
            isSelectionMode: isSelectionMode,
            isSelected: selectedIDs.contains(item.id),
            photoService: photoService
        ) {
            if isSelectionMode {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                if selectedIDs.contains(item.id) {
                    selectedIDs.remove(item.id)
                } else {
                    selectedIDs.insert(item.id)
                }
            } else {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                viewerSelectionID = item.id
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    showViewer = true
                }
            }
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(headerTitle)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(headerSubtitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !items.isEmpty {
                if isSelectionMode {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        if allSelected {
                            selectedIDs.removeAll()
                        } else {
                            selectedIDs = Set(items.map(\.id))
                        }
                    } label: {
                        Text(allSelected ? "取消全选" : "全选")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .glassCapsule()
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        if isSelectionMode {
                            selectedIDs.removeAll()
                        }
                        isSelectionMode.toggle()
                    }
                } label: {
                    Text(isSelectionMode ? "完成" : "选择")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelectionMode ? DesignTokens.accentIndigo : .white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .glassCapsule()
                }
                .buttonStyle(.plain)
            }

            if !isSelectionMode {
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
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var batchActionBar: some View {
        let hasSelection = !selectedIDs.isEmpty
        let count = selectedIDs.count

        return HStack(spacing: 10) {
            batchButton(
                icon: "trash.fill",
                label: hasSelection ? "待删 (\(count))" : "待删",
                tint: DesignTokens.destructiveRed,
                enabled: hasSelection && !isBatchFavoriting
            ) {
                batchQueueTrash()
            }

            batchButton(
                icon: "folder.badge.plus",
                label: hasSelection ? "相册 (\(count))" : "相册",
                tint: DesignTokens.accentBlue,
                enabled: hasSelection && !isBatchFavoriting
            ) {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                showBatchAlbumPicker = true
            }

            batchButton(
                icon: "heart.fill",
                label: hasSelection ? "收藏 (\(count))" : "收藏",
                tint: DesignTokens.favoriteRed,
                enabled: hasSelection && !isBatchFavoriting,
                isLoading: isBatchFavoriting
            ) {
                Task {
                    await batchFavorite()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassCapsule()
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .padding(.horizontal, 14)
        .padding(.bottom, 16)
    }

    private func batchButton(
        icon: String,
        label: String,
        tint: Color,
        enabled: Bool,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isLoading {
                    ProgressView()
                        .scaleEffect(0.75)
                        .tint(.white)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(enabled ? tint : DesignTokens.textTertiary)
                }
                Text(label)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(enabled ? .white : DesignTokens.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: isOnThisDayMode ? "clock.arrow.circlepath" : "calendar")
                .font(.system(size: 34, weight: .medium))
                .foregroundColor(DesignTokens.textTertiary)
            Text(isOnThisDayMode ? "往年的今天暂时没有拍过照片或视频" : "这一天暂无可展示的照片或视频")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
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
                        allowNetwork: !settingsStore.featureFlags.dataSaverMode && !flightPackService.isFlightModeActive,
                        photoService: photoService,
                        flightPackService: flightPackService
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
        let fetched: [MediaItem]
        if isOnThisDayMode {
            fetched = await photoService.fetchOnThisDayHistoryAsync(referenceDate: Date())
            guard !Task.isCancelled else { return }
        } else {
            fetched = photoService.fetchAssetsOnSameDay(as: date ?? Date())
        }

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
        if isOnThisDayMode {
            let calendar = Calendar.current
            let grouped = Dictionary(grouping: sorted) { item -> Int in
                guard let d = item.creationDate else { return 0 }
                return calendar.component(.year, from: d)
            }
            yearSections = grouped.keys.sorted(by: >).map { year in
                YearSection(year: year, items: grouped[year] ?? [])
            }
        } else {
            yearSections = []
        }

        let validIDSet = Set(sorted.map(\.id))
        selectedIDs = selectedIDs.intersection(validIDSet)
        if sorted.isEmpty {
            isSelectionMode = false
        }

        isLoading = false

        if let currentID = viewerSelectionID, !validIDSet.contains(currentID) {
            viewerSelectionID = items.first?.id
            if items.isEmpty {
                showViewer = false
            }
        }
    }

    private func exitSelectionMode() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            selectedIDs.removeAll()
            isSelectionMode = false
        }
    }

    private func batchQueueTrash() {
        let targets = items.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }

        var newlyQueued: [MediaItem] = []
        for item in targets {
            let wasQueued = trashStore.contains(item.id)
            trashStore.enqueue(item: item, estimatedBytes: item.estimatedBytes > 0 ? item.estimatedBytes : nil)
            if !wasQueued {
                newlyQueued.append(item)
            }
        }
        HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)

        let count = targets.count
        exitSelectionMode()
        showToast("已加入待删列表 \(count) 项", isError: false)

        let needSizes = targets.filter { $0.estimatedBytes <= 0 }
        if !needSizes.isEmpty {
            let service = photoService
            Task {
                for item in needSizes {
                    let bytes = await service.estimateFileSize(for: item.asset)
                    if bytes > 0 && trashStore.contains(item.id) {
                        trashStore.updateEstimatedBytes(for: item.id, bytes: bytes)
                    }
                }
            }
        }
    }

    private func batchFavorite() async {
        guard !isBatchFavoriting else { return }
        let targets = items.filter { selectedIDs.contains($0.id) && !$0.isFavorite }
        guard !targets.isEmpty else {
            exitSelectionMode()
            showToast("所选项目均已收藏", isError: false)
            return
        }

        isBatchFavoriting = true
        defer { isBatchFavoriting = false }

        var succeededIDs: Set<String> = []
        for item in targets {
            do {
                try await photoService.setFavorite(true, for: item.asset)
                succeededIDs.insert(item.id)
            } catch {
                continue
            }
        }

        if !succeededIDs.isEmpty {
            items = items.map { succeededIDs.contains($0.id) ? $0.withFavorite(true) : $0 }
            if isOnThisDayMode {
                yearSections = yearSections.map { section in
                    YearSection(
                        year: section.year,
                        items: section.items.map { succeededIDs.contains($0.id) ? $0.withFavorite(true) : $0 }
                    )
                }
            }
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            exitSelectionMode()
            showToast("已收藏 \(succeededIDs.count) 项", isError: false)
        } else {
            HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            showToast("收藏失败，请检查相册权限", isError: true)
        }
    }

    private func showToast(_ message: String, isError: Bool) {
        toastTask?.cancel()
        toastIsError = isError
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            toastMessage = message
        }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                toastMessage = nil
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
            if isOnThisDayMode {
                yearSections = yearSections.map { section in
                    YearSection(
                        year: section.year,
                        items: section.items.map { $0.id == item.id ? $0.withFavorite(newValue) : $0 }
                    )
                }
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

        let shareItems = await photoService.requestShareItems(
            for: item.asset,
            privacyStrip: settingsStore.featureFlags.privacyShareEnabled
        )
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
    let isSelectionMode: Bool
    let isSelected: Bool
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
                    } else if isSelected {
                        DesignTokens.accentIndigo.opacity(0.24)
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
                .overlay(alignment: .topLeading) {
                    if isSelectionMode {
                        ZStack {
                            Circle()
                                .fill(isSelected ? DesignTokens.accentIndigo : Color.black.opacity(0.45))
                                .frame(width: 22, height: 22)
                            Circle()
                                .strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0.72), lineWidth: 1.5)
                                .frame(width: 22, height: 22)
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .padding(6)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isSelected ? DesignTokens.accentIndigo : Color.clear,
                            lineWidth: isSelected ? 2 : 0
                        )
                )
        }
        .buttonStyle(.plain)
        .task(id: item.id) {
            let image = await photoService.requestImage(
                for: item.asset,
                targetSize: CGSize(width: 280, height: 280),
                contentMode: .aspectFill,
                allowNetwork: false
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
    let allowNetwork: Bool
    let photoService: PhotoLibraryService
    let flightPackService: FlightPackService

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
            if let localImage = await flightPackService.loadLocalImage(for: item.id) {
                guard !Task.isCancelled else { return }
                fullImage = localImage
                return
            }
            let target = item.isVideo
                ? CGSize(width: 640, height: 640)
                : CGSize(width: 1440, height: 1440)
            let img = await photoService.requestImage(
                for: item.asset,
                targetSize: target,
                contentMode: .aspectFit,
                allowNetwork: allowNetwork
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
                if let localURL = flightPackService.localVideoURL(for: item.id) {
                    let avPlayer = AVPlayer(url: localURL)
                    player = avPlayer
                    avPlayer.play()
                    return
                }
                let loadID = UUID()
                activeVideoLoadID = loadID
                isLoadingVideo = true

                let playerItem = await photoService.requestPlayerItem(for: item.asset, allowNetwork: allowNetwork)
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
