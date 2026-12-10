import SwiftUI

/// Справочные нормы по возрасту и полу из внешних источников. Числа перенесены из таблиц как есть.
/// Это ориентир по населению, а не оценка Garmin: личные нормы Garmin стоят на самих графиках.
enum Norms {
    /// RMSSD, мс: медиана, 2-й и 98-й процентили.
    /// Tegegne et al., Eur J Prev Cardiol 2020, Table 1 (Lifelines, 84 772 человека, ЭКГ покоя 10 с, днем).
    /// Garmin считает HRV ночью по пульсу с запястья, поэтому сравнение приблизительное.
    private static let hrv: [(ages: ClosedRange<Int>, label: String, women: [Double], men: [Double])] = [
        (13...14, "13–14", [66.5, 17.4, 232.2], [67.4, 12.8, 213.0]),
        (15...19, "15–19", [60.7, 12.4, 225.9], [59.9, 9.8, 213.2]),
        (20...24, "20–24", [52.1, 11.3, 205.5], [47.6, 9.6, 174.0]),
        (25...29, "25–29", [47.5, 11.5, 180.7], [42.3, 10.1, 172.7]),
        (30...34, "30–34", [42.3, 11.5, 161.0], [36.9, 10.2, 140.8]),
        (35...39, "35–39", [37.9, 10.8, 141.9], [32.8, 8.6, 123.8]),
        (40...44, "40–44", [33.9, 9.7, 123.7], [29.0, 8.1, 105.5]),
        (45...49, "45–49", [29.2, 8.3, 109.5], [26.0, 7.1, 95.5]),
        (50...54, "50–54", [26.6, 7.5, 96.3], [23.7, 6.7, 87.5]),
        (55...59, "55–59", [22.5, 6.7, 83.6], [21.0, 5.5, 89.5]),
        (60...64, "60–64", [20.5, 5.5, 79.3], [19.1, 4.8, 86.6]),
        (65...69, "65–69", [17.8, 5.0, 83.0], [17.7, 4.87, 110.5]),
        (70...74, "70–74", [18.3, 5.0, 115.8], [16.0, 4.7, 161.9]),
        (75...130, "75+", [16.1, 3.5, 106.2], [14.9, 3.7, 130.3]),
    ]

    /// VO2 Max, пороги уровней: Fair (40-й процентиль), Good (60), Excellent (80), Superior (95).
    /// Таблица VO2 Max. Standard Ratings из руководства Garmin, данные The Cooper Institute.
    private static let vo2: [(ages: ClosedRange<Int>, label: String, women: [Double], men: [Double])] = [
        (20...29, "20–29", [36.1, 39.5, 43.9, 49.6], [41.7, 45.4, 51.1, 55.4]),
        (30...39, "30–39", [34.4, 37.8, 42.4, 47.4], [40.5, 44.0, 48.3, 54.0]),
        (40...49, "40–49", [33.0, 36.3, 39.7, 45.3], [38.5, 42.4, 46.4, 52.5]),
        (50...59, "50–59", [30.1, 33.0, 36.7, 41.1], [35.6, 39.2, 43.4, 48.9]),
        (60...69, "60–69", [27.5, 30.0, 33.0, 37.8], [32.3, 35.5, 39.5, 45.7]),
        (70...79, "70–79", [25.9, 28.1, 30.9, 36.7], [29.4, 32.3, 36.7, 42.1]),
    ]

    /// Пульс покоя, уд/мин: границы, в которых лежат 95% людей, по полу.
    /// Quer et al., PLOS ONE 2020 (92 457 человек, браслеты Fitbit). Возраст там объясняет мало,
    /// чисел по возрастным группам в статье нет, поэтому норма только по полу.
    private static let restingHR: (women: ClosedRange<Double>, men: ClosedRange<Double>, all: ClosedRange<Double>) =
        (53...82, 50...80, 40...109)

    struct Row: Identifiable {
        let id: String
        let title: String
        let value: String
        let badge: Badge
        let bounds: ClosedRange<Double>
        let logScale: Bool
        let zones: [RangeBar.Zone]
        let tick: Double?
        let marker: Double
        let caption: String
        let source: String
    }

    static func group(_ data: GarminData) -> String? {
        guard let sex = data.profile?.sex, sex == "MALE" || sex == "FEMALE" else { return nil }
        let word = sex == "MALE" ? "Men" : "Women"
        guard let age = data.profile?.age else { return word }
        return "\(word), age \(age)"
    }

