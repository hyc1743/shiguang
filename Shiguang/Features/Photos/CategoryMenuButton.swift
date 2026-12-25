import SwiftUI

struct CategoryMenuButton: View {
    let selectedCategory: MediaCategory
    var progressText: String? = nil
    var isFlightModeActive: Bool = false
    var canUndo: Bool = false
    var hasCurrentItem: Bool = false
    var isBookmarked: Bool = false
    var showBookmarkAction: Bool = false
    var showQuickAlbumArchive: Bool = false
    var canConvertLiveToStill: Bool = false
    var isConvertingLiveToStill: Bool = false
    var privacyShareEnabled: Bool = false
    var showManageLimitedLibrary: Bool = false

    let onSelectCategory: (MediaCategory) -> Void
    let onOpenBatchSize: () -> Void
    var onOpenScopeFilter: (() -> Void)? = nil
    var onOpenFlightMode: (() -> Void)? = nil
    var onUndo: (() -> Void)? = nil
    var onShare: (() -> Void)? = nil
    var onArchiveAlbum: (() -> Void)? = nil
    var onToggleBookmark: (() -> Void)? = nil
    var onConvertLiveToStill: (() -> Void)? = nil
    var onZoomCurrent: (() -> Void)? = nil
    var onOpenDetail: (() -> Void)? = nil
    var onManageLimitedLibrary: (() -> Void)? = nil
    var onReplayOnboarding: (() -> Void)? = nil

    var body: some View {
        Menu {
            Picker(
                "照片分类",
                selection: Binding(
                    get: { selectedCategory },
                    set: { onSelectCategory($0) }
                )
            ) {
                ForEach(MediaCategory.photoMenuCategories) { category in
                    Label(category.displayName, systemImage: category.sfSymbol)
                        .tag(category)
                }
            }

            if let progressText, !progressText.isEmpty {
                Divider()
                Text("当前进度 \(progressText)")
            }

            if canUndo || hasCurrentItem {
                Divider()

                if canUndo, let onUndo {
                    Button {
                        onUndo()
                    } label: {
                        Label("撤销上一张", systemImage: "arrow.uturn.backward")
                    }
                }

                if hasCurrentItem, let onShare {
                    Button {
                        onShare()
                    } label: {
                        Label(
                            privacyShareEnabled ? "无痕分享当前照片" : "分享当前照片",
                            systemImage: privacyShareEnabled ? "lock.shield" : "square.and.arrow.up"
                        )
                    }
                }

                if hasCurrentItem && showQuickAlbumArchive, let onArchiveAlbum {
                    Button {
                        onArchiveAlbum()
                    } label: {
                        Label("加入相册", systemImage: "folder.badge.plus")
                    }
                }

                if hasCurrentItem && showBookmarkAction, let onToggleBookmark {
                    Button {
                        onToggleBookmark()
                    } label: {
                        Label(
                            isBookmarked ? "取消待定" : "标记待定",
                            systemImage: isBookmarked ? "bookmark.fill" : "bookmark"
                        )
                    }
                }

                if hasCurrentItem && canConvertLiveToStill, let onConvertLiveToStill {
                    Button {
                        onConvertLiveToStill()
                    } label: {
                        Label("实况转静态", systemImage: "photo")
                    }
                    .disabled(isConvertingLiveToStill)
                }

                if hasCurrentItem, let onZoomCurrent {
                    Button {
                        onZoomCurrent()
                    } label: {
                        Label("放大缩放", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }

                if hasCurrentItem, let onOpenDetail {
                    Button {
                        onOpenDetail()
                    } label: {
                        Label("查看详情", systemImage: "info.circle")
                    }
                }
            }

            Divider()

            if let onOpenScopeFilter {
                Button {
                    onOpenScopeFilter()
                } label: {
                    Label("筛选与排序", systemImage: "line.3.horizontal.decrease.circle")
                }
            }

            Button {
                onOpenBatchSize()
            } label: {
                Label("调整每组数量", systemImage: "slider.horizontal.3")
            }

            if showManageLimitedLibrary, let onManageLimitedLibrary {
                Button {
                    onManageLimitedLibrary()
                } label: {
                    Label("管理可访问照片", systemImage: "photo.badge.plus")
                }
            }

            if let onOpenFlightMode {
                Button {
                    onOpenFlightMode()
                } label: {
                    Label(isFlightModeActive ? "管理飞行模式" : "飞行模式", systemImage: "airplane")
                }
            }

            if let onReplayOnboarding {
                Button {
                    onReplayOnboarding()
                } label: {
                    Label("新手引导", systemImage: "questionmark.circle")
                }
            }
        } label: {
            HStack(spacing: 5) {
                if isFlightModeActive {
                    Image(systemName: "airplane")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(DesignTokens.accentBlue)
                }
                Text(selectedCategory.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(DesignTokens.textSecondary)
            }
            .foregroundColor(DesignTokens.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .glassCapsule()
        }
        .accessibilityLabel("更多操作，当前分类为\(selectedCategory.displayName)")
    }
}
