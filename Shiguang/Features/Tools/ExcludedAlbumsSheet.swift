import Photos
import SwiftUI
import UIKit

struct ExcludedAlbumsSheet: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var albums: [AlbumSummary] = []
    @State private var isLoading: Bool = true
    @State private var searchText: String = ""

    init() {}

    private var filteredAlbums: [AlbumSummary] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return albums }
        return albums.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                Text("已排除相册中的照片与视频将跳过随机整理与扫除，原相册不受任何影响。")
                    .font(.system(size: 12.5))
                    .foregroundColor(DesignTokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)

                if albums.count > 8 {
                    searchBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                if isLoading {
                    Spacer()
                    ProgressView()
                        .tint(.white)
                    Spacer()
                } else if albums.isEmpty {
                    emptyView
                } else if filteredAlbums.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundColor(DesignTokens.textTertiary)
                        Text("未找到匹配的相册")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundColor(DesignTokens.textSecondary)
                        Spacer()
                    }
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(filteredAlbums.enumerated()), id: \.element.id) { index, album in
                                ExcludedAlbumRow(
                                    album: album,
                                    isExcluded: settingsStore.excludedAlbumIDs.contains(album.id)
                                ) {
                                    toggleAlbum(album.id)
                                }

                                if index < filteredAlbums.count - 1 {
                                    Rectangle()
                                        .fill(DesignTokens.subtleDivider)
                                        .frame(height: 0.75)
                                        .padding(.leading, 76)
                                }
                            }
                        }
                        .shiguangCard(cornerRadius: 18)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                }

                bottomBar
            }
        }
        .task {
            loadAlbums()
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("排除相册")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("当前已排除 \(settingsStore.excludedAlbumIDs.count) 个相册")
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(
                        settingsStore.excludedAlbumIDs.isEmpty
                            ? DesignTokens.textSecondary
                            : DesignTokens.freedLime
                    )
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
            .accessibilityLabel("关闭排除相册")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(DesignTokens.textTertiary)

            TextField("搜索自定义相册", text: $searchText)
                .font(.system(size: 14.5))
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
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .shiguangCard(cornerRadius: 12, fill: DesignTokens.surfaceElevated, borderColor: DesignTokens.cardBorder)
    }

    private var emptyView: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle()
                    .fill(DesignTokens.surfaceElevated)
                    .frame(width: 68, height: 68)
                Image(systemName: "folder")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
            }
            Text("暂无自定义相册")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(DesignTokens.textPrimary)
            Text("在系统「照片」或快捷归档中创建相册后，可在此加入白名单")
                .font(.system(size: 13))
                .foregroundColor(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer()
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                guard !settingsStore.excludedAlbumIDs.isEmpty else { return }
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                withAnimation(.easeInOut(duration: 0.2)) {
                    settingsStore.excludedAlbumIDs.removeAll()
                }
            } label: {
                Text("清空全部排除")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(
                        settingsStore.excludedAlbumIDs.isEmpty
                            ? DesignTokens.textTertiary
                            : DesignTokens.destructiveRed
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(
                        Capsule()
                            .fill(
                                settingsStore.excludedAlbumIDs.isEmpty
                                    ? DesignTokens.surfaceElevated
                                    : DesignTokens.destructiveRed.opacity(0.14)
                            )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                settingsStore.excludedAlbumIDs.isEmpty
                                    ? DesignTokens.cardBorder
                                    : DesignTokens.destructiveRed.opacity(0.32),
                                lineWidth: 0.8
                            )
                    )
            }
            .buttonStyle(.plain)
            .disabled(settingsStore.excludedAlbumIDs.isEmpty)

            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Capsule().fill(DesignTokens.accentIndigo))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(
            DesignTokens.canvasBackground.opacity(0.94)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(DesignTokens.subtleDivider)
                        .frame(height: 0.75)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func loadAlbums() {
        albums = AlbumService.fetchUserAlbums(onlyEditable: false)
        isLoading = false
    }

    private func toggleAlbum(_ id: String) {
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        if settingsStore.excludedAlbumIDs.contains(id) {
            settingsStore.excludedAlbumIDs.remove(id)
        } else {
            settingsStore.excludedAlbumIDs.insert(id)
        }
    }
}

private struct ExcludedAlbumRow: View {
    let album: AlbumSummary
    let isExcluded: Bool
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
                    Text("\(album.count) 项内容")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textSecondary)
                }

                Spacer(minLength: 8)

                ZStack {
                    Circle()
                        .strokeBorder(
                            isExcluded ? DesignTokens.freedLime : Color.white.opacity(0.28),
                            lineWidth: 1.5
                        )
                        .frame(width: 24, height: 24)

                    if isExcluded {
                        Circle()
                            .fill(DesignTokens.freedLime)
                            .frame(width: 24, height: 24)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(Color(hex: 0x0B0B0F))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
