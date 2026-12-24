import SwiftUI
import UIKit
import WidgetKit

private enum SharedWidgetConstants {
    static let appGroupID = "group.io.github.hyc1743.shiguang"
    static let snapshotFilename = "widget_snapshot.json"
    static let imageFilename = "widget_photo.jpg"
    static let deepLinkURL = URL(string: "shiguang://onthisday")!
}

private struct SharedWidgetSnapshot: Codable {
    let assetID: String
    let dateText: String
    let relativeText: String
    let locationText: String?
    let isOnThisDay: Bool
    let updatedAt: Date
}

struct ShiguangWidgetEntry: TimelineEntry {
    let date: Date
    let image: UIImage?
    let title: String
    let subtitle: String
    let badgeText: String?
}

struct ShiguangWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShiguangWidgetEntry {
        ShiguangWidgetEntry(
            date: Date(),
            image: nil,
            title: "那年今日",
            subtitle: "点开拾光重温旧回忆",
            badgeText: "回忆"
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ShiguangWidgetEntry) -> Void) {
        completion(loadEntry(for: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShiguangWidgetEntry>) -> Void) {
        let now = Date()
        let entry = loadEntry(for: now)
        let nextRefresh = Calendar.current.date(byAdding: .hour, value: 4, to: now) ?? now.addingTimeInterval(14_400)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntry(for date: Date) -> ShiguangWidgetEntry {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedWidgetConstants.appGroupID
        ) else {
            return ShiguangWidgetEntry(
                date: date,
                image: nil,
                title: "那年今日",
                subtitle: "打开拾光同步回忆",
                badgeText: nil
            )
        }

        let jsonURL = container.appendingPathComponent(SharedWidgetConstants.snapshotFilename)
        let imageURL = container.appendingPathComponent(SharedWidgetConstants.imageFilename)

        guard let data = try? Data(contentsOf: jsonURL),
              let payload = try? JSONDecoder().decode(SharedWidgetSnapshot.self, from: data) else {
            return ShiguangWidgetEntry(
                date: date,
                image: nil,
                title: "拾光回忆",
                subtitle: "打开拾光抽一张旧照",
                badgeText: nil
            )
        }

        let image = (try? Data(contentsOf: imageURL)).flatMap { UIImage(data: $0) }
        let badge = payload.isOnThisDay ? "那年今日" : "随机回忆"
        let subtitle = payload.locationText ?? payload.dateText
        return ShiguangWidgetEntry(
            date: date,
            image: image,
            title: payload.relativeText,
            subtitle: subtitle,
            badgeText: badge
        )
    }
}

struct ShiguangWidgetEntryView: View {
    let entry: ShiguangWidgetEntry

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            backgroundLayer

            LinearGradient(
                colors: [
                    Color.black.opacity(0.05),
                    Color.black.opacity(0.24),
                    Color.black.opacity(0.76)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 3) {
                if let badge = entry.badgeText {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color(red: 0.357, green: 0.431, blue: 0.961).opacity(0.88))
                        )
                        .padding(.bottom, 2)
                }

                Text(entry.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(entry.subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.82))
                    .lineLimit(1)
            }
            .padding(14)
        }
        .widgetURL(SharedWidgetConstants.deepLinkURL)
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if let image = entry.image {
            GeometryReader { proxy in
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            }
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.09, green: 0.10, blue: 0.20),
                    Color(red: 0.22, green: 0.25, blue: 0.48),
                    Color(red: 0.44, green: 0.28, blue: 0.34)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.28))
                    .offset(y: -18)
            )
        }
    }
}

@main
struct ShiguangWidget: Widget {
    let kind: String = "ShiguangWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ShiguangWidgetProvider()) { entry in
            if #available(iOS 17.0, *) {
                ShiguangWidgetEntryView(entry: entry)
                    .containerBackground(Color(red: 0.06, green: 0.06, blue: 0.09), for: .widget)
            } else {
                ShiguangWidgetEntryView(entry: entry)
            }
        }
        .configurationDisplayName("拾光回忆")
        .description("在桌面随机呈现「那年今日」或旧时光照片，点击即可重温并顺手整理。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
