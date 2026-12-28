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

    var body: some View {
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
                ? running(title: "Not asleep yet", small: "rings at the latest")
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
                Text(text).font(.footnote).multilineTextAlignment(.center)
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
            Text(small).font(.footnote)
            Button("Stop") { nap.stop() }.padding(.top, 4)
        }
    }
}
