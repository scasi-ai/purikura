import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct PirikuraWidgetBundle: WidgetBundle {
    var body: some Widget {
        PinoHomeWidget()
        BoothLiveActivity()
        if #available(iOSApplicationExtension 18.0, *) {
            BoothCameraControl()
        }
    }
}

private let plum = Color(red: 0.47, green: 0.26, blue: 0.39)

/// Group shoot on the Lock Screen and in the Dynamic Island: countdown to the next timed shot,
/// shots taken, and how many people still need to approve.
struct BoothLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BoothActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "camera.aperture").font(.title).foregroundStyle(plum)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.roomName).font(.headline).lineLimit(1)
                    status(context.state)
                }
                Spacer()
                Text("\(context.state.shotsTaken)/\(context.state.total ?? 4)").font(.title2.weight(.bold)).monospacedDigit()
            }
            .padding()
            .activityBackgroundTint(Color(red: 1, green: 0.96, blue: 0.97).opacity(0.9))
            .activitySystemActionForegroundColor(plum)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.shotsTaken)/\(context.state.total ?? 4)", systemImage: "camera.aperture").font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.waitingFor > 0 {
                        Label("\(context.state.waitingFor)", systemImage: "person.badge.clock")
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        Text(context.attributes.roomName).font(.subheadline.weight(.semibold)).lineLimit(1)
                        status(context.state)
                    }
                }
            } compactLeading: {
                Image(systemName: "camera.aperture").foregroundStyle(plum)
            } compactTrailing: {
                if context.state.phase == .countdown, let next = context.state.nextShotAt, next > .now {
                    Text(timerInterval: Date.now...next, countsDown: true).monospacedDigit().frame(maxWidth: 40)
                } else {
                    Text("\(context.state.shotsTaken)/\(context.state.total ?? 4)").monospacedDigit()
                }
            } minimal: {
                Image(systemName: "camera.aperture").foregroundStyle(plum)
            }
            .keylineTint(plum)
        }
    }

    @ViewBuilder
    private func status(_ state: BoothActivityAttributes.ContentState) -> some View {
        switch state.phase {
        case .countdown:
            if let next = state.nextShotAt, next > .now {
                HStack(spacing: 4) {
                    Text("Next shot in")
                    Text(timerInterval: Date.now...next, countsDown: true).monospacedDigit()
                }
                .font(.subheadline)
            } else {
                Text("Get ready…").font(.subheadline)
            }
        case .shooting:
            Text("Shooting together").font(.subheadline)
        case .waiting:
            Text("Waiting for \(state.waitingFor) to approve").font(.subheadline)
        case .ready:
            Text("Everyone approved — ready to finish").font(.subheadline)
        case .decorating:
            Text("Decorating together").font(.subheadline)
        case .yourTurn:
            Text("Your turn in the booth").font(.subheadline)
        }
    }
}

/// Control Center, Lock Screen and Action button: opens the Pirikura booth camera (iOS 18).
@available(iOSApplicationExtension 18.0, *)
struct BoothCameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mediaglyphics.pirikura.camera") {
            ControlWidgetButton(action: OpenBoothCaptureIntent()) {
                Label("Pirikura booth", systemImage: "camera.aperture")
            }
        }
        .displayName("Pirikura booth")
        .description("Open the photo booth camera.")
    }
}

/// Home Screen and Lock Screen widget: Pino with one-tap Solo, Shoot Together and Postcard (pirikura:// links).
struct PinoHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PinoHome", provider: PinoProvider()) { _ in PinoWidgetView() }
            .configurationDisplayName(Text("widget.pino.title"))
            .description(Text("widget.pino.description"))
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
            .contentMarginsDisabled()
    }
}

struct PinoEntry: TimelineEntry { let date: Date }

struct PinoProvider: TimelineProvider {
    func placeholder(in context: Context) -> PinoEntry { PinoEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (PinoEntry) -> Void) { completion(PinoEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PinoEntry>) -> Void) {
        completion(Timeline(entries: [PinoEntry(date: .now)], policy: .never))
    }
}

struct PinoWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            Image("Pino").resizable().scaledToFill().clipShape(Circle())
                .widgetURL(URL(string: "pirikura://solo"))
                .containerBackground(.clear, for: .widget)
        case .systemMedium:
            HStack(spacing: 10) {
                Image("Pino").resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 18))
                VStack(spacing: 6) {
                    action("widget.solo", "person.fill", "solo")
                    action("widget.together", "person.3.fill", "together")
                    action("widget.postcard", "envelope.fill", "postcard")
                }
            }
            .padding(12)
            .containerBackground(for: .widget) { LinearGradient(colors: [Color(red: 1, green: 0.84, blue: 0.93), Color(red: 0.91, green: 0.83, blue: 1)], startPoint: .topLeading, endPoint: .bottomTrailing) }
        default:
            Image("Pino").resizable().scaledToFill()
                .widgetURL(URL(string: "pirikura://solo"))
                .containerBackground(for: .widget) { Color(red: 1, green: 0.84, blue: 0.93) }
        }
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ route: String) -> some View {
        Link(destination: URL(string: "pirikura://" + route)!) {
            Label(title, systemImage: symbol).font(.caption.weight(.heavy)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.white.opacity(0.75), in: Capsule())
                .foregroundStyle(Color(red: 0.23, green: 0.13, blue: 0.25))
        }
    }
}
