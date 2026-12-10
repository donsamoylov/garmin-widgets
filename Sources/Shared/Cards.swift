import SwiftUI

/// Шапка карточки: название, крупное значение, статус, справа пояснение.
struct CardHeader: View {
    let kicker: String
    let value: String
    var unit: String = ""
    var badge: Badge? = nil
    var detail: String? = nil
    var density: Density = .panel
    var sample = false

    var body: some View {
        VStack(alignment: .leading, spacing: density == .small ? 0 : 1) {
            HStack(spacing: 6) {
                Text(kicker.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .kerning(0.6)
                    .foregroundStyle(Palette.dim)
                if sample {
                    Text("SAMPLE")
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Palette.yellow.opacity(0.9), in: Capsule())
                        .foregroundStyle(.black)
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.system(size: density.value, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Palette.text)
                if !unit.isEmpty {
                    Text(unit).font(.system(size: 11)).foregroundStyle(Palette.dim)
                }
                if density != .small, let badge { badgeView(badge) }
                Spacer(minLength: 0)
                if density != .small, let detail {
                    Text(detail)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Palette.dim)
                        .multilineTextAlignment(.trailing)
                        .lineSpacing(1)
                }
            }
            if density == .small, let badge { badgeView(badge) }
        }
        .lineLimit(density == .small ? 1 : 2)
        .minimumScaleFactor(0.8)
    }

    @ViewBuilder private func badgeView(_ badge: Badge) -> some View {
        if !badge.text.isEmpty {
            HStack(spacing: 4) {
                Circle().fill(badge.color).frame(width: 7, height: 7)
                Text(badge.text).font(.system(size: 12, weight: .medium)).foregroundStyle(badge.color)
            }
        }
    }
}

private func sameDay(_ a: Date, _ b: Date?) -> Bool {
    guard let b else { return false }
    return Calendar.current.isDate(a, inSameDayAs: b)
}

private func dayTitle(_ date: Date) -> String {
    date.formatted(.dateTime.day().month(.abbreviated))
}

struct Missing: View {
    let title: String
    var text = "No data for the last 30 days"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundStyle(Palette.dim)
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.dim)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct HRVCard: View {
    let data: GarminData
    var density: Density = .panel
    var selection: Binding<Date?>? = nil

    var body: some View {
        let days = data.hrv?.days ?? []
        let picked = days.first { sameDay($0.day, selection?.wrappedValue) }
        if let day = picked ?? days.last(where: { $0.weekly != nil }) ?? days.last {
            // Среднее за 7 дней Garmin считает не каждый день: если оно не сегодняшнее, дата стоит в заголовке.
            let dated = picked != nil || day.date != days.last?.date
            let night = picked == nil ? days.last(where: { $0.night != nil })?.night : day.night
            VStack(alignment: .leading, spacing: density == .small ? 4 : 8) {
                CardHeader(kicker: dated ? "HRV Status, \(dayTitle(day.day))" : "HRV Status",
                           value: Labels.number(day.weekly), unit: "ms",
                           badge: Labels.hrv(day.status), detail: detail(day, night: night, picked: picked != nil),
                           density: density, sample: data.demo == true)
                HRVChart(days: days, density: density, selection: selection)
                if density == .large || density == .panel {
                    HStack(spacing: 12) {
                        legend("Balanced", Palette.green)
                        legend("Unbalanced", Palette.yellow)
                        legend("Low", Palette.red)
                        Spacer(minLength: 0)
                        Text("line 7d avg, dots nightly").font(.system(size: 10)).foregroundStyle(Palette.dim)
                    }
                }
            }
        } else {
            Missing(title: "HRV Status")
        }
    }

    private func detail(_ day: GarminData.HRVDay, night: Double?, picked: Bool) -> String {
        var lines = ["\(picked ? "Night" : "Last night") \(Labels.number(night)) ms"]
        if let low = day.balancedLow, let high = day.balancedUpper {
            lines.append("Baseline \(Labels.number(low))–\(Labels.number(high)) ms")
        }
        return lines.joined(separator: "\n")
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.7)).frame(width: 9, height: 9)
            Text(text).font(.system(size: 10)).foregroundStyle(Palette.dim)
        }
    }
}

struct AcuteLoadCard: View {
    let data: GarminData
    var density: Density = .panel
    var selection: Binding<Date?>? = nil

