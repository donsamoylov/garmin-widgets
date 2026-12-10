import Charts
import SwiftUI

/// Плотность карточки: маленький, средний и большой виджет или панель приложения.
enum Density {
    case small, medium, large, panel

    var axis: Bool { self != .small }
    var point: CGFloat { self == .small ? 12 : self == .medium ? 18 : 26 }
    var value: CGFloat { self == .small ? 26 : self == .medium ? 28 : 32 }
}

private extension View {
    /// Наведение на график выбирает день. В виджетах выбора нет, там привязку не передаем.
    @ViewBuilder func selecting(_ binding: Binding<Date?>?) -> some View {
        if let binding { chartXSelection(value: binding) } else { self }
    }

    /// yFloor — ниже этого значения подписи оси не ставятся: там полоса готовности, а не шкала нагрузки.
    func dayAxis(_ density: Density, from: Date, to: Date, yFloor: Double? = nil) -> some View {
        chartXScale(domain: from...to.addingTimeInterval(86_400))
            .chartXAxis {
                AxisMarks(preset: .aligned, values: .stride(by: .day, count: density == .medium ? 10 : 7)) { _ in
                    AxisGridLine().foregroundStyle(Palette.faint)
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        .foregroundStyle(Palette.dim)
                        .font(.system(size: 9))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { mark in
                    if (mark.as(Double.self) ?? 0) >= (yFloor ?? -.infinity) {
                        AxisGridLine().foregroundStyle(Palette.faint)
                        AxisValueLabel().foregroundStyle(Palette.dim).font(.system(size: 9))
                    }
                }
            }
            .chartXAxis(density.axis ? .visible : .hidden)
            .chartYAxis(density.axis ? .visible : .hidden)
            .chartLegend(.hidden)
    }
}

// MARK: - HRV

/// 30 дней HRV: зоны личной нормы (зеленая), вне нормы (желтые) и низкая (красная),
/// поверх — средняя за 7 дней, точки по статусу дня и ночные значения.
struct HRVChart: View {
    let days: [GarminData.HRVDay]
    var density: Density = .panel
    var selection: Binding<Date?>? = nil

    private var domain: ClosedRange<Double> {
        var values: [Double] = []
        for d in days { values += [d.weekly, d.night, d.lowUpper, d.balancedUpper].compactMap { $0 } }
        guard let low = values.min(), let high = values.max() else { return 0...100 }
        return (low - 6).rounded(.down)...(high + 6).rounded(.up)
    }

    var body: some View {
        let bounds = domain
        Chart {
            ForEach(days) { d in
                if let lowUpper = d.lowUpper, let balancedLow = d.balancedLow, let balancedUpper = d.balancedUpper {
                    zone(d, bounds.lowerBound, lowUpper, "low", Palette.red)
                    zone(d, lowUpper, balancedLow, "below", Palette.yellow)
                    zone(d, balancedLow, balancedUpper, "balanced", Palette.green)
                    zone(d, balancedUpper, bounds.upperBound, "above", Palette.yellow)
                }
            }
            ForEach(days) { d in
                if let night = d.night {
                    PointMark(x: .value("Day", d.day, unit: .day), y: .value("Night", night))
                        .symbolSize(density.point * 0.45)
                        .foregroundStyle(Palette.text.opacity(0.4))
                }
            }
            ForEach(days) { d in
                if let weekly = d.weekly {
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("7d avg", weekly), series: .value("Series", "weekly"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: density == .small ? 1.5 : 2, lineCap: .round))
                        .foregroundStyle(Palette.text)
                }
            }
            ForEach(days) { d in
                if let weekly = d.weekly {
                    PointMark(x: .value("Day", d.day, unit: .day), y: .value("7d avg", weekly))
                        .symbolSize(density.point)
                        .foregroundStyle(Labels.hrv(d.status).color)
                }
            }
            if let picked = selection?.wrappedValue {
                RuleMark(x: .value("Day", picked, unit: .day)).foregroundStyle(Palette.text.opacity(0.35))
            }
        }
        .chartYScale(domain: bounds)
        .dayAxis(density, from: days.first?.day ?? .now, to: days.last?.day ?? .now)
        .selecting(selection)
    }

