import ActivityKit
import AlarmKit
import SwiftUI
import WidgetKit

/// Lock Screen and Dynamic Island countdown for the rest timer.
@main
struct RestWidgetBundle: WidgetBundle {
    var body: some Widget {
        RestActivity()
        DoseCardWidget()
    }
}

struct RestActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<RestMetadata>.self) { context in
            HStack {
                Label("Rest", systemImage: "timer").font(.headline)
                Spacer()
                remaining(context.state).font(.title.monospacedDigit().bold())
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("Rest", systemImage: "timer") }
                DynamicIslandExpandedRegion(.trailing) { remaining(context.state).monospacedDigit() }
            } compactLeading: {
                Image(systemName: "timer")
            } compactTrailing: {
                remaining(context.state).monospacedDigit().frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "timer")
            }
        }
    }

    @ViewBuilder func remaining(_ state: AlarmPresentationState) -> some View {
        switch state.mode {
        case .countdown(let c):
            Text(timerInterval: Date.now...c.fireDate, countsDown: true)
        default:
            Text("0:00")
        }
    }
}