    static func rows(_ data: GarminData) -> [Row] {
        guard let sex = data.profile?.sex, sex == "MALE" || sex == "FEMALE" else { return [] }
        let male = sex == "MALE"
        let who = male ? "men" : "women"
        let age = data.profile?.age
        var rows: [Row] = []

        if let age, let bin = hrv.first(where: { $0.ages.contains(age) }),
           let value = data.hrv?.days.last(where: { $0.weekly != nil })?.weekly {
            let ref = male ? bin.men : bin.women
            let (median, low, high) = (ref[0], ref[1], ref[2])
            let badge: Badge = value < low ? Badge(text: "Below range", color: Palette.red)
                : value < median ? Badge(text: "Below median", color: Palette.yellow)
                : value > high ? Badge(text: "Above range", color: Palette.blue)
                : Badge(text: "Above median", color: Palette.green)
            rows.append(Row(
                id: "hrv", title: "HRV, 7d avg", value: "\(Labels.number(value)) ms", badge: badge,
                bounds: low...high, logScale: true,
                zones: [.init(from: low, to: median, color: Palette.yellow.opacity(0.45)),
                        .init(from: median, to: high, color: Palette.green.opacity(0.45))],
                tick: median, marker: value,
                caption: "Median \(Labels.number(median)) ms for \(who) \(bin.label), range \(Labels.number(low))–\(Labels.number(high))",
                source: "HRV: Lifelines cohort, daytime resting ECG"))
        }

        if let value = data.metric("restingHR")?.days.last?.value {
            let typical = male ? restingHR.men : restingHR.women
            let badge: Badge = value < typical.lowerBound ? Badge(text: "Below typical", color: Palette.blue)
                : value > typical.upperBound ? Badge(text: "Above typical", color: Palette.yellow)
                : Badge(text: "Typical", color: Palette.green)
            rows.append(Row(
                id: "rhr", title: "Resting HR", value: "\(Labels.number(value)) bpm", badge: badge,
                bounds: restingHR.all, logScale: false,
                zones: [.init(from: typical.lowerBound, to: typical.upperBound, color: Palette.green.opacity(0.45))],
                tick: nil, marker: value,
                caption: "95% of \(who) are at \(Labels.number(typical.lowerBound))–\(Labels.number(typical.upperBound)) bpm, any age",
                source: "Resting HR: Fitbit cohort, PLOS ONE 2020"))
        }

        if let age, let bin = vo2.first(where: { $0.ages.contains(age) }), let value = data.status?.vo2max {
            let t = male ? bin.men : bin.women
            let (low, high) = (t[0] - 7, t[3] + 6)
            let levels: [(String, Color)] = [("Poor", Palette.red), ("Fair", Palette.yellow), ("Good", Palette.green),
                                             ("Excellent", Palette.blue), ("Superior", Palette.purple)]
            let level = levels[t.filter { value >= $0 }.count]
            let edges = [low] + t + [high]
            rows.append(Row(
                id: "vo2", title: "VO2 Max", value: Labels.number(value), badge: Badge(text: level.0, color: level.1),
                bounds: low...high, logScale: false,
                zones: (0..<5).map { .init(from: edges[$0], to: edges[$0 + 1], color: levels[$0].1.opacity(0.6)) },
                tick: nil, marker: value,
                caption: "For \(who) \(bin.label): good from \(Labels.number(t[1])), excellent from \(Labels.number(t[2])), superior from \(Labels.number(t[3]))",
                source: "VO2 Max: Cooper Institute table from the Garmin manual"))
        }
        return rows
    }
}

/// Шкала: зоны нормы, отметка медианы и точка твоего значения.
struct RangeBar: View {
    struct Zone {
        let from: Double
        let to: Double
        let color: Color
    }

    let bounds: ClosedRange<Double>
    var logScale = false
    var zones: [Zone] = []
    var tick: Double? = nil
    let marker: Double
    var height: CGFloat = 8

    private func position(_ value: Double) -> Double {
        let (a, b, v) = logScale
            ? (log(bounds.lowerBound), log(bounds.upperBound), log(max(value, 0.1)))
            : (bounds.lowerBound, bounds.upperBound, value)
        return min(max((v - a) / (b - a), 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.faint)
                    ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
                        Rectangle().fill(zone.color)
                            .frame(width: max(width * (position(zone.to) - position(zone.from)), 0))
                            .offset(x: width * position(zone.from))
                    }
                }
                .frame(height: height)
                .clipShape(Capsule())
                if let tick {
                    Rectangle().fill(Palette.text.opacity(0.75))
                        .frame(width: 1.5, height: height + 5)
                        .offset(x: width * position(tick) - 0.75)
                }
                Circle().fill(Palette.text)
                    .overlay(Circle().stroke(Palette.background, lineWidth: 2))
                    .frame(width: height + 7, height: height + 7)
                    .offset(x: (width - height - 7) * CGFloat(position(marker)))
            }
            .frame(height: height + 7)
        }
        .frame(height: height + 7)
    }
}

/// Карточка «относительно нормы по возрасту»: HRV, пульс покоя и VO2 Max на шкалах.
struct AgeNormsCard: View {
    let data: GarminData
    var density: Density = .panel

    var body: some View {
        let rows = Norms.rows(data)
        if rows.isEmpty {
            Missing(title: "Age Norms", text: "Needs age and sex from your Garmin profile")
        } else {
            let full = density == .large || density == .panel
            VStack(alignment: .leading, spacing: full ? 12 : 7) {
                HStack(spacing: 6) {
                    Text("AGE NORMS").font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundStyle(Palette.dim)
                    if data.demo == true {
                        Text("SAMPLE").font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Palette.yellow.opacity(0.9), in: Capsule())
                            .foregroundStyle(.black)
                    }
                    Spacer(minLength: 0)
                    if let group = Norms.group(data) {
                        Text(group).font(.system(size: 10)).foregroundStyle(Palette.dim)
                    }
                }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: full ? 5 : 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(row.title).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.text)
                            Spacer(minLength: 2)
                            Text(row.badge.text).font(.system(size: 11, weight: .medium)).foregroundStyle(row.badge.color)
                            Text(row.value).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text)
                        }
                        RangeBar(bounds: row.bounds, logScale: row.logScale, zones: row.zones, tick: row.tick,
                                 marker: row.marker, height: full ? 8 : 6)
                        if full {
                            Text(row.caption).font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.dim)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
                if full {
                    Spacer(minLength: 0)
                    Text("Population reference, not a Garmin rating. " + rows.map(\.source).joined(separator: ". ") + ".")
                        .font(.system(size: 9)).foregroundStyle(Palette.dim.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
