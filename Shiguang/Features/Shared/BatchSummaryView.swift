import SwiftUI
import UIKit

struct BatchSummaryView: View {
    let title: String
    let onConfirmSuccess: () -> Void
    let onDismiss: () -> Void

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var settingsStore: SettingsStore

    @Environment(\.openURL) private var openURL

    @State private var items: [MediaItem] = []
    @State private var isLoading: Bool = true
    @State private var isDeleting: Bool = false
    @State private var statusMessage: String? = nil
    @State private var statusIsError: Bool = false
    @State private var showClearAlert: Bool = false
    @State private var showPostDeletePrompt: Bool = false
    @State private var dontAskAgain: Bool = false
    @State private var lastDeletedCount: Int = 0
    @State private var sizeEstimationTask: Task<Void, Never>? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    init(
        title: String,
        onConfirmSuccess: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.title = title
        self.onConfirmSuccess = onConfirmSuccess
        self.onDismiss = onDismiss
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
                        Text("正在加载待删清单...")
                            .font(.system(size: 13.5))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                    Spacer()
                } else if trashStore.count == 0 || items.isEmpty {
                    emptyStateView
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            summaryHeaderCard

                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(items) { item in
                                    TrashThumbnailCell(
                                        item: item,
                                        photoService: photoService,
                                        isDisabled: isDeleting
                                    ) {
                                        rescue(item: item)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 152)
                    }
                }
            }

            if !isLoading && trashStore.count > 0 && !items.isEmpty {
                stickyActionBar
            }

            if showPostDeletePrompt {
                postDeletePromptOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(20)
            }
        }
        .interactiveDismissDisabled(isDeleting || showPostDeletePrompt)
        .task {
            await loadPendingItems(showSpinner: true)
        }
        .onChange(of: photoService.libraryRevision) { _ in
            guard !isDeleting else { return }
            Task {
                await loadPendingItems(showSpinner: false)
            }
        }
        .onDisappear {
            sizeEstimationTask?.cancel()
            sizeEstimationTask = nil
        }
        .alert("全部保留？", isPresented: $showClearAlert) {
            Button("取消", role: .cancel) {}
            Button("全部保留", role: .destructive) {
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    trashStore.clear()
                    items.removeAll()
                }
            }
        } message: {
            Text("将清空当前待删列表中的 \(trashStore.count) 项，所有照片与视频都会保留在相册中。")
        }
    }

    private var postDeletePromptOverlay: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(DesignTokens.freedLime.opacity(0.16))
                        .frame(width: 54, height: 54)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundColor(DesignTokens.freedLime)
                }

                VStack(spacing: 6) {
                    Text("已移至「最近删除」")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("是否前往系统相册清空「最近删除」以释放空间？")
                        .font(.system(size: 13.5))
                        .foregroundColor(DesignTokens.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    dontAskAgain.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: dontAskAgain ? "checkmark.square.fill" : "square")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundColor(dontAskAgain ? DesignTokens.accentIndigo : DesignTokens.textSecondary)
                        Text("勾选之后无需确认")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(DesignTokens.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 10) {
                    Button {
                        if dontAskAgain {
                            settingsStore.suppressPostDeletePhotosPrompt = true
                        }
                        showPostDeletePrompt = false
                        onConfirmSuccess()
                    } label: {
                        Text("留在拾光")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(DesignTokens.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Capsule().fill(DesignTokens.surfaceElevated))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        if dontAskAgain {
                            settingsStore.suppressPostDeletePhotosPrompt = true
                        }
                        if let url = URL(string: "photos-redirect://") {
                            openURL(url)
                        }
                        showPostDeletePrompt = false
                        onConfirmSuccess()
                    } label: {
                        Text("返回相册")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Capsule().fill(DesignTokens.accentIndigo))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
            .frame(maxWidth: 330)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color(hex: 0x15151E).opacity(0.88))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(DesignTokens.glassBorder, lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.5), radius: 28, x: 0, y: 12)
            .padding(.horizontal, 24)
        }
    }

    private var headerBar: some View {
        HStack {
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isDeleting ? Color.white.opacity(0.4) : .white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .disabled(isDeleting)
            .accessibilityLabel("关闭")

            Spacer()

            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(DesignTokens.textPrimary)

            Spacer()

            if trashStore.count > 0 {
                Text("\(trashStore.count) 项")
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .glassCapsule()
            } else {
                Color.clear
                    .frame(width: 36, height: 36)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var summaryHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("待确认删除")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(trashStore.count)")
                            .font(.system(size: 28, weight: .bold))
                            .monospacedDigit()
                            .foregroundColor(.white)
                        Text("项内容")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("预计释放空间")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text(Formatters.formatBytes(trashStore.totalEstimatedBytes))
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.freedLime)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(DesignTokens.accentIndigo)
                Text("点击任意缩略图即可挽回，确认后将移至系统「最近删除」")
                    .font(.system(size: 12))
                    .foregroundColor(DesignTokens.textSecondary)
            }
        }
        .padding(16)
        .shiguangCard(
            cornerRadius: 18,
            fill: Color(hex: 0x161620),
            borderColor: DesignTokens.destructiveRed.opacity(0.22)
        )
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Spacer()

            ZStack {
                Circle()
                    .fill(DesignTokens.freedLime.opacity(0.14))
                    .frame(width: 78, height: 78)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundColor(DesignTokens.freedLime)
            }

            VStack(spacing: 6) {
                Text("待删列表是空的，继续轻松回顾吧")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textPrimary)
                    .multilineTextAlignment(.center)
                Text("所有照片和视频都已安全保留在你的相册中")
                    .font(.system(size: 13))
                    .foregroundColor(DesignTokens.textSecondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                onDismiss()
            } label: {
                Text("返回继续回顾")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 28)
                    .frame(height: 46)
                    .background(Capsule().fill(DesignTokens.accentIndigo))
            }
            .buttonStyle(.plain)
            .padding(.top, 6)

            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private var stickyActionBar: some View {
        VStack(spacing: 10) {
            if let statusMessage = statusMessage {
                VStack(spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: statusIsError ? "exclamationmark.circle.fill" : "info.circle.fill")
                            .font(.system(size: 12.5))
                        Text(statusMessage)
                            .font(.system(size: 12.5, weight: .medium))
                            .multilineTextAlignment(.center)
                    }
                    .foregroundColor(statusIsError ? DesignTokens.destructiveRed : DesignTokens.textSecondary)

                    if lastDeletedCount > 0 {
                        Button {
                            if let url = URL(string: "photos-redirect://") {
                                openURL(url)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("前往系统相册清空以立即释放空间")
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(DesignTokens.accentBlue)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }

            Button {
                Task {
                    await confirmDelete()
                }
            } label: {
                HStack(spacing: 8) {
                    if isDeleting {
                        ProgressView()
                            .tint(.white)
                        Text("正在移至最近删除...")
                            .font(.system(size: 15.5, weight: .semibold))
                    } else {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 14.5, weight: .semibold))
                        Text(deleteButtonLabel)
                            .font(.system(size: 15.5, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    Capsule()
                        .fill(DesignTokens.destructiveRed.opacity(isDeleting ? 0.72 : 1.0))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
            .disabled(isDeleting)

            Button {
                showClearAlert = true
            } label: {
                Text("全部保留（清空列表）")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
            }
            .buttonStyle(.plain)
            .disabled(isDeleting)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .background {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                Color(hex: 0x0E0E14).opacity(0.78)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(height: 0.6)
        }
    }

    private var deleteButtonLabel: String {
        let bytes = trashStore.totalEstimatedBytes
        if bytes > 0 {
            return "确认删除 \(trashStore.count) 项（约 \(Formatters.formatBytes(bytes))）"
        }
        return "确认删除 \(trashStore.count) 项"
    }

    private func loadPendingItems(showSpinner: Bool) async {
        if showSpinner && items.isEmpty {
            isLoading = true
        }
        let orderedIDs = trashStore.entries.map(\.id)
        if orderedIDs.isEmpty {
            sizeEstimationTask?.cancel()
            sizeEstimationTask = nil
            items = []
            isLoading = false
            return
        }

        let fetched = photoService.fetchMediaItems(byLocalIdentifiers: orderedIDs)
        let fetchedMap = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Preserve queue order and prune entries externally removed from Photos.
        var orderedItems: [MediaItem] = []
        var missingIDs: [String] = []
        for id in orderedIDs {
            if let item = fetchedMap[id] {
                orderedItems.append(item)
            } else {
                missingIDs.append(id)
            }
        }

        if photoService.authorizationState == .authorized && !missingIDs.isEmpty {
            trashStore.removeAll(ids: missingIDs)
        }

        items = orderedItems
        isLoading = false

        // Lazily populate missing estimated file sizes concurrently (bounded) so total freed space stays accurate.
        sizeEstimationTask?.cancel()
        let entryMap = Dictionary(trashStore.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pendingToEstimate = orderedItems.filter { item in
            guard let entry = entryMap[item.id] else { return false }
            return entry.estimatedBytes <= 0
        }
        guard !pendingToEstimate.isEmpty else { return }

        sizeEstimationTask = Task {
            await estimateSizesConcurrently(for: pendingToEstimate, maxConcurrency: 6)
        }
    }

    private func estimateSizesConcurrently(for targetItems: [MediaItem], maxConcurrency: Int) async {
        guard !targetItems.isEmpty else { return }
        let service = photoService
        let limit = max(1, maxConcurrency)
        var nextIndex = 0

        await withTaskGroup(of: (String, Int64).self) { group in
            let initialCount = min(limit, targetItems.count)
            for _ in 0..<initialCount {
                let item = targetItems[nextIndex]
                nextIndex += 1
                group.addTask {
                    let bytes = await service.estimateFileSize(for: item.asset)
                    return (item.id, bytes)
                }
            }

            while let (id, bytes) = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    return
                }
                if bytes > 0 && trashStore.contains(id) {
                    trashStore.updateEstimatedBytes(for: id, bytes: bytes)
                }
                if nextIndex < targetItems.count {
                    let item = targetItems[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        let bytes = await service.estimateFileSize(for: item.asset)
                        return (item.id, bytes)
                    }
                }
            }
        }
    }

    private func rescue(item: MediaItem) {
        guard !isDeleting else { return }
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        statusMessage = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
            trashStore.remove(id: item.id)
            items.removeAll { $0.id == item.id }
        }
    }

    private func confirmDelete() async {
        guard !isDeleting else { return }
        sizeEstimationTask?.cancel()
        sizeEstimationTask = nil

        let initialEntries = trashStore.entries
        let initialIDs = initialEntries.map(\.id)
        guard !initialIDs.isEmpty else { return }

        statusMessage = nil
        statusIsError = false
        isDeleting = true
        defer { isDeleting = false }

        // Prune IDs already deleted externally (in .authorized mode) so poisoned entries never stall deletion.
        let fetchedExisting = photoService.fetchMediaItems(byLocalIdentifiers: initialIDs)
        let existingMap = Dictionary(fetchedExisting.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if photoService.authorizationState == .authorized {
            let missingIDs = initialIDs.filter { existingMap[$0] == nil }
            if !missingIDs.isEmpty {
                trashStore.removeAll(ids: missingIDs)
                let missingSet = Set(missingIDs)
                items.removeAll { missingSet.contains($0.id) }
            }
        }

        let currentEntries = trashStore.entries
        let ids = currentEntries.map(\.id)
        guard !ids.isEmpty else {
            items = []
            return
        }

        // Ensure missing file sizes are estimated concurrently before moving assets to Recently Deleted
        // so StatsStore never permanently logs 0 B freed on rapid confirmation.
        let unestimatedItems = currentEntries.compactMap { entry -> MediaItem? in
            guard entry.estimatedBytes <= 0 else { return nil }
            return existingMap[entry.id]
        }
        if !unestimatedItems.isEmpty {
            await estimateSizesConcurrently(for: unestimatedItems, maxConcurrency: 6)
        }

        let snapshotEntries = trashStore.entries

        do {
            let result = try await photoService.deleteAssets(localIdentifiers: ids)
            let deletedSet = Set(result.deletedIDs)

            if !deletedSet.isEmpty {
                let deletedEntries = snapshotEntries.filter { deletedSet.contains($0.id) }
                statsStore.recordBatchDeleted(entries: deletedEntries)
                trashStore.removeAll(ids: result.deletedIDs)
                items.removeAll { deletedSet.contains($0.id) }
                lastDeletedCount = deletedSet.count
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)

                if result.failedCount > 0 {
                    statusIsError = true
                    statusMessage = "已移至系统「最近删除」\(result.deletedIDs.count) 项（30 天可恢复），有 \(result.failedCount) 项未能删除并已保留"
                } else if settingsStore.suppressPostDeletePhotosPrompt {
                    onConfirmSuccess()
                } else {
                    dontAskAgain = false
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showPostDeletePrompt = true
                    }
                }
            } else {
                statusIsError = result.failedCount > 0
                statusMessage = result.failedCount > 0
                    ? "删除失败，待删列表已保留"
                    : "已取消删除，待删列表已保留"
            }
        } catch {
            let nsError = error as NSError
            let isCancelled = (error is CancellationError) || nsError.code == 3072
            if isCancelled {
                statusIsError = false
                statusMessage = "已取消删除，待删列表已保留"
            } else {
                statusIsError = true
                statusMessage = "删除未能完成，待删列表已保留"
                HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            }
        }
    }
}

private struct TrashThumbnailCell: View {
    let item: MediaItem
    let photoService: PhotoLibraryService
    let isDisabled: Bool
    let onRescue: () -> Void

    @State private var thumbnail: UIImage? = nil

    var body: some View {
        Button(action: onRescue) {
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
                        colors: [Color.clear, Color.black.opacity(0.62)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 36)
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 9, weight: .bold))
                        Text("挽回")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                    )
                    .padding(6)
                }
                .overlay(alignment: .bottomLeading) {
                    Group {
                        if item.isVideo {
                            Text(item.formattedDuration)
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(Color.black.opacity(0.62)))
                        } else if item.category == .screenshots {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(4)
                                .background(Circle().fill(Color.black.opacity(0.58)))
                        } else if item.isLivePhoto {
                            Image(systemName: "livephoto")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(4)
                                .background(Circle().fill(Color.black.opacity(0.58)))
                        }
                    }
                    .padding(6)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(DesignTokens.destructiveRed.opacity(0.35), lineWidth: 0.9)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.65 : 1.0)
        .accessibilityLabel("挽回此项目")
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
