import SwiftUI

enum AppTab: Int, CaseIterable, Hashable {
    case photos = 0
    case videos = 1
    case stats = 2
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var resumeStore: ResumeSessionStore

    @State private var selectedTab: AppTab = .photos
    @State private var isTabBarHidden: Bool = false
    @State private var showBatchSummary: Bool = false
    @State private var showBatchSizeSheet: Bool = false
    @State private var showOnThisDaySheet: Bool = false
    @State private var batchSummarySource: String? = nil
    @State private var pendingDeepLinkOnThisDay: Bool = false

    private var isSuspendedByModal: Bool {
        showBatchSummary || showBatchSizeSheet || showOnThisDaySheet
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            switch photoService.authorizationState {
            case .notDetermined, .denied, .restricted:
                PermissionView(state: photoService.authorizationState) {
                    Task {
                        await photoService.requestAuthorization()
                    }
                }
            case .authorized, .limited:
                mainTabContent
            }
        }
        .task {
            photoService.refreshAuthorizationStatus()
            if photoService.authorizationState.canReadAssets {
                AudioSessionService.configureAmbient()
                await WidgetBridgeService.updateSnapshot(
                    using: photoService,
                    enabled: settingsStore.featureFlags.onThisDayWidgetEnabled
                )
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                photoService.refreshAuthorizationStatus()
                if photoService.authorizationState.canReadAssets {
                    AudioSessionService.configureAmbient()
                    if pendingDeepLinkOnThisDay {
                        pendingDeepLinkOnThisDay = false
                        showOnThisDaySheet = true
                    }
                }
            } else if phase == .background || phase == .inactive {
                seenStore.flushPendingPersistence()
                resumeStore.flushPendingPersistence()
                if photoService.authorizationState.canReadAssets {
                    let enabled = settingsStore.featureFlags.onThisDayWidgetEnabled
                    Task {
                        await WidgetBridgeService.updateSnapshot(using: photoService, enabled: enabled)
                    }
                }
            }
        }
        .onOpenURL { url in
            if url.scheme == "shiguang", url.host == "onthisday" {
                handleOpenOnThisDayRequest()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .shiguangOpenOnThisDay)) { _ in
            handleOpenOnThisDayRequest()
        }
        .onChange(of: photoService.authorizationState) { state in
            if state.canReadAssets && pendingDeepLinkOnThisDay {
                pendingDeepLinkOnThisDay = false
                showOnThisDaySheet = true
            }
        }
        .onChange(of: settingsStore.featureFlags.onThisDayWidgetEnabled) { enabled in
            guard photoService.authorizationState.canReadAssets else { return }
            Task {
                await WidgetBridgeService.updateSnapshot(using: photoService, enabled: enabled)
            }
        }
        .sheet(isPresented: $showBatchSummary) {
            BatchSummaryView(
                title: batchSummarySource ?? "待确认删除",
                onConfirmSuccess: {
                    showBatchSummary = false
                },
                onDismiss: {
                    showBatchSummary = false
                }
            )
            .environmentObject(photoService)
            .environmentObject(statsStore)
            .environmentObject(trashStore)
            .environmentObject(settingsStore)
        }
        .sheet(isPresented: $showBatchSizeSheet) {
            BatchSizeSheet()
                .environmentObject(settingsStore)
                .presentationDetents([.height(440), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showOnThisDaySheet) {
            SameDayView(isOnThisDayMode: true)
                .environmentObject(photoService)
                .environmentObject(statsStore)
                .environmentObject(trashStore)
                .environmentObject(settingsStore)
        }
    }

    private func handleOpenOnThisDayRequest() {
        if photoService.authorizationState.canReadAssets {
            showOnThisDaySheet = true
        } else {
            pendingDeepLinkOnThisDay = true
        }
    }

    private var mainTabContent: some View {
        ZStack(alignment: .bottom) {
            Group {
                PhotosDeckView(
                    isActiveTab: selectedTab == .photos,
                    isSuspendedByModal: isSuspendedByModal,
                    onImmersionChanged: { hidden in
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            isTabBarHidden = hidden
                        }
                    },
                    onOpenBatchSize: {
                        showBatchSizeSheet = true
                    },
                    onOpenTrashSummary: { label in
                        batchSummarySource = label
                        showBatchSummary = true
                    }
                )
                .opacity(selectedTab == .photos ? 1 : 0)
                .allowsHitTesting(selectedTab == .photos)

                VideoFeedView(
                    isActiveTab: selectedTab == .videos,
                    isSuspendedByModal: isSuspendedByModal,
                    onOpenBatchSize: {
                        showBatchSizeSheet = true
                    },
                    onOpenTrashSummary: { label in
                        batchSummarySource = label
                        showBatchSummary = true
                    }
                )
                .opacity(selectedTab == .videos ? 1 : 0)
                .allowsHitTesting(selectedTab == .videos)

                StatsView(
                    onOpenTrashSummary: {
                        batchSummarySource = "待确认删除"
                        showBatchSummary = true
                    },
                    onOpenBatchSize: {
                        showBatchSizeSheet = true
                    }
                )
                .opacity(selectedTab == .stats ? 1 : 0)
                .allowsHitTesting(selectedTab == .stats)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isTabBarHidden {
                FloatingTabBar(
                    selectedTab: $selectedTab,
                    pendingTrashCount: trashStore.count
                )
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}