    private func zone(_ d: GarminData.HRVDay, _ from: Double, _ to: Double, _ name: String, _ color: Color) -> some ChartContent {
        AreaMark(x: .value("Day", d.day, unit: .day),
                 yStart: .value("From", max(from, domain.lowerBound)),
                 yEnd: .value("To", min(to, domain.upperBound)),
                 series: .value("Zone", name))
            .interpolationMethod(.monotone)
            .foregroundStyle(color.opacity(name == "balanced" ? 0.34 : 0.28))
    }
}

// MARK: - Acute load

/// Нагрузка за 30 дней и зеленый оптимальный диапазон вокруг нее.
struct AcuteLoadChart: View {
    let days: [GarminData.LoadDay]
    /// Готовность к тренировке по дням: полоса под графиком, цвет — уровень дня.
    var readiness: [GarminData.MetricDay] = []
    var density: Density = .panel
    var selection: Binding<Date?>? = nil

    private var strip: [GarminData.MetricDay] { density == .small ? [] : readiness }

    /// Высота места под полосу готовности в единицах нагрузки.
    private var band: Double {
        strip.isEmpty ? 0 : (base.upperBound - base.lowerBound) * (density == .medium ? 0.2 : 0.15)
    }

    private var domain: ClosedRange<Double> { (base.lowerBound - band)...base.upperBound }

    private var base: ClosedRange<Double> {
        var values: [Double] = []
        for d in days { values += [d.acute, d.low, d.high].compactMap { $0 } }
        guard let low = values.min(), let high = values.max() else { return 0...100 }
        let pad = max((high - low) * 0.12, 10)
        return max(0, low - pad).rounded(.down)...(high + pad).rounded(.up)
    }

    var body: some View {
        Chart {
            ForEach(days) { d in
                if let low = d.low, let high = d.high {
                    AreaMark(x: .value("Day", d.day, unit: .day), yStart: .value("Low", low), yEnd: .value("High", high),
                             series: .value("Series", "range"))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Palette.green.opacity(0.24))
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("Low", low), series: .value("Series", "low"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(Palette.green.opacity(0.7))
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("High", high), series: .value("Series", "high"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(Palette.green.opacity(0.7))
                }
            }
            ForEach(days) { d in
                LineMark(x: .value("Day", d.day, unit: .day), y: .value("Acute", d.acute), series: .value("Series", "acute"))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: density == .small ? 1.5 : 2, lineCap: .round))
                    .foregroundStyle(Palette.text)
            }
            ForEach(days) { d in
                PointMark(x: .value("Day", d.day, unit: .day), y: .value("Acute", d.acute))
                    .symbolSize(density.point)
                    .foregroundStyle(Labels.acuteLoad(d.status).color)
            }
            ForEach(strip) { r in
                RectangleMark(x: .value("Day", r.day, unit: .day),
                              yStart: .value("Readiness", base.lowerBound - band),
                              yEnd: .value("Readiness", base.lowerBound - band * 0.45),
                              width: .ratio(0.82))
                    .cornerRadius(2)
                    .foregroundStyle(MetricStyle.of("readiness").badge(r).color)
            }
            if let picked = selection?.wrappedValue {
                RuleMark(x: .value("Day", picked, unit: .day)).foregroundStyle(Palette.text.opacity(0.35))
            }
        }
        .chartYScale(domain: domain)
        .dayAxis(density, from: days.first?.day ?? .now, to: days.last?.day ?? .now, yFloor: base.lowerBound)
        .selecting(selection)
    }
}

// MARK: - Load focus

