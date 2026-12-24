import Photos
import SwiftUI
import UIKit

struct AlbumPickerSheet: View {
    let assetIDs: [String]
    let onCompleted: ((String) -> Void)?

    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var albums: [AlbumSummary] = []
    @State private var isLoading: Bool = true
    @State private var isSaving: Bool = false
    @State private var statusMessage: String? = nil
    @State private var statusIsError: Bool = false
    @State private var showCreateAlbumAlert: Bool = false
    @State private var newAlbumTitle: String = ""

    init(assetIDs: [String], onCompleted: ((String) -> Void)? = nil) {
        self.assetIDs = assetIDs
        self.onCompleted = onCompleted
    }

    private var recentAlbums: [AlbumSummary] {
        var resolved: [AlbumSummary] = []
        for id in settingsStore.recentAlbumIDs {
            if let match = albums.first(where: { $0.id == id }) {
                resolved.append(match)
            }
            if resolved.count >= 3 {
                break
            }
        }
        return resolved
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                if let statusMessage = statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: statusIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(statusIsError ? DesignTokens.destructiveRed : DesignTokens.freedLime)
                        Text(statusMessage)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(DesignTokens.textPrimary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .shiguangCard(
                        cornerRadius: 12,
                        fill: statusIsError
                            ? DesignTokens.destructiveRed.opacity(0.14)
                            : DesignTokens.freedLime.opacity(0.14),
                        borderColor: statusIsError
                            ? DesignTokens.destructiveRed.opacity(0.32)
                            : DesignTokens.freedLime.opacity(0.32)
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }

                if isLoading {
                    Spacer()
                    ProgressView()
                        .tint(.white)
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 18) {
                            createAlbumButton

                            if !recentAlbums.isEmpty {
                                recentSection
                            }

                            allAlbumsSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 32)
                    }
                }
            }

            if isSaving {
                Color.black.opacity(0.38)
                    .ignoresSafeArea()
                    .overlay {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(.white)
                            Text("正在归档…")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 20)
                        .shiguangCard(cornerRadius: 18, fill: DesignTokens.surfaceElevated, borderColor: DesignTokens.glassBorder)
                    }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .task {
            loadEditableAlbums()
        }
        .alert("新建相册", isPresented: $showCreateAlbumAlert) {
            TextField("相册名称", text: $newAlbumTitle)
            Button("取消", role: .cancel) {
                newAlbumTitle = ""
            }
            Button("创建并加入") {
                createAndAddAlbum()
            }
        } message: {
            Text(assetIDs.count <= 1 ? "新建后将当前内容加入该相册" : "新建后将所选 \(assetIDs.count) 项加入该相册")
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(assetIDs.count <= 1 ? "加入相册" : "将 \(assetIDs.count) 项加入相册")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("仅建立相册引用，不复制额外存储空间")
                    .font(.system(size: 12.5))
                    .foregroundColor(DesignTokens.textSecondary)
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
            .disabled(isSaving)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var createAlbumButton: some View {
        Button {
            guard !isSaving else { return }
            newAlbumTitle = ""
            statusMessage = nil
            showCreateAlbumAlert = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(DesignTokens.accentIndigo.opacity(0.2))
                        .frame(width: 44, height: 44)
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(DesignTokens.accentIndigo)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("新建相册")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(DesignTokens.textPrimary)
                    Text("创建新的自定义相册并立即归档")
                        .font(.system(size: 12))
                        .foregroundColor(DesignTokens.textSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(DesignTokens.textTertiary)
            }
            .padding(12)
            .shiguangCard(
                cornerRadius: 16,
                fill: Color(hex: 0x171724),
                borderColor: DesignTokens.accentIndigo.opacity(0.32)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSaving || assetIDs.isEmpty)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近使用")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recentAlbums) { album in
                        Button {
                            addToAlbum(album)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 12))
                                    .foregroundColor(DesignTokens.accentBlue)
                                Text(album.title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(DesignTokens.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .glassCapsule()
                        }
                        .buttonStyle(.plain)
                        .disabled(isSaving || assetIDs.isEmpty)
                    }
                }
            }
        }
    }

    private var allAlbumsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("可编辑相册")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            if albums.isEmpty {
                VStack(spacing: 8) {
                    Text("还没有可编辑的自定义相册")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text("点击上方「新建相册」即可开始归档")
                        .font(.system(size: 12.5))
                        .foregroundColor(DesignTokens.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .shiguangCard(cornerRadius: 18)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                        PickerAlbumRow(album: album, isDisabled: isSaving || assetIDs.isEmpty) {
                            addToAlbum(album)
                        }
                        if index < albums.count - 1 {
                            Rectangle()
                                .fill(DesignTokens.subtleDivider)
                                .frame(height: 0.75)
                                .padding(.leading, 76)
                        }
                    }
                }
                .shiguangCard(cornerRadius: 18)
            }
        }
    }

    // MARK: - Actions

    private func loadEditableAlbums() {
        albums = AlbumService.fetchUserAlbums(onlyEditable: true)
        isLoading = false
        if assetIDs.isEmpty {
            statusIsError = true
            statusMessage = "未选择可归档的照片或视频"
        }
    }

    private func addToAlbum(_ album: AlbumSummary) {
        guard !isSaving, !assetIDs.isEmpty else { return }
        isSaving = true
        statusMessage = nil

        let ids = assetIDs
        Task {
            do {
                try await AlbumService.addAssets(localIdentifiers: ids, toAlbumID: album.id)
                settingsStore.markAlbumUsed(album.id)
                isSaving = false
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
                onCompleted?(album.title)
                dismiss()
            } catch {
                isSaving = false
                statusIsError = true
                statusMessage = "加入相册「\(album.title)」失败，请重试"
                HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            }
        }
    }

    private func createAndAddAlbum() {
        let trimmed = newAlbumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        newAlbumTitle = ""
        guard !trimmed.isEmpty else {
            statusIsError = true
            statusMessage = "请输入有效的相册名称"
            HapticService.notification(.warning, enabled: settingsStore.hapticsEnabled)
            return
        }
        guard !isSaving, !assetIDs.isEmpty else { return }

        isSaving = true
        statusMessage = nil
        let ids = assetIDs
        Task {
            do {
                let created = try await AlbumService.createAlbum(title: trimmed, addingAssetIDs: ids)
                settingsStore.markAlbumUsed(created.id)
                isSaving = false
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
                onCompleted?(created.title)
                dismiss()
            } catch {
                isSaving = false
                statusIsError = true
                statusMessage = "新建相册失败，请检查相册权限后重试"
                HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            }
        }
    }
}

private struct PickerAlbumRow: View {
    let album: AlbumSummary
    let isDisabled: Bool
    let onTap: () -> Void

    @State private var coverImage: UIImage? = nil

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(DesignTokens.surfaceElevated)
                    .frame(width: 48, height: 48)
                    .overlay {
                        if let coverImage = coverImage {
                            Image(uiImage: coverImage)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 17))
                                .foregroundColor(DesignTokens.textTertiary)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(album.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                        .lineLimit(1)
                    Text("\(album.count) 项")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textSecondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "plus.circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(DesignTokens.accentBlue)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .task(id: album.id) {
            let image = await AlbumService.fetchAlbumCover(
                collection: album.collection,
                targetSize: CGSize(width: 120, height: 120)
            )
            if !Task.isCancelled {
                coverImage = image
            }
        }
    }
}
