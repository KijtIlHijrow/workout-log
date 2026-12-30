import SwiftUI

private let awake = Color(red: 0.95, green: 0.95, blue: 0.96)
private let restless = Color(red: 0.91, green: 0.58, blue: 0.35)
private let calm = Color(red: 0.25, green: 0.62, blue: 0.68)
private let asleep = Color(red: 0.56, green: 0.58, blue: 1)
private let sun = Color(red: 0.95, green: 0.71, blue: 0.20)

/// One night: the ring and times at the top, then the curve, the tiles and the story.
struct JournalView: View {
    let night: NightLog
    let showRaw: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                VStack(alignment: .leading, spacing: 24) {
                    VStack(spacing: 12) {
                        SleepCurve(night: night).frame(height: 190)
                        legend
                    }
                    tiles
                    story
                    Button("Show the raw log", action: showRaw)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(.horizontal)
            }
        }
        .defaultScrollAnchor(UserDefaults.standard.string(forKey: "demo") == "story" ? .bottom : .top)
        .background(.black)
    }

    private var header: some View {
        HStack(spacing: 28) {
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 4)
                Circle().trim(from: 0, to: min(1, night.share))
                    .stroke(restless, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int(night.share * 100))%").font(.system(size: 38, weight: .semibold))
                    Text("of \(goalText) goal").font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: 144, height: 144)
            VStack(alignment: .leading, spacing: 16) {
                total(night.slept, "Time asleep")
                total(night.inBed, "In bed")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 28)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.32, green: 0.27, blue: 0.37), Color(red: 0.28, green: 0.33, blue: 0.38)],
                               startPoint: .leading, endPoint: .trailing)
                RadialGradient(colors: [Color(red: 0.56, green: 0.29, blue: 0.27), .clear],
                               center: .bottomLeading, startRadius: 0, endRadius: 330)
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 40, bottomTrailingRadius: 40))
            .padding(.top, -500)  // also behind the title bar, and when he pulls the page down
        }
    }

    private var goalText: String {
        night.goal.truncatingRemainder(dividingBy: 3600) == 0 ? "\(Int(night.goal / 3600)) h" : NightLog.duration(night.goal)
    }

    private func total(_ seconds: TimeInterval, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(NightLog.duration(seconds)).font(.title.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(name).font(.subheadline).foregroundStyle(.white.opacity(0.8))
        }
    }

    private var legend: some View {
        HStack(spacing: 20) {
            ForEach([("Awake", awake), ("Restless", restless), ("Calm", calm)], id: \.0) { name, color in
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 10, height: 10)
                    Text(name).font(.subheadline)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(spacing: 10), GridItem()], spacing: 10) {
            tile("Went to bed", "moon.fill", night.clock(night.start))
            tile(night.alarm == nil ? "Ended" : "Alarm", "alarm.fill", night.clock(night.alarm?.at ?? night.end))
            tile("Asleep after", "zzz", NightLog.duration(night.asleepAfter))
            tile("Awake after that", "eye.fill", NightLog.duration(night.awakeAfterFirstSleep))
            tile("Longest sleep", "bed.double.fill", NightLog.duration(night.longestSleep))
            tile("Average pulse", "heart.fill", night.averagePulse.map(String.init) ?? "--")
        }
    }

    private func tile(_ name: String, _ icon: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Label(value, systemImage: icon).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(white: 0.07), in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color(white: 0.2)) }
        .accessibilityElement(children: .combine)
    }

    private var story: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(night.headline).font(.title2.bold()).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            ForEach(Array(night.events.enumerated()), id: \.offset) { _, event in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(night.clock(event.at)).monospacedDigit().foregroundStyle(.secondary)
                    Circle().fill(color(event.kind)).frame(width: 11, height: 11)
                    Text(event.text)
                }
                .accessibilityElement(children: .combine)
            }
            if night.shortWakes > 0 {
                Text("and \(night.shortWakes) short wake-up\(night.shortWakes == 1 ? "" : "s") under 5 minutes")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func color(_ kind: NightLog.Event.Kind) -> Color {
        switch kind {
        case .start: .gray
        case .asleep: asleep
        case .awake: sun
        case .end: .green
        }
    }
}

private struct SleepCurve: View {
    let night: NightLog
    private let axis = 24.0

    var body: some View {
        Canvas { context, size in
            let (top, bottom) = (4.0, size.height - axis - 6)
            let points = night.curve.map { CGPoint(x: $0.x * size.width, y: bottom - $0.level * (bottom - top)) }
            if let first = points.first {
                var line = Path()
                line.move(to: first)
                for (from, to) in zip(points, points.dropFirst()) {
                    let middle = (from.x + to.x) / 2
                    line.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
                }
                let colors = Gradient(stops: [.init(color: awake, location: 0.25), .init(color: restless, location: 0.45),
                                              .init(color: restless, location: 0.62), .init(color: calm, location: 0.78)])
                context.stroke(line, with: .linearGradient(colors, startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom)),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            let y = size.height - axis / 2
            context.draw(label(night.clock(night.start), .primary), at: CGPoint(x: 0, y: y), anchor: .leading)
            context.draw(label(night.clock(night.end), .primary), at: CGPoint(x: size.width, y: y), anchor: .trailing)
            for hour in fullHours {
                let x = hour.timeIntervalSince(night.start) / night.inBed * size.width
                guard x > 62, x < size.width - 62 else { continue }  // room for the start and end times
                context.draw(label(String(night.clock(hour).prefix(2)), .secondary), at: CGPoint(x: x, y: y))
            }
        }
        .accessibilityLabel("Sleep curve: awake at the top, calm sleep at the bottom")
    }

    private func label(_ text: String, _ color: Color) -> Text { Text(text).font(.footnote).foregroundStyle(color) }

    private var fullHours: [Date] {
        let shift = TimeInterval(night.zone.secondsFromGMT())
        let first = (((night.start.timeIntervalSince1970 + shift) / 3600).rounded(.up)) * 3600 - shift
        return stride(from: first, through: night.end.timeIntervalSince1970, by: 3600).map(Date.init(timeIntervalSince1970:))
    }
}
