import PawkeeCore
import SwiftUI
import WidgetKit
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

struct PawkeeTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: PawkeeWidgetSnapshot
}

struct PawkeeTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> PawkeeTimelineEntry {
        PawkeeTimelineEntry(date: Date(), snapshot: PawkeeWidgetSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (PawkeeTimelineEntry) -> Void) {
        completion(PawkeeTimelineEntry(date: Date(), snapshot: PawkeeWidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PawkeeTimelineEntry>) -> Void) {
        let entry = PawkeeTimelineEntry(date: Date(), snapshot: PawkeeWidgetSnapshot.load())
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
                    Color(red: 0.10, green: 0.13, blue: 0.24),
                    Color(red: 0.20, green: 0.17, blue: 0.34)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 6) {
                Text(entry.snapshot.emoji)
                    .font(.system(size: family == .systemSmall ? 34 : 40))
                Text(entry.snapshot.petName)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(entry.snapshot.statusText)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }
            .padding(10)
        }
        .containerBackground(.clear, for: .widget)
    }
}

struct PawkeeHomeWidget: Widget {
    let kind = "PawkeeHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PawkeeTimelineProvider()) { entry in
            PawkeeHomeWidgetView(entry: entry)
        }
        .configurationDisplayName("Pawkee Companion")
        .description("Keep your real pet right on your Home Screen or Lock Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#if canImport(ActivityKit) && os(iOS)
struct PawkeeLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PawkeeActivityAttributes.self) { context in
            // Lock Screen / Banner Live Activity
            HStack(spacing: 12) {
                Text(context.state.emoji)
                    .font(.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.petName)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(context.state.statusText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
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
            .activityBackgroundTint(Color(red: 0.12, green: 0.14, blue: 0.24))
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
