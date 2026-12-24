import CoreLocation
import MapKit
import Photos
import SwiftUI

struct PhotoDetailSheet: View {
    let item: MediaItem
    let onOpenSameDay: ((Date) -> Void)?

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @Environment(\.dismiss) private var dismiss

    @State private var metadata: PhotoMetadata? = nil
    @State private var resolvedLocation: ResolvedLocation? = nil
    @State private var isLoadingMetadata: Bool = true
    @State private var isResolvingLocation: Bool = false
    @State private var isInCloudOnly: Bool? = nil
    @State private var showAlbumPicker: Bool = false
    @State private var isConvertingToStill: Bool = false
    @State private var didConvertToStill: Bool = false
    @State private var isPreparingPrivacyShare: Bool = false
    @State private var privacySharePayload: SharePayload? = nil
    @State private var toastMessage: String? = nil
    @State private var toastIsError: Bool = false
    @State private var toastTask: Task<Void, Never>? = nil
    @State private var region: MKCoordinateRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737),
        span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
    )
    @State private var pins: [LocationPin] = []
    @State private var sameDayTarget: SameDayTarget? = nil

    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
    }

    private struct LocationPin: Identifiable {
        let id = UUID()
        let coordinate: CLLocationCoordinate2D
    }

    private struct SameDayTarget: Identifiable {
        let id = UUID()
        let date: Date
    }

    init(item: MediaItem, onOpenSameDay: ((Date) -> Void)? = nil) {
        self.item = item
        self.onOpenSameDay = onOpenSameDay
    }

    private var hasQuickActions: Bool {
        let flags = settingsStore.featureFlags
        return flags.quickAlbumArchiveEnabled
            || flags.bookmarkEnabled
            || flags.privacyShareEnabled
            || (item.isLivePhoto && flags.liveToStillEnabled)
    }

    private var quickActionColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 118), spacing: 8)]
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(hex: 0x0E0E13)
                .ignoresSafeArea()

            // Soft ambient top glow
            RadialGradient(
                colors: [
                    DesignTokens.accentIndigo.opacity(0.16),
                    Color.clear
                ],
                center: .top,
                startRadius: 10,
                endRadius: 300
            )
            .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    dateHeroSection

                    if hasQuickActions {
                        quickActionRow
                    }

                    mediaInfoSection
                    locationSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 118)
            }

            bottomPinnedBar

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
                    .padding(.top, 16)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .task(id: item.id) {
            await loadDetails()
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
        .sheet(item: $sameDayTarget) { target in
            SameDayView(date: target.date)
                .environmentObject(photoService)
                .environmentObject(statsStore)
                .environmentObject(trashStore)
                .environmentObject(settingsStore)
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .sheet(isPresented: $showAlbumPicker) {
            AlbumPickerSheet(assetIDs: [item.id]) { albumTitle in
                showToast("已加入「\(albumTitle)」", isError: false)
            }
            .environmentObject(settingsStore)
            .environmentObject(photoService)
        }
        .sheet(item: $privacySharePayload) { payload in
            ShareSheet(items: payload.items)
        }
    }

    private var dateHeroSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(metadata?.relativeDateText ?? item.relativeDateText)
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(DesignTokens.textPrimary)

            Text(metadata?.fullDateText ?? Formatters.formatFullDate(item.creationDate))
                .font(.system(size: 14.5, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
                .monospacedDigit()
        }
        .padding(.top, 4)
    }

    private var quickActionRow: some View {
        let isBookmarked = bookmarkStore.contains(item.id)
        return LazyVGrid(columns: quickActionColumns, spacing: 8) {
            if settingsStore.featureFlags.bookmarkEnabled {
                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    bookmarkStore.toggle(item.id)
                    let nowBookmarked = bookmarkStore.contains(item.id)
                    showToast(nowBookmarked ? "已加入待定清单" : "已移出待定清单", isError: false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(isBookmarked ? Color(hex: 0xFFB020) : .white)
                        Text(isBookmarked ? "已待定" : "待定")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .glassCapsule()
                }
                .buttonStyle(.plain)
            }

            if settingsStore.featureFlags.quickAlbumArchiveEnabled {
                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    showAlbumPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(DesignTokens.accentBlue)
                        Text("加入相册")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .glassCapsule()
                }
                .buttonStyle(.plain)
            }

            if settingsStore.featureFlags.privacyShareEnabled {
                Button {
                    Task {
                        await shareWithPrivacyStrip()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isPreparingPrivacyShare {
                            ProgressView()
                                .scaleEffect(0.75)
                                .tint(.white)
                        } else {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(DesignTokens.freedLime)
                        }
                        Text("无痕分享")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .glassCapsule()
                }
                .buttonStyle(.plain)
                .disabled(isPreparingPrivacyShare)
            }

            if item.isLivePhoto && settingsStore.featureFlags.liveToStillEnabled {
                Button {
                    Task {
                        await convertLiveToStill()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isConvertingToStill {
                            ProgressView()
                                .scaleEffect(0.75)
                                .tint(.white)
                        } else {
                            Image(systemName: didConvertToStill ? "checkmark.circle.fill" : "livephoto.slash")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(didConvertToStill ? DesignTokens.freedLime : Color(hex: 0xFFD166))
                        }
                        Text(didConvertToStill ? "已转静态" : "实况转静态")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .glassCapsule()
                }
                .buttonStyle(.plain)
                .disabled(isConvertingToStill || didConvertToStill)
                .opacity(didConvertToStill ? 0.72 : 1.0)
            }
        }
    }

    private var mediaInfoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(item.isVideo ? "视频信息" : "相片信息")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)

                Spacer()

                if isLoadingMetadata {
                    HStack(spacing: 6) {
                        ProgressView()
                            .scaleEffect(0.75)
                            .tint(DesignTokens.textSecondary)
                        Text("读取中...")
                            .font(.system(size: 12))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                if let deviceModel = metadata?.deviceModel, !deviceModel.isEmpty {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 28, height: 28)
                            Image(systemName: "camera.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(DesignTokens.textSecondary)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text("设备")
                                .font(.system(size: 11))
                                .foregroundColor(DesignTokens.textTertiary)
                            Text(deviceModel)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundColor(DesignTokens.textPrimary)
                        }

                        Spacer(minLength: 0)
                    }
                }

                if hasAnyExifChip {
                    exifChipRow
                } else if !isLoadingMetadata && !item.isVideo {
                    Text(
                        flightPackService.isFlightModeActive
                            ? "飞行模式未离线相机拍摄参数"
                            : (settingsStore.featureFlags.dataSaverMode ? "省流量模式下跳过云端 EXIF 下载" : "暂无光圈、快门等相机拍摄参数")
                    )
                    .font(.system(size: 12.5))
                    .foregroundColor(DesignTokens.textTertiary)
                }

                Rectangle()
                    .fill(DesignTokens.subtleDivider)
                    .frame(height: 0.75)

                VStack(alignment: .leading, spacing: 11) {
                    if let fileName = metadata?.fileName, !fileName.isEmpty {
                        infoRow(label: "文件名", value: fileName)
                    }

                    infoRow(
                        label: "分辨率",
                        value: resolutionDisplayText
                    )

                    infoRow(
                        label: "文件大小",
                        value: fileSizeDisplayText
                    )

                    if flightPackService.isFlightModeActive && flightPackService.containsEntry(id: item.id) {
                        infoRow(
                            label: "存储位置",
                            value: "飞行包离线",
                            valueColor: DesignTokens.accentBlue,
                            valueIcon: "airplane"
                        )
                    } else if settingsStore.featureFlags.showICloudBadge, let cloudOnly = isInCloudOnly {
                        infoRow(
                            label: "存储位置",
                            value: cloudOnly ? "iCloud 云端" : "本地可用",
                            valueColor: cloudOnly ? DesignTokens.accentBlue : DesignTokens.freedLime,
                            valueIcon: cloudOnly ? "icloud.fill" : "iphone"
                        )
                    }

                    if item.isVideo || (metadata?.duration ?? 0) > 0 {
                        let duration = metadata?.duration ?? item.duration
                        infoRow(
                            label: "时长",
                            value: Formatters.formatDuration(duration)
                        )
                    }
                }
            }
            .padding(16)
            .shiguangCard(cornerRadius: 20, fill: Color(hex: 0x17171F))
        }
    }

    private var hasAnyExifChip: Bool {
        guard let meta = metadata else { return false }
        return meta.aperture != nil || meta.shutterSpeed != nil || meta.iso != nil || meta.focalLength != nil
    }

    private var exifChipRow: some View {
        HStack(spacing: 8) {
            exifChip(title: "光圈", value: metadata?.aperture ?? "—")
            exifChip(title: "快门", value: metadata?.shutterSpeed ?? "—")
            exifChip(title: "感光度", value: metadata?.iso ?? "—")
            exifChip(title: "焦距", value: metadata?.focalLength ?? "—")
        }
    }

    private func exifChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DesignTokens.textTertiary)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 12.5, weight: .bold))
                .monospacedDigit()
                .foregroundColor(value == "—" ? DesignTokens.textTertiary : DesignTokens.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(hex: 0x22222C))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.7)
        )
    }

    private func infoRow(
        label: String,
        value: String,
        valueColor: Color = DesignTokens.textPrimary,
        valueIcon: String? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 4, height: 4)
                Text(label)
                    .font(.system(size: 13.5))
                    .foregroundColor(DesignTokens.textSecondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                if let valueIcon = valueIcon {
                    Image(systemName: valueIcon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(valueColor)
                }
                Text(value)
                    .font(.system(size: 13.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(valueColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var resolutionDisplayText: String {
        if let res = metadata?.resolutionText, !res.isEmpty {
            return res
        }
        if item.pixelWidth > 0 && item.pixelHeight > 0 {
            return "\(item.pixelWidth) × \(item.pixelHeight)"
        }
        return "未知"
    }

    private var fileSizeDisplayText: String {
        if let meta = metadata, meta.fileSizeBytes > 0 {
            return meta.fileSizeText
        }
        if let cachedBytes = flightPackService.cachedOriginalBytes(for: item.id), cachedBytes > 0 {
            return Formatters.formatBytes(cachedBytes)
        }
        if item.estimatedBytes > 0 {
            return Formatters.formatBytes(item.estimatedBytes)
        }
        if isLoadingMetadata {
            return "读取中..."
        }
        return "未知"
    }

    private func validCoordinate(_ coordinate: CLLocationCoordinate2D?) -> CLLocationCoordinate2D? {
        guard let coordinate = coordinate, CLLocationCoordinate2DIsValid(coordinate) else {
            return nil
        }
        return coordinate
    }

    private func validAltitude(_ value: Double?) -> Double? {
        guard let value = value, value.isFinite, abs(value) < 1_000_000 else {
            return nil
        }
        return value
    }

    private var activeCoordinate: CLLocationCoordinate2D? {
        validCoordinate(metadata?.coordinate) ?? validCoordinate(item.asset.location?.coordinate)
    }

    private var activeAltitudeMeters: Double? {
        if let metaAltitude = validAltitude(metadata?.altitudeMeters) {
            return metaAltitude
        }
        guard let assetLocation = item.asset.location, assetLocation.verticalAccuracy >= 0 else {
            return nil
        }
        return validAltitude(assetLocation.altitude)
    }

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("拍摄位置")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)

            if let coordinate = activeCoordinate {
                if flightPackService.isFlightModeActive {
                    offlineLocationCard(coordinate: coordinate)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        ZStack(alignment: .bottomTrailing) {
                            Map(
                                coordinateRegion: $region,
                                interactionModes: [.zoom],
                                annotationItems: pins
                            ) { pin in
                                MapAnnotation(coordinate: pin.coordinate) {
                                    ZStack {
                                        Circle()
                                            .fill(Color(hex: 0x34D158).opacity(0.32))
                                            .frame(width: 36, height: 36)
                                            .blur(radius: 5)

                                        Circle()
                                            .fill(Color(hex: 0x34D158).opacity(0.22))
                                            .frame(width: 24, height: 24)

                                        Circle()
                                            .fill(Color(hex: 0x34D158))
                                            .frame(width: 14, height: 14)
                                            .overlay(
                                                Circle()
                                                    .stroke(Color.white, lineWidth: 2)
                                            )
                                            .shadow(color: Color(hex: 0x34D158).opacity(0.85), radius: 8)
                                    }
                                }
                            }
                            .frame(height: 210)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                            )

                            if let altitude = activeAltitudeMeters {
                                HStack(spacing: 4) {
                                    Image(systemName: "mountain.2.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(Color(hex: 0x34D158))
                                    Text("海拔 \(Int(altitude.rounded())) m")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundColor(.white)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .glassCapsule()
                                .padding(10)
                            }
                        }

                        // Landmark (left) & Region (right)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            if let resolved = resolvedLocation {
                                Text(resolved.landmarkText ?? resolved.shortText)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(DesignTokens.textPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 6)

                                if let regionText = resolved.regionText,
                                   regionText != (resolved.landmarkText ?? resolved.shortText) {
                                    Text(regionText)
                                        .font(.system(size: 12.5))
                                        .foregroundColor(DesignTokens.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                }
                            } else if isResolvingLocation {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .scaleEffect(0.75)
                                        .tint(DesignTokens.textSecondary)
                                    Text("正在解析位置名称...")
                                        .font(.system(size: 13))
                                        .foregroundColor(DesignTokens.textSecondary)
                                }
                                Spacer()
                            } else {
                                Text(formatCoordinate(coordinate))
                                    .font(.system(size: 13, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundColor(DesignTokens.textSecondary)
                                Spacer()
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                    .padding(12)
                    .shiguangCard(cornerRadius: 20, fill: Color(hex: 0x17171F))
                }
            } else if isLoadingMetadata {
                HStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(0.8)
                        .tint(DesignTokens.textSecondary)
                    Text("正在检查位置信息...")
                        .font(.system(size: 13.5))
                        .foregroundColor(DesignTokens.textSecondary)
                    Spacer()
                }
                .padding(16)
                .shiguangCard(cornerRadius: 18, fill: Color(hex: 0x17171F))
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "location.slash")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(DesignTokens.textTertiary)
                    Text("未记录拍摄位置")
                        .font(.system(size: 13.5))
                        .foregroundColor(DesignTokens.textSecondary)
                    Spacer()
                }
                .padding(16)
                .shiguangCard(cornerRadius: 18, fill: Color(hex: 0x17171F))
            }
        }
    }

    private func offlineLocationCard(coordinate: CLLocationCoordinate2D) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "airplane")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(DesignTokens.accentBlue)
                    Text("飞行模式离线显示")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(DesignTokens.accentBlue.opacity(0.2)))
                .overlay(
                    Capsule()
                        .strokeBorder(DesignTokens.accentBlue.opacity(0.4), lineWidth: 0.7)
                )

                Spacer()

                if let altitude = activeAltitudeMeters {
                    HStack(spacing: 4) {
                        Image(systemName: "mountain.2.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Color(hex: 0x34D158))
                        Text("海拔 \(Int(altitude.rounded())) m")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassCapsule()
                }
            }

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color(hex: 0x34D158).opacity(0.18))
                        .frame(width: 44, height: 44)
                    Circle()
                        .fill(Color(hex: 0x34D158))
                        .frame(width: 14, height: 14)
                        .overlay(
                            Circle()
                                .stroke(Color.white, lineWidth: 2)
                        )
                        .shadow(color: Color(hex: 0x34D158).opacity(0.75), radius: 6)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(resolvedLocation?.landmarkText ?? resolvedLocation?.shortText ?? "离线记录坐标")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(DesignTokens.textPrimary)
                        .lineLimit(1)

                    if let regionText = resolvedLocation?.regionText,
                       regionText != (resolvedLocation?.landmarkText ?? resolvedLocation?.shortText) {
                        Text(regionText)
                            .font(.system(size: 12.5))
                            .foregroundColor(DesignTokens.textSecondary)
                            .lineLimit(1)
                    } else if let shortText = resolvedLocation?.shortText,
                              resolvedLocation?.landmarkText != nil,
                              shortText != resolvedLocation?.landmarkText {
                        Text(shortText)
                            .font(.system(size: 12.5))
                            .foregroundColor(DesignTokens.textSecondary)
                            .lineLimit(1)
                    }

                    Text(formatCoordinate(coordinate))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textTertiary)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: 0x161E2E),
                            Color(hex: 0x15151E)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(DesignTokens.accentBlue.opacity(0.26), lineWidth: 0.85)
        )
    }

    private var bottomPinnedBar: some View {
        HStack(spacing: 12) {
            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .glassCapsule()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭详情")

            if let date = metadata?.creationDate ?? item.creationDate {
                Button {
                    HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                    if let onOpenSameDay = onOpenSameDay {
                        onOpenSameDay(date)
                    } else {
                        sameDayTarget = SameDayTarget(date: date)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 15, weight: .semibold))
                        Text("回到那天")
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .glassCapsule()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到那天")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [
                    Color(hex: 0x0E0E13).opacity(0),
                    Color(hex: 0x0E0E13).opacity(0.88),
                    Color(hex: 0x0E0E13)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private func formatCoordinate(_ coordinate: CLLocationCoordinate2D) -> String {
        let latDir = coordinate.latitude >= 0 ? "N" : "S"
        let lonDir = coordinate.longitude >= 0 ? "E" : "W"
        return String(
            format: "%.4f° %@, %.4f° %@",
            abs(coordinate.latitude),
            latDir,
            abs(coordinate.longitude),
            lonDir
        )
    }

    private func shareWithPrivacyStrip() async {
        guard !isPreparingPrivacyShare else { return }
        if flightPackService.isFlightModeActive {
            showToast("飞行模式下暂不支持导出无痕原图", isError: true)
            return
        }
        isPreparingPrivacyShare = true
        defer { isPreparingPrivacyShare = false }

        let shareItems = await photoService.requestShareItems(for: item.asset, privacyStrip: true)
        guard !Task.isCancelled else { return }
        if !shareItems.isEmpty {
            privacySharePayload = SharePayload(items: shareItems)
        } else {
            HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            showToast("无痕导出失败，请确认文件在本地可用", isError: true)
        }
    }

    private func convertLiveToStill() async {
        guard !isConvertingToStill, !didConvertToStill else { return }
        isConvertingToStill = true
        defer { isConvertingToStill = false }

        do {
            let result = try await LiveToStillService.convertToStill(item: item)
            didConvertToStill = true
            let savedBytes: Int64? = result.estimatedSavedBytes > 0 ? result.estimatedSavedBytes : nil
            trashStore.enqueue(item: item, estimatedBytes: savedBytes)
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            if result.estimatedSavedBytes > 0 {
                showToast("已转为静态（省 \(Formatters.formatBytes(result.estimatedSavedBytes))），原实况已加入待删", isError: false)
            } else {
                showToast("已转为静态并保留 EXIF/相册，原实况已加入待删", isError: false)
            }
        } catch {
            HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
            showToast("转换失败，请确认原实况图在本地可用", isError: true)
        }
    }

    private func showToast(_ message: String, isError: Bool) {
        toastTask?.cancel()
        toastIsError = isError
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            toastMessage = message
        }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                toastMessage = nil
            }
        }
    }

    private func loadDetails() async {
        let cachedMeta = flightPackService.cachedMetadata(for: item.id)
        let cachedLoc = flightPackService.cachedLocation(for: item.id)
        let isOfflineFlight = flightPackService.isFlightModeActive

        if let cachedMeta = cachedMeta {
            metadata = cachedMeta
            isLoadingMetadata = false
        } else {
            isLoadingMetadata = true
        }
        resolvedLocation = cachedLoc

        if isOfflineFlight && flightPackService.containsEntry(id: item.id) {
            isInCloudOnly = false
        } else if settingsStore.featureFlags.showICloudBadge {
            isInCloudOnly = photoService.isAssetInCloudOnly(item.asset)
        } else {
            isInCloudOnly = nil
        }

        let initialLocation: CLLocation? = {
            if let metaCoord = validCoordinate(cachedMeta?.coordinate) {
                return CLLocation(latitude: metaCoord.latitude, longitude: metaCoord.longitude)
            }
            guard let loc = item.asset.location, CLLocationCoordinate2DIsValid(loc.coordinate) else {
                return nil
            }
            return loc
        }()
        if let initialLocation = initialLocation {
            region = MKCoordinateRegion(
                center: initialLocation.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
            )
            pins = [LocationPin(coordinate: initialLocation.coordinate)]
            isResolvingLocation = (cachedLoc == nil && !isOfflineFlight)
        } else {
            pins = []
            isResolvingLocation = false
        }

        // In Flight Mode, never trigger network metadata downloads or CLGeocoder lookups.
        let allowNetwork = !settingsStore.featureFlags.dataSaverMode && !isOfflineFlight

        await withTaskGroup(of: Void.self) { group in
            if cachedMeta == nil {
                group.addTask { @MainActor in
                    let loaded = await photoService.loadMetadata(for: item, allowNetwork: allowNetwork)
                    guard !Task.isCancelled else { return }

                    metadata = loaded
                    isLoadingMetadata = false

                    if initialLocation == nil, let coordinate = validCoordinate(loaded.coordinate) {
                        region = MKCoordinateRegion(
                            center: coordinate,
                            span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
                        )
                        pins = [LocationPin(coordinate: coordinate)]

                        if !isOfflineFlight && resolvedLocation == nil {
                            isResolvingLocation = true
                            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                            let resolved = await LocationGeocoderService.shared.resolve(location: location)
                            guard !Task.isCancelled else { return }
                            resolvedLocation = resolved
                            isResolvingLocation = false
                        }
                    }
                }
            }

            if !isOfflineFlight && cachedLoc == nil, let initialLocation = initialLocation {
                group.addTask { @MainActor in
                    let resolved = await LocationGeocoderService.shared.resolve(location: initialLocation)
                    guard !Task.isCancelled else { return }
                    resolvedLocation = resolved
                    isResolvingLocation = false
                }
            }
        }
    }
}
