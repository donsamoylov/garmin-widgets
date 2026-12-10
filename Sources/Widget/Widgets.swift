import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let data: GarminData?
}

/// Виджет сам в сеть не ходит: читает снимок, который обновляет приложение.
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, data: Store.load()) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, data: Store.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: .now, data: Store.load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

struct Frame<Content: View>: View {
    let entry: Entry
    @ViewBuilder var content: (GarminData, Density) -> Content
    @Environment(\.widgetFamily) private var family

    private var density: Density {
        switch family {
        case .systemSmall: return .small
        case .systemMedium: return .medium
        default: return .large
        }
    }

    var body: some View {
        Group {
            if let data = entry.data {
                content(data, density)
            } else {
                Missing(title: "Garmin", text: "Open Garmin Widgets and sign in")
            }
        }
        .widgetURL(URL(string: "garminwidgets://open"))
        // Свой цвет фона macOS 26 высветляет стеклом: даже черный выходит серым (#525252 сверху).
        // Системный фон рисуется как у виджетов Apple. Тема темная всегда: текст и графики белые,
        // в светлой теме системный фон стал бы белым.
        .containerBackground(.background, for: .widget)
        .environment(\.colorScheme, .dark)
    }
}

struct HRVWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "hrv", provider: Provider()) { entry in
            Frame(entry: entry) { data, density in HRVCard(data: data, density: density) }
        }
        .configurationDisplayName("HRV Status")
        .description("7-day HRV average for the last 30 days over your balanced, unbalanced and low zones.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TrainingLoadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "training-load", provider: Provider()) { entry in
            Frame(entry: entry) { data, density in TrainingLoadCard(data: data, density: density) }
        }
        .configurationDisplayName("Training Load")
        .description("Acute load with its optimal range, split into anaerobic, high aerobic and low aerobic.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct AcuteLoadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "acute-load", provider: Provider()) { entry in
            Frame(entry: entry) { data, density in AcuteLoadCard(data: data, density: density) }
        }
        .configurationDisplayName("Acute Load")
        .description("Acute load for the last 30 days inside its optimal range.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct LoadFocusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "load-focus", provider: Provider()) { entry in
            Frame(entry: entry) { data, density in LoadFocusCard(data: data, density: density) }
        }
        .configurationDisplayName("Load Focus")
        .description("Four-week load by type against the optimal range of each.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct AgeNormsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "age-norms", provider: Provider()) { entry in
            Frame(entry: entry) { data, density in AgeNormsCard(data: data, density: density) }
        }
        .configurationDisplayName("Age Norms")
        .description("HRV, resting heart rate and VO2 Max against reference ranges for your age and sex.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

protocol MetricKind {
    static var key: String { get }
    static var about: String { get }
}

enum Readiness: MetricKind {
    static let key = "readiness"
    static let about = "Morning training readiness for the last 30 days."
}

enum Sleep: MetricKind {
    static let key = "sleep"
    static let about = "Sleep score for the last 30 nights."
}

enum BodyBattery: MetricKind {
    static let key = "bodyBattery"
    static let about = "Daily Body Battery low and high for the last 30 days."
}

enum RestingHR: MetricKind {
    static let key = "restingHR"
    static let about = "Resting heart rate for the last 30 days."
}

enum Stress: MetricKind {
    static let key = "stress"
    static let about = "Average daily stress for the last 30 days."
}

struct MetricWidget<Kind: MetricKind>: Widget {
    init() {}

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "metric-\(Kind.key)", provider: Provider()) { entry in
            Frame(entry: entry) { data, density in MetricCard(data: data, key: Kind.key, density: density) }
        }
        .configurationDisplayName(MetricStyle.of(Kind.key).title)
        .description(Kind.about)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct GarminWidgetBundle: WidgetBundle {
    var body: some Widget {
        HRVWidget()
        AgeNormsWidget()
        TrainingLoadWidget()
        AcuteLoadWidget()
        LoadFocusWidget()
        MetricWidget<Readiness>()
        MetricWidget<Sleep>()
        MetricWidget<BodyBattery>()
        MetricWidget<RestingHR>()
        MetricWidget<Stress>()
    }
}
