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
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var bookmarkStore: BookmarkStore

    @State private var selectedTab: AppTab = .photos
    @State private var isTabBarHidden: Bool = false
    @State private var showBatchSummary: Bool = false
    @State private var showBatchSizeSheet: Bool = false
    @State private var showOnThisDaySheet: Bool = false
    @State private var showFlightModeSheet: Bool = false
    @State private var batchSummarySource: String? = nil
    @State private var pendingDeepLinkOnThisDay: Bool = false

    private var isOnboardingVisible: Bool {
        photoService.authorizationState.canReadAssets && !settingsStore.hasCompletedOnboarding
    }

    private var isSuspendedByModal: Bool {
        showBatchSummary || showBatchSizeSheet || showOnThisDaySheet || showFlightModeSheet || isOnboardingVisible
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

            if isOnboardingVisible {
                OnboardingOverlayView {
                    HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
                    withAnimation(.easeOut(duration: 0.25)) {
                        settingsStore.completeOnboarding()
                    }
                }
                .transition(.opacity)
                .zIndex(100)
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
                if photoService.authorizationState.canReadAssets && !flightPackService.isFlightModeActive {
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
            guard photoService.authorizationState.canReadAssets && !flightPackService.isFlightModeActive else { return }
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
            .environmentObject(flightPackService)
            .environmentObject(bookmarkStore)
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
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .sheet(isPresented: $showFlightModeSheet) {
            FlightModeView(onOpenTrashSummary: {
                showFlightModeSheet = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    batchSummarySource = "飞行待删确认"
                    showBatchSummary = true
                }
            })
            .environmentObject(photoService)
            .environmentObject(settingsStore)
            .environmentObject(seenStore)
            .environmentObject(trashStore)
            .environmentObject(statsStore)
            .environmentObject(flightPackService)
            .environmentObject(bookmarkStore)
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
                    },
                    onOpenFlightMode: {
                        showFlightModeSheet = true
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
                    },
                    onOpenFlightMode: {
                        showFlightModeSheet = true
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

            if flightPackService.showLandingPrompt && !isTabBarHidden {
                landingBanner
                    .padding(.horizontal, 16)
                    .padding(.bottom, 84)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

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

    private var landingBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "airplane.arrival")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(DesignTokens.accentBlue)

            VStack(alignment: .leading, spacing: 2) {
                Text("已恢复联网")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text(
                    trashStore.count > 0
                        ? "待删 \(trashStore.count) 项 · 离线包 \(Formatters.formatBytes(flightPackService.totalCachedBytes))"
                        : "离线包占用 \(Formatters.formatBytes(flightPackService.totalCachedBytes))"
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if trashStore.count > 0 {
                Button {
                    flightPackService.dismissLandingPrompt()
                    batchSummarySource = "飞行待删确认"
                    showBatchSummary = true
                } label: {
                    Text("确认待删")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(DesignTokens.destructiveRed))
                }
                .buttonStyle(.plain)
            }

            Button {
                flightPackService.dismissLandingPrompt()
                showFlightModeSheet = true
            } label: {
                Text("管理")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DesignTokens.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    flightPackService.dismissLandingPrompt()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(DesignTokens.textTertiary)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(DesignTokens.surfaceElevated.opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(DesignTokens.glassBorder, lineWidth: 0.9)
                )
        )
        .shadow(color: .black.opacity(0.38), radius: 14, x: 0, y: 6)
    }
}
