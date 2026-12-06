import ImageIO
import PawkeeCore
import SwiftUI
import WidgetKit
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

struct PawkeeTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: PawkeeWidgetSnapshot
    let petImage: CGImage?
}

enum WidgetPetImageLoader {
    static func loadIdleImage(fileName: String?) -> CGImage? {
        guard let fileName else { return nil }
        let storage = PetStorage()
        let url = storage.imagesDirectory.appendingPathComponent(fileName)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 220
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

struct PawkeeTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> PawkeeTimelineEntry {
        PawkeeTimelineEntry(date: Date(), snapshot: PawkeeWidgetSnapshot(), petImage: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PawkeeTimelineEntry) -> Void) {
        let snap = PawkeeWidgetSnapshot.load()
        completion(PawkeeTimelineEntry(date: Date(), snapshot: snap, petImage: WidgetPetImageLoader.loadIdleImage(fileName: snap.idlePoseFileName)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PawkeeTimelineEntry>) -> Void) {
        let snap = PawkeeWidgetSnapshot.load()
        let entry = PawkeeTimelineEntry(date: Date(), snapshot: snap, petImage: WidgetPetImageLoader.loadIdleImage(fileName: snap.idlePoseFileName))
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct PawkeeHomeWidgetView: View {
    let entry: PawkeeTimelineEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.12, blue: 0.24),
                    Color(red: 0.26, green: 0.18, blue: 0.30)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Cozy wooden shelf strip at bottom
            VStack {
                Spacer()
                Rectangle()
                    .fill(Color(red: 0.52, green: 0.34, blue: 0.20).opacity(0.65))
                    .frame(height: 18)
            }

            if family == .systemMedium {
                HStack(spacing: 14) {
                    petAvatar(size: 86)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(entry.snapshot.emoji)
                            Text(entry.snapshot.petName)
                                .font(.headline)
                                .foregroundStyle(.white)
                        }
                        Text(entry.snapshot.statusText)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.82))
                        Text("Tap to play or float on screen")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 4) {
                    petAvatar(size: 74)
                    Text(entry.snapshot.petName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Text(entry.snapshot.statusText)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }
                .padding(8)
            }
        }
        .containerBackground(.clear, for: .widget)
    }

    @ViewBuilder
    private func petAvatar(size: CGFloat) -> some View {
        if let cg = entry.petImage {
            Image(decorative: cg, scale: 1.0)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Text(entry.snapshot.emoji)
                .font(.system(size: size * 0.55))
        }
    }
}

struct PawkeeHomeWidget: Widget {
    let kind = "PawkeeHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PawkeeTimelineProvider()) { entry in
            PawkeeHomeWidgetView(entry: entry)
        }
        .configurationDisplayName("Pawkee Companion")
        .description("Keep your real pet right on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#if canImport(ActivityKit) && os(iOS)
struct PawkeeLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PawkeeActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Text(context.state.emoji)
                    .font(.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.petName)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(context.state.statusText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                }
                Spacer()
                Text(context.state.mood)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.18), in: Capsule())
                    .foregroundStyle(.white)
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 0.14, green: 0.13, blue: 0.24))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.emoji)
                        .font(.title2)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.petName)
                            .font(.headline)
                        Text(context.state.statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.mood)
                        .font(.caption.weight(.semibold))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(value: context.state.energy)
                        .tint(.orange)
                        .padding(.horizontal, 8)
                }
            } compactLeading: {
                Text(context.state.emoji)
            } compactTrailing: {
                Text(context.attributes.petName)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            } minimal: {
                Text(context.state.emoji)
            }
        }
    }
}
#endif

@main
struct PawkeeWidgetBundle: WidgetBundle {
    var body: some Widget {
        PawkeeHomeWidget()
        #if canImport(ActivityKit) && os(iOS)
        PawkeeLiveActivityWidget()
        #endif
    }
}
