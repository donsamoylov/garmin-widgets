import Foundation

/// Снимок данных, который пишет fetch/garmin_fetch.py. Читают и приложение, и виджеты.
struct GarminData: Codable {
    var updated: String?
    var demo: Bool?
    var from: String?
    var to: String?
    var hrv: HRV?
    var load: Load?
    var focus: Focus?
    var status: Status?
    var profile: Profile?
    var metrics: [Metric]?
    var errors: [String: String]?

    struct HRV: Codable { var days: [HRVDay] }

    struct HRVDay: Codable, Identifiable {
        var date: String
        var night: Double?
        var weekly: Double?
        var status: String?
        var lowUpper: Double?
        var balancedLow: Double?
        var balancedUpper: Double?
        var feedback: String?
        var id: String { date }
        var day: Date { Day.parse(date) }
    }

    struct Load: Codable { var days: [LoadDay] }

    struct LoadDay: Codable, Identifiable {
        var date: String
        var acute: Double
        var chronic: Double?
        var low: Double?
        var high: Double?
        var ratio: Double?
        var status: String?
        var phrase: String?
        var id: String { date }
        var day: Date { Day.parse(date) }
    }

    struct Focus: Codable {
        var date: String?
        var anaerobic: Part
        var high: Part
        var low: Part
        var feedback: String?

        struct Part: Codable {
            var value: Double?
            var min: Double?
            var max: Double?
        }
    }

    struct Status: Codable {
        var phrase: String?
        var vo2max: Double?
    }

    /// Только возраст и пол: по ним выбираются справочные нормы.
    struct Profile: Codable {
        var age: Int?
        var sex: String?
    }

    struct Metric: Codable, Identifiable {
        var key: String
        var days: [MetricDay]
        var id: String { key }
    }

    struct MetricDay: Codable, Identifiable {
        var date: String
        var value: Double
        var low: Double?
        var level: String?
        var id: String { date }
        var day: Date { Day.parse(date) }
    }

    func metric(_ key: String) -> Metric? { metrics?.first { $0.key == key } }

    var updatedDate: Date? {
        guard let updated else { return nil }
        return ISO8601DateFormatter().date(from: updated)
    }
}

enum Day {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parse(_ text: String) -> Date { formatter.date(from: text) ?? .distantPast }
}

enum Store {
    /// Настоящая домашняя папка: у виджета в песочнице NSHomeDirectory() — это его контейнер.
    static var home: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir))
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static var support: URL { home.appendingPathComponent("Library/Application Support/GarminWidgets") }
    static var dataFile: URL { support.appendingPathComponent("shared/data.json") }

    static func load(_ url: URL = dataFile) -> GarminData? {
        guard let bytes = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(GarminData.self, from: bytes)
    }
}
