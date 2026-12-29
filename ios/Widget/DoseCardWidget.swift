import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The dose card on the Lock Screen and in the Dynamic Island.
struct DoseCardWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DoseCard.self) { context in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    words(context)
                    Spacer()
                    Image(systemName: "drop.fill").font(.title2).foregroundStyle(.orange)
                }
                buttons(context.attributes)
            }
            .padding()
            .foregroundStyle(.white)
            .activityBackgroundTint(.black.opacity(0.75))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(context.attributes.logURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { words(context) }
                DynamicIslandExpandedRegion(.bottom) { buttons(context.attributes) }
            } compactLeading: {
                Image(systemName: "drop.fill").foregroundStyle(.orange)
            } compactTrailing: {
                Text(context.attributes.time).monospacedDigit()
            } minimal: {
                Image(systemName: "drop.fill").foregroundStyle(.orange)
            }
            .widgetURL(context.attributes.logURL)
        }
    }

    private func words(_ context: ActivityViewContext<DoseCard>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(context.attributes.text).font(.headline).lineLimit(2)
            Text(context.state.note).font(.subheadline).opacity(0.75)
        }
    }

    private func buttons(_ dose: DoseCard) -> some View {
        HStack(spacing: 8) {
            Link(destination: dose.logURL) { label("Log it", .orange, .black) }
            Button(intent: DoseCardIntent("snooze", dose: dose.id)) { label("In 1 hour", .white.opacity(0.18), .white) }
            Button(intent: DoseCardIntent("skip", dose: dose.id)) { label("Skip", .white.opacity(0.18), .white) }
        }
        .buttonStyle(.plain)
    }

    private func label(_ text: String, _ fill: Color, _ ink: Color) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            .frame(maxWidth: .infinity).padding(.vertical, 9).background(fill, in: Capsule())
    }
}
