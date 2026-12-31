import SwiftUI

@main struct SleepAlarmWatchApp: App {
    @StateObject private var nap = NapSession()
    var body: some Scene {
        WindowGroup { MainView(nap: nap) }
    }
}

private let night = Color(red: 0.23, green: 0.25, blue: 0.62)
private let sun = Color(red: 0.95, green: 0.71, blue: 0.20)

struct MainView: View {
    @ObservedObject var nap: NapSession
    @AppStorage("goalHours") private var goalHours = 8.0
    @AppStorage("latestHours") private var latestHours = 10.0
    @State private var showSettings = UserDefaults.standard.string(forKey: "demo") == "settings"
    @Environment(\.isLuminanceReduced) private var wristDown

    /// With the wrist down, a night or nap shows a black screen. A workout session keeps the app in front,
    /// so watchOS never turns the screen off by itself. An app that opts out of Always On gets a blur with a bright clock.
    private var dark: Bool {
        #if targetEnvironment(simulator)
        if UserDefaults.standard.string(forKey: "demo") == "dark" { return true }
        #endif
        return wristDown && isRunning
    }

    private var isRunning: Bool { nap.phase == .waiting || nap.phase == .asleep }

    /// The system clock is hidden from the start of a run. On the real Watch it stayed when it was hidden
    /// only as the wrist went down (31 Dec 2026, 0.12). `_statusBarHidden` is not documented by Apple.
    var body: some View {
        if isRunning {
            content._statusBarHidden(true)
        } else {
            content
        }
    }

    private var content: some View {
        screen
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) { if isRunning { clock } }
            .overlay { if dark { Color.black.ignoresSafeArea() } }
    }

    /// Our own clock in place of the hidden one, so that he can still see the time at night.
    private var clock: some View {
        TimelineView(.everyMinute) { now in
            Text(now.date, style: .time).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.top, 14)
        .padding(.trailing, 26)
        .ignoresSafeArea()
    }

    @ViewBuilder private var screen: some View {
        switch nap.phase {
        case .ready:
            VStack(spacing: 0) {
                half(hoursText(goalHours), "Night", night, .white) {
                    nap.start(.night(goalHours: goalHours, latestHours: latestHours))
                }
                .focusable()
                .digitalCrownRotation($goalHours, from: 5, through: 10, by: 0.5, sensitivity: .low)
                half("20 min", "Nap", sun, .black) { nap.start(.nap) }
                HStack {
                    Button("Test") { nap.start(.test) }
                    Button("Settings") { showSettings = true }
                }
                .font(.footnote)
                .controlSize(.mini)
                .padding(.horizontal, 24)
                .padding(.vertical, 6)
            }
            .ignoresSafeArea()
            .onChange(of: goalHours) { latestHours = max(latestHours, goalHours + 0.5) }
            .sheet(isPresented: $showSettings) { settings }
        case .waiting:
            nap.sleptMinutes == 0
                ? running(title: "Not asleep yet", small: beforeSleepText)
                : running(title: "Awake, slept \(sleptText)", small: "wakes you")
        case .asleep:
            running(title: "Asleep \(sleptText)", small: "wakes you")
        case .ringing:
            VStack(spacing: 8) {
                Text("Time to get up").font(.footnote)
                Text(Date.now, style: .time).font(.system(size: 40, weight: .bold))
                Button("I'm up") { nap.stop() }.tint(sun)
            }
        case .done(let text):
            VStack(spacing: 8) {
                if nap.sleptMinutes > 0 {
                    Text("You slept").font(.footnote)
                    Text(sleptText).font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                }
                Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("OK") { nap.reset() }
            }
        }
    }

    private var settings: some View {
        List {
            Stepper(value: $goalHours, in: 5...10, step: 0.5) { setting("Sleep goal", goalHours) }
            Stepper(value: $latestHours, in: (goalHours + 0.5)...12, step: 0.5) { setting("Latest alarm", latestHours) }
            Text("The latest alarm counts from the time you tap Night. In light sleep it can ring up to 30 minutes before the goal.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func setting(_ name: String, _ hours: Double) -> some View {
        VStack {
            Text(name).font(.footnote)
            Text(hoursText(hours)).font(.title3.bold())
        }
    }

    private func hoursText(_ hours: Double) -> String {
        let minutes = Int((hours * 2).rounded()) * 30
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60)"
    }

    private var beforeSleepText: String {
        let latest = nap.rule.latest
        return nap.wakeAt < latest
            ? "if you fall asleep now\n(latest \(latest.formatted(date: .omitted, time: .shortened)))"
            : "rings at the latest"
    }

    private var sleptText: String {
        nap.sleptMinutes < 60 ? "\(nap.sleptMinutes) min" : "\(nap.sleptMinutes / 60) h \(nap.sleptMinutes % 60) min"
    }

    private func half(_ big: String, _ small: String, _ back: Color, _ front: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(big).font(.system(size: 30, weight: .bold))
                Text(small).font(.footnote)
            }
            .foregroundStyle(front)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(back)
        }
        .buttonStyle(.plain)
    }

    private func running(title: String, small: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.footnote)
            Text(nap.wakeAt, style: .time).font(.system(size: 38, weight: .bold)).foregroundStyle(Color(red: 0.56, green: 0.58, blue: 1))
            Text(small).font(.footnote).multilineTextAlignment(.center)
            if nap.holdToStop {
                HoldButton(title: "Hold to stop") { nap.stop() }.padding(.top, 4)
            } else {
                Button("Stop") { nap.stop() }.padding(.top, 4)
            }
        }
    }
}

/// Works only after a 2-second press. It fills up while the finger is down, and a short tap does nothing.
/// The time runs in a task, not in a long-press gesture: that one did not fire on the real Watch.
private struct HoldButton: View {
    let title: String
    let action: () -> Void
    @GestureState private var pressing = false  // goes back to false by itself, also when watchOS cancels the touch
    private let seconds = 2.0

    var body: some View {
        Text(title)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(alignment: .leading) {
                Rectangle().fill(.red.opacity(0.7))
                    .scaleEffect(x: pressing ? 1 : 0, anchor: .leading)
                    .animation(.linear(duration: pressing ? seconds : 0.2), value: pressing)
            }
            .background(Color.gray.opacity(0.35))
            .clipShape(Capsule())
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).updating($pressing) { touch, down, _ in
                down = abs(touch.translation.width) < 40 && abs(touch.translation.height) < 25  // a touch that slides away is not a hold
            })
            .task(id: pressing) {
                guard pressing else { return }
                WKInterfaceDevice.current().play(.click)
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                WKInterfaceDevice.current().play(.success)
                action()
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}