    var body: some View {
        let days = data.load?.days ?? []
        let picked = days.first { sameDay($0.day, selection?.wrappedValue) }
        if let day = picked ?? days.last {
            let readiness = data.metric("readiness")?.days ?? []
            // Готовность того же дня; в шапке без выбора — последняя известная.
            let ready = readiness.first { $0.date == day.date } ?? (picked == nil ? readiness.last : nil)
            VStack(alignment: .leading, spacing: density == .small ? 4 : 8) {
                CardHeader(kicker: picked == nil ? "Acute Load" : "Acute Load, \(dayTitle(day.day))",
                           value: Labels.number(day.acute),
                           badge: Labels.acuteLoad(day.status),
                           detail: Self.detail(day, readiness: ready, ratio: false),
                           density: density, sample: data.demo == true)
                AcuteLoadChart(days: days, readiness: readiness, density: density, selection: selection)
                if !readiness.isEmpty, density == .large || density == .panel {
                    HStack(spacing: 10) {
                        Text("Readiness").font(.system(size: 10)).foregroundStyle(Palette.dim)
                        ForEach(Self.levels, id: \.0) { title, color in
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
                                Text(title).font(.system(size: 10)).foregroundStyle(Palette.dim)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        } else {
            Missing(title: "Acute Load")
        }
    }

    /// Уровни готовности в том же порядке и цветах, что и на полосе под графиком.
    static let levels: [(String, Color)] = [
        ("Poor", Palette.red), ("Low", Palette.yellow), ("Moderate", Palette.green),
        ("High", Palette.blue), ("Prime", Palette.purple),
    ]

    /// В шапке помещаются две строки: диапазон и готовность. Отношение нагрузок — когда готовности нет.
    static func detail(_ day: GarminData.LoadDay, readiness: GarminData.MetricDay? = nil, ratio: Bool = true) -> String? {
        var lines: [String] = []
        if let low = day.low, let high = day.high {
            lines.append("Optimal range \(Labels.number(low))–\(Labels.number(high))")
        }
        if let value = day.ratio, ratio || readiness == nil { lines.append("Load ratio \(String(format: "%.1f", value))") }
        if let readiness {
            lines.append("Readiness \(Labels.number(readiness.value)) \(MetricStyle.of("readiness").badge(readiness).text)")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

struct LoadFocusCard: View {
    let data: GarminData
    var density: Density = .panel

    var body: some View {
        if let focus = data.focus {
            VStack(alignment: .leading, spacing: density == .small ? 6 : 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("LOAD FOCUS, 4 WEEKS").font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundStyle(Palette.dim)
                        Spacer(minLength: 0)
                        if density != .small {
                            Text("dashed frame is the optimal range").font(.system(size: 10)).foregroundStyle(Palette.dim)
                        }
                    }
                    if let text = Labels.focus(focus.feedback) {
                        Text(text)
                            .font(.system(size: density == .small ? 13 : 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                LoadFocusBars(focus: focus, density: density)
                if density != .panel { Spacer(minLength: 0) }
            }
        } else {
            Missing(title: "Load Focus")
        }
    }
}

/// Общий виджет нагрузки: текущая нагрузка с оптимальным диапазоном и разбивка по видам.
struct TrainingLoadCard: View {
    let data: GarminData
    var density: Density = .large

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if density == .large {
                AcuteLoadCard(data: data, density: .medium)
                    .frame(maxHeight: .infinity)
            } else if let day = data.load?.days.last {
                CardHeader(kicker: "Acute Load", value: Labels.number(day.acute),
                           badge: Labels.acuteLoad(day.status),
                           detail: AcuteLoadCard.detail(day, readiness: data.metric("readiness")?.days.last, ratio: false),
                           density: .medium, sample: data.demo == true)
            }
            if let focus = data.focus {
                if density == .large, let text = Labels.focus(focus.feedback) {
                    Text("LOAD FOCUS, 4 WEEKS: \(text.uppercased())")
                        .font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundStyle(Palette.dim)
                }
                LoadFocusBars(focus: focus, density: density == .large ? .medium : .small)
            }
        }
    }
}

struct MetricCard: View {
    let data: GarminData
    let key: String
    var density: Density = .panel

    var body: some View {
        let style = MetricStyle.of(key)
        if let metric = data.metric(key), let day = metric.days.last {
            VStack(alignment: .leading, spacing: density == .small ? 4 : 8) {
                CardHeader(kicker: style.title, value: Labels.number(day.value), unit: style.unit,
                           badge: style.badge(day), detail: average(metric),
                           density: density, sample: data.demo == true)
                MetricChart(metric: metric, density: density)
            }
        } else {
            Missing(title: style.title)
        }
    }

    private func average(_ metric: GarminData.Metric) -> String? {
        guard !metric.days.isEmpty else { return nil }
        let mean = metric.days.map(\.value).reduce(0, +) / Double(metric.days.count)
        return "30d avg \(Labels.number(mean))"
    }
}

/// Строка статуса тренировок над карточками панели.
struct StatusLine: View {
    let data: GarminData

    var body: some View {
        HStack(spacing: 10) {
            if let badge = Labels.trainingStatus(data.status?.phrase) {
                HStack(spacing: 5) {
                    Circle().fill(badge.color).frame(width: 8, height: 8)
                    Text(badge.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                }
            }
            if let vo2 = data.status?.vo2max {
                Text("VO2 Max \(Labels.number(vo2))").font(.system(size: 12)).foregroundStyle(Palette.dim)
            }
            Spacer(minLength: 0)
        }
    }
}
