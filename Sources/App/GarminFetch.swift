import Foundation

/// Забирает у Garmin последние 30 дней и пишет один снимок shared/data.json, который читают панель и виджеты.
/// Сырые ответы лежат в raw/ (кроме профиля): по ним видно формат, когда Garmin его меняет.
enum GarminFetch {
    static let days = 30
    static var raw: URL { Store.support.appendingPathComponent("raw") }
    static var cache: URL { Store.support.appendingPathComponent("cache/training") }

    static func run() async -> Reply {
        do {
            let client = try GarminClient()
            let errors = try await load(client)
            return Reply(status: "ok", message: errors.isEmpty ? nil : "Some Garmin data did not load: \(errors.keys.sorted().joined(separator: ", "))")
        } catch GarminError.auth {
            return Reply(status: "auth", message: nil)
        } catch GarminError.rate {
            return Reply(status: "rate", message: nil)
        } catch let error as GarminError {
            return Reply(status: "error", message: error.text)
        } catch {
            return Reply(status: "error", message: error.localizedDescription)
        }
    }

    private static func date(_ offset: Int, from today: Date) -> Date {
        Calendar(identifier: .gregorian).date(byAdding: .day, value: offset, to: today) ?? today
    }

    private static func load(_ client: GarminClient) async throws -> [String: String] {
        let today = Calendar(identifier: .gregorian).startOfDay(for: Date())
        let start = date(-(days - 1), from: today)
        let s = Day.formatter.string(from: start), e = Day.formatter.string(from: today)
        var raw: [String: Any] = [:]
        var errors: [String: String] = [:]

        // Один раздел не должен ронять остальные; отказ во входе и ограничение запросов прерывают все.
        func grab(_ name: String, _ work: () async throws -> Any?) async throws {
            do {
                raw[name] = try await work() ?? NSNull()
            } catch GarminError.auth {
                throw GarminError.auth
            } catch GarminError.rate {
                throw GarminError.rate
            } catch {
                errors[name] = String(((error as? GarminError)?.text ?? error.localizedDescription).prefix(300))
            }
        }
        // Дневная статистика отдается не больше чем за 28 дней за запрос: берем кусками и склеиваем.
        func pieces(_ path: String) async throws -> Any? {
            var rows: [Any] = []
            var first = start
            while first <= today {
                let last = min(date(27, from: first), today)
                let part = try await client.get("\(path)/\(Day.formatter.string(from: first))/\(Day.formatter.string(from: last))")
                rows += part as? [Any] ?? []
                first = date(1, from: last)
            }
            return rows
        }

        try await grab("profile") { try await client.get("/userprofile-service/userprofile/user-settings") }
        if Normalize.profile(raw["profile"], today: today) == nil {
            try await grab("profile") {
                let social = try await client.get("/userprofile-service/socialProfile") as? [String: Any]
                guard let name = social?["displayName"] as? String, !name.contains("/") else { return nil }
                return try await client.get("/userprofile-service/userprofile/personal-information/\(name)",
                                            query: ["includeBiometric": "true", "includeVO2Max": "true"])
            }
        }
        try await grab("hrv") { try await client.get("/hrv-service/hrv/daily/\(s)/\(e)") }
        try await grab("training_today") { try await client.get("/metrics-service/metrics/trainingstatus/aggregated/\(e)") }
        if Normalize.focus(raw["training_today"]) == nil {
            try await grab("load_balance") { try await client.get("/metrics-service/metrics/trainingloadbalance/latest/\(e)") }
        }
        try await grab("readiness") { try await client.get("/metrics-service/metrics/trainingreadiness/\(s)/\(e)") }
        try await grab("sleep") { try await client.get("/sleep-service/stats/daily/sleep/score/\(s)/\(e)") }
        try await grab("body_battery") { try await pieces("/usersummary-service/stats/bodybattery/daily") }
        try await grab("heart_rate") { try await pieces("/usersummary-service/stats/heartRate/daily") }
        try await grab("stress") { try await pieces("/usersummary-service/stats/stress/daily") }
        if Normalize.status(raw["training_today"])["vo2max"] == nil {
            try await grab("vo2max") { try await client.get("/metrics-service/metrics/maxmet/latest/\(e)") }
        }

        // Нагрузка по дням: за прошлые дни ответ не меняется, держим в кэше и второй раз не спрашиваем.
        try Files.privateDirectory(cache)
        var trainingDays: [String: Any] = [:]
        let past = (0..<(days - 1)).map { Day.formatter.string(from: date($0, from: start)) }
        let settledBefore = Day.formatter.string(from: date(-1, from: today))
        var missing: [String] = []
        for key in past {
            let file = cache.appendingPathComponent("\(key).json")
            if key < settledBefore, let cached = Files.json(file) { trainingDays[key] = cached } else { missing.append(key) }
        }
        var index = 0
        while index < missing.count {
            let batch = Array(missing[index..<min(index + 4, missing.count)])
            index += 4
            let results = try await withThrowingTaskGroup(of: (String, Any?, String?).self) { group in
                for key in batch {
                    group.addTask {
                        do {
                            var payload = try await client.get("/metrics-service/metrics/trainingstatus/daily/\(key)")
                            if Normalize.loadDay(payload, asked: key) == nil {
                                payload = try await client.get("/metrics-service/metrics/trainingstatus/aggregated/\(key)")
                            }
                            return (key, payload, nil)
                        } catch GarminError.auth {
                            throw GarminError.auth
                        } catch GarminError.rate {
                            throw GarminError.rate
                        } catch {
                            return (key, nil, (error as? GarminError)?.text ?? error.localizedDescription)
                        }
                    }
                }
                var collected: [(String, Any?, String?)] = []
                for try await item in group { collected.append(item) }
                return collected
            }
            for (key, payload, failure) in results {
                if let failure, errors["training_days"] == nil { errors["training_days"] = failure }
                guard let payload else { continue }
                trainingDays[key] = payload
                if key < settledBefore, let bytes = try? JSONSerialization.data(withJSONObject: payload) {
                    try? Files.write(bytes, to: cache.appendingPathComponent("\(key).json"), mode: 0o600)
                }
            }
        }
        if let todayPayload = raw["training_today"], !(todayPayload is NSNull) { trainingDays[e] = todayPayload }
        raw["training_days"] = trainingDays

        try Files.privateDirectory(Self.raw)
        for (name, payload) in raw where name != "profile" {  // в профиле личные данные, на диск идут только возраст и пол
            if let bytes = try? JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed]) {
                try? Files.write(bytes, to: Self.raw.appendingPathComponent("\(name).json"), mode: 0o600)
            }
        }
        let data = Normalize.build(raw, today: today, from: s, to: e, errors: errors)
        let bytes = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
        try Files.write(bytes, to: Store.dataFile, mode: 0o644)
        return errors
    }
}

