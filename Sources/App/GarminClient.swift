import Foundation

enum GarminError: Error {
    case auth              // входа нет или Garmin его больше не принимает
    case rate              // Garmin ограничивает запросы
    case http(Int)
    case other(String)

    var text: String {
        switch self {
        case .auth: return "Garmin sign-in expired"
        case .rate: return "Garmin is limiting requests"
        case .http(let code): return "Garmin answered \(code)"
        case .other(let message): return message
        }
    }
}

/// Запросы к Garmin Connect от имени вошедшего пользователя. Официального API для личных данных у Garmin нет:
/// приложение ходит по тем же адресам, что и Garmin Connect, с токеном, который Garmin выдал при входе.
/// Токен лежит в tokens/garmin_tokens.json (0600, папка 0700), формат тот же, что у библиотеки garminconnect.
actor GarminClient {
    struct Tokens: Codable {
        var di_token: String?
        var di_refresh_token: String?
        var di_client_id: String?
    }

    static let api = "https://connectapi.garmin.com"
    static let tokenURL = URL(string: "https://diauth.garmin.com/di-oauth2-service/oauth/token")!
    static let ticketGrant = "https://connectapi.garmin.com/di-oauth2-service/oauth/grant/service_ticket"
    /// Garmin выдает токен только известным ему клиентам; пробуем по очереди, как это делает garminconnect.
    static let clientIDs = [
        "GARMIN_CONNECT_MOBILE_ANDROID_DI_2025Q2",
        "GARMIN_CONNECT_MOBILE_ANDROID_DI_2024Q4",
        "GARMIN_CONNECT_MOBILE_ANDROID_DI",
        "GARMIN_CONNECT_MOBILE_IOS_DI",
    ]
    static let headers = [
        "User-Agent": "GCM-Android-5.23",
        "X-Garmin-User-Agent": "com.garmin.android.apps.connectmobile/5.23; ; Google/sdk_gphone64_arm64/google; Android/33; Dalvik/2.1.0",
        "X-Garmin-Paired-App-Version": "10861",
        "X-Garmin-Client-Platform": "Android",
        "X-App-Ver": "10861",
        "X-Lang": "en",
        "X-GCExperience": "GC5",
        "Accept-Language": "en-US,en;q=0.9",
    ]

    static var tokensFile: URL { Store.support.appendingPathComponent("tokens/garmin_tokens.json") }
    static var signedIn: Bool { FileManager.default.fileExists(atPath: tokensFile.path) }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    private var tokens: Tokens

    init() throws {
        guard let bytes = try? Data(contentsOf: Self.tokensFile),
              let tokens = try? JSONDecoder().decode(Tokens.self, from: bytes),
              tokens.di_token != nil else { throw GarminError.auth }
        self.tokens = tokens
    }

    // MARK: - Вход

    /// Меняет одноразовый билет со страницы входа Garmin на токен доступа и токен обновления.
    static func signIn(ticket: String, service: String) async throws {
        guard ticket.hasPrefix("ST-") else { throw GarminError.other("Garmin did not return a sign-in ticket.") }
        for clientID in clientIDs {
            let (data, code) = try await tokenRequest(clientID: clientID, accept: "application/json,text/html;q=0.9,*/*;q=0.8", form: [
                "client_id": clientID,
                "service_ticket": ticket,
                "grant_type": ticketGrant,
                "service_url": service,
            ])
            if code == 429 { throw GarminError.rate }
            guard (200..<300).contains(code),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let access = object["access_token"] as? String,
                  let refresh = object["refresh_token"] as? String else { continue }
            try save(Tokens(di_token: access, di_refresh_token: refresh, di_client_id: claim("client_id", in: access) ?? clientID))
            return
        }
        throw GarminError.auth
    }

    static func signOut() {
        try? FileManager.default.removeItem(at: tokensFile)
    }

    // MARK: - Запросы

    /// GET к API Garmin; пустой ответ (204) — nil. Перед запросом и после 401 токен обновляется.
    func get(_ path: String, query: [String: String] = [:]) async throws -> Any? {
        if expiresSoon { try await refresh() }
        var (data, code) = try await send(path, query)
        if code == 401 {
            try await refresh()
            (data, code) = try await send(path, query)
        }
        switch code {
        case 204: return nil
        case 200..<300: return data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        case 401: throw GarminError.auth
        case 429: throw GarminError.rate
        default: throw GarminError.http(code)
        }
    }

    private func send(_ path: String, _ query: [String: String]) async throws -> (Data, Int) {
        var components = URLComponents(string: Self.api + path)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        for (name, value) in Self.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("Bearer \(tokens.di_token ?? "")", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await Self.perform(request)
    }

    /// Токен доступа живет недолго; за 15 минут до конца берем новый.
    private var expiresSoon: Bool {
        guard let token = tokens.di_token, let text = Self.claim("exp", in: token), let exp = Double(text) else { return false }
        return Date().timeIntervalSince1970 > exp - 900
    }

    private func refresh() async throws {
        guard let refresh = tokens.di_refresh_token, let clientID = tokens.di_client_id else { throw GarminError.auth }
        let (data, code) = try await Self.tokenRequest(clientID: clientID, accept: "application/json", form: [
            "grant_type": "refresh_token",
            "client_id": clientID,
            "refresh_token": refresh,
        ])
        if code == 429 { throw GarminError.rate }
        // 5xx — сбой у Garmin, вход при этом цел; отказ 4xx значит, что токен обновления больше не годится.
        guard code < 500 else { throw GarminError.http(code) }
        guard (200..<300).contains(code),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = object["access_token"] as? String else { throw GarminError.auth }
        tokens.di_token = access
        tokens.di_refresh_token = object["refresh_token"] as? String ?? refresh
        tokens.di_client_id = Self.claim("client_id", in: access) ?? clientID
        try Self.save(tokens)
    }

    // MARK: - Общее

    private static func tokenRequest(clientID: String, accept: String, form: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("Basic " + Data("\(clientID):".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(form.sorted { $0.key < $1.key }.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").utf8)
        return try await perform(request)
    }

    private static func perform(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            // В тексте ошибки сети нет адреса с параметрами: наружу идет только ее описание.
            throw GarminError.other((error as? URLError)?.localizedDescription ?? "No connection to Garmin")
        }
    }

    /// Поле из тела JWT. Подпись не проверяем: токен пришел от Garmin по HTTPS, поле нужно только как подсказка.
    private static func claim(_ name: String, in token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var body = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while body.count % 4 != 0 { body += "=" }
        guard let data = Data(base64Encoded: body),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = object[name] else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func save(_ tokens: Tokens) throws {
        let directory = tokensFile.deletingLastPathComponent()
        try Files.privateDirectory(Store.support)
        try Files.privateDirectory(directory)
        try Files.write(try JSONEncoder().encode(tokens), to: tokensFile, mode: 0o600)
    }
}

enum Files {
    static func privateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    /// Запись через временный файл: виджет и второй процесс не должны прочитать половину.
    static func write(_ data: Data, to url: URL, mode: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".tmp-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: mode]) else {
            throw GarminError.other("Could not write \(url.lastPathComponent)")
        }
        guard rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw GarminError.other("Could not write \(url.lastPathComponent)")
        }
    }

    static func json(_ url: URL) -> Any? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }
}
