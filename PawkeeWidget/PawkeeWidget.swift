import ImageIO
import PawkeeCore
import SwiftUI
import WidgetKit
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
import UIKit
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
            // Edge-to-edge layout — background is supplied via containerBackground so there is ZERO black border!
            if family == .systemMedium {
                HStack(spacing: 14) {
                    petAvatar(size: 92)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(entry.snapshot.emoji)
                            Text(entry.snapshot.petName)
                                .font(.headline)
                                .foregroundStyle(.white)
                        }
                        Text(entry.snapshot.statusText)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.84))
                        Text("Tap to play with your pet")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.58))
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
            } else {
                VStack(spacing: 4) {
                    petAvatar(size: 76)
                    Text(entry.snapshot.petName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Text(entry.snapshot.statusText)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(1)
                }
            }
        }
        .containerBackground(for: .widget) {
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: [
                        Color(red: 0.16, green: 0.13, blue: 0.24),
                        Color(red: 0.28, green: 0.19, blue: 0.30)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Rectangle()
                    .fill(Color(red: 0.48, green: 0.31, blue: 0.19).opacity(0.80))
                    .frame(height: 18)
            }
        }
    }

    @ViewBuilder
    private func petAvatar(size: CGFloat) -> some View {
        if let cg = entry.petImage {
            Image(decorative: cg, scale: 1.0)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            // Crisp built-in Mochi vector badge instead of a dull grey paw
            Canvas { ctx, sz in
                let w = sz.width
                let h = sz.height
                let fur = Color(red: 0.96, green: 0.67, blue: 0.36)
                let belly = Color(red: 1.0, green: 0.94, blue: 0.85)
                let ink = Color(red: 0.22, green: 0.15, blue: 0.10)
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.18, y: h * 0.48, width: w * 0.56, height: h * 0.38)), with: .color(fur))
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.32, y: h * 0.60, width: w * 0.30, height: h * 0.22)), with: .color(belly))
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.36, y: h * 0.22, width: w * 0.44, height: h * 0.40)), with: .color(fur))
                var earL = Path()
                earL.move(to: CGPoint(x: w * 0.38, y: h * 0.34)); earL.addLine(to: CGPoint(x: w * 0.42, y: h * 0.10)); earL.addLine(to: CGPoint(x: w * 0.54, y: h * 0.26)); earL.closeSubpath()
                ctx.fill(earL, with: .color(fur))
                var earR = Path()
                earR.move(to: CGPoint(x: w * 0.60, y: h * 0.26)); earR.addLine(to: CGPoint(x: w * 0.72, y: h * 0.10)); earR.addLine(to: CGPoint(x: w * 0.78, y: h * 0.34)); earR.closeSubpath()
                ctx.fill(earR, with: .color(fur))
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.48, y: h * 0.36, width: w * 0.08, height: h * 0.09)), with: .color(ink))
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.65, y: h * 0.36, width: w * 0.08, height: h * 0.09)), with: .color(ink))
            }
            .frame(width: size, height: size)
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
        .description("Keep your pet right on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#if canImport(ActivityKit) && os(iOS)
struct PawkeeLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PawkeeActivityAttributes.self) { context in
            HStack(spacing: 12) {
                petThumb(context.attributes.thumbnailPNG, fallback: context.state.emoji, size: 40)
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
                    petThumb(context.attributes.thumbnailPNG, fallback: context.state.emoji, size: 36)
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
                petThumb(context.attributes.thumbnailPNG, fallback: context.state.emoji, size: 22)
            } compactTrailing: {
                Text(context.attributes.petName)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            } minimal: {
                petThumb(context.attributes.thumbnailPNG, fallback: context.state.emoji, size: 20)
            }
        }
    }

    @ViewBuilder
    private func petThumb(_ data: Data?, fallback: String, size: CGFloat) -> some View {
        if let data, let uiImg = UIImage(data: data) {
            Image(uiImage: uiImg)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Text(fallback)
                .font(.system(size: size * 0.72))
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
