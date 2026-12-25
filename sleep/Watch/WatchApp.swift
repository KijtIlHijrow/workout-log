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

    var body: some View {
        switch nap.phase {
        case .ready:
            VStack(spacing: 0) {
                half("2 min", "Alarm test", night, .white) { nap.start(name: "alarm test", goal: 3600, latest: 120) }
                half("20 min", "Nap", sun, .black) { nap.start(name: "nap", goal: 20 * 60, latest: 35 * 60) }
            }
            .ignoresSafeArea()
        case .waiting:
            running(title: "Not asleep yet", big: nap.wakeAt.formatted(date: .omitted, time: .shortened), small: "rings at the latest")
        case .asleep:
            running(title: "Asleep \(nap.sleptMinutes) min", big: nap.wakeAt.formatted(date: .omitted, time: .shortened), small: "wakes you")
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

    private func running(title: String, big: String, small: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.footnote)
            Text(big).font(.system(size: 38, weight: .bold)).foregroundStyle(Color(red: 0.56, green: 0.58, blue: 1))
            Text(small).font(.footnote)
            Button("Stop") { nap.stop() }.padding(.top, 4)
        }
    }
}