/// Нагрузка за 4 недели по видам: полоса — набрано, рамка — оптимальный диапазон.
struct LoadFocusBars: View {
    let focus: GarminData.Focus
    var density: Density = .panel

    private var rows: [(String, GarminData.Focus.Part, Color)] {
        [("Anaerobic", focus.anaerobic, Palette.anaerobic),
         ("High Aerobic", focus.high, Palette.highAerobic),
         ("Low Aerobic", focus.low, Palette.lowAerobic)]
    }

    private var scale: Double {
        let values = rows.flatMap { [$0.1.value, $0.1.max] }.compactMap { $0 }
        return max((values.max() ?? 1) * 1.06, 1)
    }

    var body: some View {
        let small = density == .small
        VStack(alignment: .leading, spacing: small ? 6 : 9) {
            ForEach(rows, id: \.0) { title, part, color in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(title).font(.system(size: small ? 10 : 11, weight: .medium)).foregroundStyle(Palette.text)
                        Spacer(minLength: 2)
                        Text(Labels.number(part.value))
                            .font(.system(size: small ? 11 : 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(state(part).color)
                        if !small, let low = part.min, let high = part.max {
                            Text("\(Labels.number(low))–\(Labels.number(high))")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(Palette.dim)
                        }
                    }
                    bar(part, color, height: small ? 9 : 12)
                }
            }
        }
    }

    private func state(_ part: GarminData.Focus.Part) -> Badge {
        guard let value = part.value, let low = part.min, let high = part.max else {
            return Badge(text: "", color: Palette.text)
        }
        if value < low { return Badge(text: "Below", color: Palette.yellow) }
        if value > high { return Badge(text: "Above", color: Palette.yellow) }
        return Badge(text: "Optimal", color: Palette.green)
    }

    private func bar(_ part: GarminData.Focus.Part, _ color: Color, height: CGFloat) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            let filled = width * min((part.value ?? 0) / scale, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.faint)
                Capsule().fill(color).frame(width: max(filled, (part.value ?? 0) > 0 ? height : 0))
                if let low = part.min, let high = part.max, high > low {
                    RoundedRectangle(cornerRadius: height / 2)
                        .stroke(Palette.text.opacity(0.9), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                        .frame(width: width * (high - low) / scale)
                        .offset(x: width * low / scale)
                }
            }
        }
        .frame(height: height)
    }
}

// MARK: - Daily metric

/// Дневной показатель за 30 дней: столбики по уровням, диапазон за день или линия.
struct MetricChart: View {
    let metric: GarminData.Metric
    var density: Density = .panel

    var body: some View {
        let style = MetricStyle.of(metric.key)
        Chart {
            ForEach(metric.days) { d in
                switch style.kind {
                case .bars:
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Value", d.value), width: .ratio(0.7))
                        .cornerRadius(1.5)
                        .foregroundStyle(style.badge(d).color)
                case .range:
                    BarMark(x: .value("Day", d.day, unit: .day), yStart: .value("Low", d.low ?? 0), yEnd: .value("High", d.value),
                            width: .ratio(0.6))
                        .cornerRadius(2)
                        .foregroundStyle(style.badge(d).color)
                case .line:
                    LineMark(x: .value("Day", d.day, unit: .day), y: .value("Value", d.value))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .foregroundStyle(style.badge(d).color)
                    PointMark(x: .value("Day", d.day, unit: .day), y: .value("Value", d.value))
                        .symbolSize(density.point * 0.6)
                        .foregroundStyle(style.badge(d).color)
                }
            }
        }
        .chartYScale(domain: style.domain ?? lineDomain)
        .dayAxis(density, from: metric.days.first?.day ?? .now, to: metric.days.last?.day ?? .now)
    }

    private var lineDomain: ClosedRange<Double> {
        let values = metric.days.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...100 }
        return (low - 3).rounded(.down)...(high + 3).rounded(.up)
    }
}