/// Разбор ответов Garmin в формат снимка. Garmin меняет вложенность, поэтому нужные словари ищутся по ключу.
enum Normalize {
    static func num(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    private static func json(_ value: Double?) -> Any { value.map { $0 as Any } ?? NSNull() }
    private static func json(_ value: String?) -> Any { value.map { $0 as Any } ?? NSNull() }

    /// Все словари внутри ответа, в устойчивом порядке ключей.
    static func walk(_ object: Any?) -> [[String: Any]] {
        if let dictionary = object as? [String: Any] {
            return [dictionary] + dictionary.keys.sorted().flatMap { walk(dictionary[$0]) }
        }
        if let array = object as? [Any] { return array.flatMap { walk($0) } }
        return []
    }

    /// Словарь с непустым ключом; запись основного устройства важнее остальных.
    static func find(_ object: Any?, with key: String) -> [String: Any]? {
        let found = walk(object).filter { $0[key] != nil && !($0[key] is NSNull) }
        return found.first { ($0["primaryTrainingDevice"] as? Bool) == true } ?? found.first
    }

    static func hrv(_ raw: Any?) -> [[String: Any]] {
        var items = raw as? [Any]
        if let dictionary = raw as? [String: Any] {
            items = dictionary["hrvSummaries"] as? [Any]
            if items == nil, let one = dictionary["hrvSummary"] as? [String: Any] { items = [one] }
        }
        var days: [String: [String: Any]] = [:]
        for case let s as [String: Any] in items ?? [] {
            guard let day = s["calendarDate"] as? String else { continue }
            let baseline = s["baseline"] as? [String: Any] ?? [:]
            days[day] = [
                "date": day,
                "night": json(num(s["lastNightAvg"])),
                "weekly": json(num(s["weeklyAvg"])),
                "status": json(s["status"] as? String),
                "lowUpper": json(num(baseline["lowUpper"])),
                "balancedLow": json(num(baseline["balancedLow"])),
                "balancedUpper": json(num(baseline["balancedUpper"])),
                "feedback": json(s["feedbackPhrase"] as? String),
            ]
        }
        return days.keys.sorted().compactMap { days[$0] }
    }

    static func loadDay(_ raw: Any?, asked: String) -> [String: Any]? {
        guard let holder = find(raw, with: "acuteTrainingLoadDTO"),
              let a = holder["acuteTrainingLoadDTO"] as? [String: Any],
              let acute = num(a["dailyTrainingLoadAcute"]) else { return nil }
        return [
            "date": holder["calendarDate"] as? String ?? asked,
            "acute": acute,
            "chronic": json(num(a["dailyTrainingLoadChronic"])),
            "low": json(num(a["minTrainingLoadChronic"])),
            "high": json(num(a["maxTrainingLoadChronic"])),
            "ratio": json(num(a["dailyAcuteChronicWorkloadRatio"])),
            "status": json(a["acwrStatus"] as? String),
            "phrase": json(holder["trainingStatusFeedbackPhrase"] as? String),
        ]
    }

    static func focus(_ raw: Any?) -> [String: Any]? {
        guard let d = find(raw, with: "monthlyLoadAerobicLow") else { return nil }
        func part(_ name: String) -> [String: Any] {
            ["value": json(num(d["monthlyLoad\(name)"])),
             "min": json(num(d["monthlyLoad\(name)TargetMin"])),
             "max": json(num(d["monthlyLoad\(name)TargetMax"]))]
        }
        return [
            "date": json(d["calendarDate"] as? String),
            "anaerobic": part("Anaerobic"),
            "high": part("AerobicHigh"),
            "low": part("AerobicLow"),
            "feedback": json(d["trainingBalanceFeedbackPhrase"] as? String),
        ]
    }

    static func status(_ raw: Any?) -> [String: Any] {
        var result: [String: Any] = [:]
        if let phrase = find(raw, with: "trainingStatusFeedbackPhrase")?["trainingStatusFeedbackPhrase"] as? String {
            result["phrase"] = phrase
        }
        if let holder = find(raw, with: "vo2MaxPreciseValue") ?? find(raw, with: "vo2MaxValue"),
           let value = num(holder["vo2MaxPreciseValue"]) ?? num(holder["vo2MaxValue"]), value > 0 {
            result["vo2max"] = value
        }
        return result
    }

    /// На день несколько пересчетов; как в утреннем отчете, берем утренний, иначе самый ранний.
    static func readiness(_ raw: Any?) -> [[String: Any]] {
        var byDay: [String: [[String: Any]]] = [:]
        for case let e as [String: Any] in raw as? [Any] ?? [] {
            guard let day = e["calendarDate"] as? String, num(e["score"]) != nil else { continue }
            byDay[day, default: []].append(e)
        }
        return byDay.keys.sorted().compactMap { day in
            let entries = (byDay[day] ?? []).sorted { "\($0["timestamp"] ?? "")" < "\($1["timestamp"] ?? "")" }
            guard let e = entries.first(where: { $0["inputContext"] as? String == "AFTER_WAKEUP_RESET" }) ?? entries.first,
                  let score = num(e["score"]) else { return nil }
            return ["date": day, "value": score, "level": json(e["level"] as? String)]
        }
    }

    /// Дневной ряд: [{calendarDate, values: {...}}] или плоские записи; ключ берем первый найденный.
    static func series(_ raw: Any?, _ keys: [String], low lowKeys: [String] = []) -> [[String: Any]] {
        var days: [String: [String: Any]] = [:]
        for case let e as [String: Any] in raw as? [Any] ?? [] {
            var flat = e
            for (key, value) in e["values"] as? [String: Any] ?? [:] { flat[key] = value }
            guard let day = e["calendarDate"] as? String ?? e["date"] as? String,
                  let value = keys.lazy.compactMap({ num(flat[$0]) }).first, value >= 0 else { continue }
            var item: [String: Any] = ["date": day, "value": value]
            if let low = lowKeys.lazy.compactMap({ num(flat[$0]) }).first { item["low"] = low }
            days[day] = item
        }
        return days.keys.sorted().compactMap { days[$0] }
    }

    /// Из профиля нужны только возраст и пол: по ним выбираются справочные нормы.
    static func profile(_ raw: Any?, today: Date) -> [String: Any]? {
        let all = walk(raw)
        let born = all.lazy.compactMap { $0["birthDate"] as? String }.first
        let sex = all.lazy.compactMap { $0["gender"] as? String }.first { $0 == "MALE" || $0 == "FEMALE" }
        var age: Int?
        if let born, born.count >= 10 {
            let birth = Day.parse(String(born.prefix(10)))
            if birth != .distantPast {
                age = Calendar(identifier: .gregorian).dateComponents([.year], from: birth, to: today).year
            }
        }
        if age == nil, sex == nil { return nil }
        return ["age": age.map { $0 as Any } ?? NSNull(), "sex": json(sex)]
    }

    static func build(_ raw: [String: Any], today: Date, from: String, to: String, errors: [String: String]) -> [String: Any] {
        var loadDays: [String: [String: Any]] = [:]
        for (asked, payload) in (raw["training_days"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            if let day = loadDay(payload, asked: asked), let date = day["date"] as? String { loadDays[date] = day }
        }
        var state = status(raw["training_today"])
        if state["vo2max"] == nil, let value = status(raw["vo2max"])["vo2max"] { state["vo2max"] = value }
        let stamp = ISO8601DateFormatter().string(from: Date())
        return [
            "version": 1,
            "updated": stamp,
            "demo": false,
            "from": from,
            "to": to,
            "hrv": ["days": hrv(raw["hrv"])],
            "load": ["days": loadDays.keys.sorted().compactMap { loadDays[$0] }],
            "focus": (focus(raw["training_today"]) ?? focus(raw["load_balance"])).map { $0 as Any } ?? NSNull(),
            "status": state,
            "profile": profile(raw["profile"], today: today).map { $0 as Any } ?? NSNull(),
            "metrics": [
                ["key": "readiness", "days": readiness(raw["readiness"])],
                ["key": "sleep", "days": series(raw["sleep"], ["value", "sleepScore", "overallScore", "score"])],
                ["key": "bodyBattery", "days": series(raw["body_battery"],
                                                      ["highBodyBattery", "high", "maxBodyBattery", "highest"],
                                                      low: ["lowBodyBattery", "low", "minBodyBattery", "lowest"])],
                ["key": "restingHR", "days": series(raw["heart_rate"], ["restingHR", "restingHeartRate", "value"])],
                ["key": "stress", "days": series(raw["stress"], ["overallStressLevel", "avgStressLevel", "value"])],
            ],
            "errors": errors,
        ]
    }
}

/// Пример данных для тех, кто еще не вошел: лежит в приложении, даты сдвигаются так, чтобы последний день был сегодня.
enum Sample {
    static func installIfNeeded() {
        guard !FileManager.default.fileExists(atPath: Store.dataFile.path) else { return }
        install()
    }

    static func install() {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "json"),
              var object = Files.json(url) as? [String: Any], let last = object["to"] as? String else { return }
        let calendar = Calendar(identifier: .gregorian)
        let shift = calendar.dateComponents([.day], from: Day.parse(last), to: calendar.startOfDay(for: Date())).day ?? 0
        object = moved(object, by: shift) as? [String: Any] ?? object
        object["demo"] = true
        object["updated"] = ISO8601DateFormatter().string(from: Date())
        guard let bytes = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        try? Files.privateDirectory(Store.support)
        try? Files.write(bytes, to: Store.dataFile, mode: 0o644)
    }

    private static func moved(_ value: Any, by days: Int) -> Any {
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, item) in dictionary {
                if ["date", "from", "to"].contains(key), let text = item as? String, Day.parse(text) != .distantPast,
                   let shifted = Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: Day.parse(text)) {
                    result[key] = Day.formatter.string(from: shifted)
                } else {
                    result[key] = moved(item, by: days)
                }
            }
            return result
        }
        if let array = value as? [Any] { return array.map { moved($0, by: days) } }
        return value
    }
}
