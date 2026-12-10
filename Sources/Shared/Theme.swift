import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Цвета как в Garmin Connect: зоны HRV и три вида нагрузки.
enum Palette {
    static let background = Color(hex: 0x111214)
    static let card = Color(hex: 0x1B1D21)
    /// Подложка виджета как у виджетов Apple в темной теме (Календарь, Акции): нейтральный серый сверху
    /// уходит в почти черный снизу. Цвета сняты со скриншота рабочего стола.
    static let widget = LinearGradient(colors: [Color(hex: 0x282828), Color(hex: 0x0E0E0E)],
                                       startPoint: .top, endPoint: .bottom)
    static let text = Color.white
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.10)

    static let green = Color(hex: 0x3CCB6C)
    static let yellow = Color(hex: 0xFFC21A)
    static let red = Color(hex: 0xF0483E)
    static let blue = Color(hex: 0x3E9BFF)
    static let purple = Color(hex: 0xA45CF0)
    static let gray = Color(hex: 0x8A8F98)

    static let anaerobic = Color(hex: 0xA45CF0)
    static let highAerobic = Color(hex: 0xFF8A1F)
    static let lowAerobic = Color(hex: 0x35C3F3)
}

struct Badge {
    let text: String
    let color: Color
}

enum Labels {
    static func words(_ raw: String) -> String {
        raw.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
    }

    static func hrv(_ status: String?) -> Badge {
        switch status ?? "" {
        case "BALANCED": return Badge(text: "Balanced", color: Palette.green)
        case "UNBALANCED": return Badge(text: "Unbalanced", color: Palette.yellow)
        case "LOW": return Badge(text: "Low", color: Palette.red)
        case "POOR": return Badge(text: "Poor", color: Palette.red)
        default: return Badge(text: "No status", color: Palette.gray)
        }
    }

    static func acuteLoad(_ status: String?) -> Badge {
        switch status ?? "" {
        case "OPTIMAL": return Badge(text: "Optimal", color: Palette.green)
        case "LOW": return Badge(text: "Low", color: Palette.yellow)
        case "HIGH": return Badge(text: "High", color: Palette.yellow)
        case "VERY_HIGH": return Badge(text: "Very High", color: Palette.red)
        default: return Badge(text: status.map(words) ?? "No status", color: Palette.gray)
        }
    }

    /// «PRODUCTIVE_6» → Productive: хвост с номером — вариант текста подсказки.
    static func trainingStatus(_ phrase: String?) -> Badge? {
        guard let phrase, !phrase.isEmpty else { return nil }
        let parts = phrase.split(separator: "_").filter { Int($0) == nil }
        let name = parts.joined(separator: "_")
        let color: Color
        switch name {
        case "PRODUCTIVE", "PEAKING": color = Palette.green
        case "MAINTAINING": color = Palette.lowAerobic
        case "RECOVERY": color = Palette.blue
        case "UNPRODUCTIVE", "STRAINED": color = Palette.yellow
        case "OVERREACHING": color = Palette.red
        default: color = Palette.gray
        }
        return Badge(text: words(name), color: color)
    }

    static func focus(_ feedback: String?) -> String? {
        guard let feedback, !feedback.isEmpty else { return nil }
        let fixed = feedback
            .replacingOccurrences(of: "AEROBIC_LOW", with: "LOW_AEROBIC")
            .replacingOccurrences(of: "AEROBIC_HIGH", with: "HIGH_AEROBIC")
        return words(fixed.split(separator: "_").filter { Int($0) == nil }.joined(separator: "_"))
    }

    static func number(_ value: Double?) -> String {
        guard let value else { return "–" }
        return String(Int(value.rounded()))
    }
}

/// Как рисовать дневной показатель и какими цветами, пороги как в Garmin Connect.
struct MetricStyle {
    enum Kind { case bars, range, line }

    let title: String
    let unit: String
    let kind: Kind
    let domain: ClosedRange<Double>?
    let badge: (GarminData.MetricDay) -> Badge

    static func of(_ key: String) -> MetricStyle {
        switch key {
        case "readiness":
            return MetricStyle(title: "Training Readiness", unit: "", kind: .bars, domain: 0...100) { day in
                switch day.value {
                case 95...: return Badge(text: "Prime", color: Palette.purple)
                case 75..<95: return Badge(text: "High", color: Palette.blue)
                case 50..<75: return Badge(text: "Moderate", color: Palette.green)
                case 25..<50: return Badge(text: "Low", color: Palette.yellow)
                default: return Badge(text: "Poor", color: Palette.red)
                }
            }
        case "sleep":
            return MetricStyle(title: "Sleep Score", unit: "", kind: .bars, domain: 0...100) { day in
                switch day.value {
                case 90...: return Badge(text: "Excellent", color: Palette.blue)
                case 80..<90: return Badge(text: "Good", color: Palette.green)
                case 60..<80: return Badge(text: "Fair", color: Palette.yellow)
                default: return Badge(text: "Poor", color: Palette.red)
                }
            }
        case "bodyBattery":
            return MetricStyle(title: "Body Battery", unit: "", kind: .range, domain: 0...100) { day in
                Badge(text: day.low.map { "Low \(Labels.number($0))" } ?? "High", color: Palette.blue)
            }
        case "restingHR":
            return MetricStyle(title: "Resting HR", unit: "bpm", kind: .line, domain: nil) { _ in
                Badge(text: "", color: Palette.red)
            }
        case "stress":
            return MetricStyle(title: "Stress", unit: "", kind: .bars, domain: 0...100) { day in
                switch day.value {
                case 76...: return Badge(text: "High", color: Palette.red)
                case 51..<76: return Badge(text: "Medium", color: Palette.highAerobic)
                case 26..<51: return Badge(text: "Low", color: Palette.yellow)
                default: return Badge(text: "Rest", color: Palette.blue)
                }
            }
        default:
            return MetricStyle(title: Labels.words(key), unit: "", kind: .line, domain: nil) { _ in
                Badge(text: "", color: Palette.gray)
            }
        }
    }
}
