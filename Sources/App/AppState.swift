import Foundation
import WidgetKit

struct Reply: Sendable {
    var status: String
    var message: String?
}

/// Запуск загрузчика на Python. Пароль уходит ему только через stdin.
enum Fetcher {
    static func run(_ command: String, input: [String: String]? = nil, timeout: TimeInterval = 180) async -> Reply {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runSync(command, input: input, timeout: timeout))
            }
        }
    }

    private static func runSync(_ command: String, input: [String: String]?, timeout: TimeInterval) -> Reply {
        let python = Store.support.appendingPathComponent("venv/bin/python")
        guard FileManager.default.isExecutableFile(atPath: python.path) else {
            return Reply(status: "error", message: "Python environment is missing. Run ./build.sh --install.")
        }
        guard let script = Bundle.main.url(forResource: "garmin_fetch", withExtension: "py") else {
            return Reply(status: "error", message: "The loader script is missing from the app.")
        }
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        process.executableURL = python
        process.arguments = [script.path, command]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            return Reply(status: "error", message: error.localizedDescription)
        }
        if let input, let bytes = try? JSONSerialization.data(withJSONObject: input) {
            stdin.fileHandleForWriting.write(bytes)
        }
        try? stdin.fileHandleForWriting.close()
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        let line = String(decoding: output, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let status = object["status"] as? String else {
            return Reply(status: "error", message: "No answer from the Garmin loader.")
        }
        return Reply(status: status, message: object["message"] as? String)
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var data: GarminData?
    @Published var signedIn = false
    @Published var busy = false
    @Published var message: String?
    @Published var signInError: String?
    @Published var signingIn = false

    var onSignedIn: (() -> Void)?

    init() {
        signedIn = FileManager.default.fileExists(atPath: Store.support.appendingPathComponent("tokens/garmin_tokens.json").path)
        data = Store.load()
    }

    func reload() { data = Store.load() }

    /// Старше получаса — пора обновить.
    var stale: Bool {
        guard let updated = data?.updatedDate, data?.demo != true else { return true }
        return Date().timeIntervalSince(updated) > 30 * 60
    }

    func refresh() async {
        guard signedIn, !busy else { return }
        busy = true
        defer { busy = false }
        let reply = await Fetcher.run("fetch")
        switch reply.status {
        case "ok": message = nil
        case "auth":
            signedIn = false
            message = "Garmin sign-in expired. Sign in again."
        case "rate": message = "Garmin is limiting requests. Will retry later."
        default: message = reply.message ?? "Could not load data."
        }
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Вход билетом со страницы Garmin: загрузчик меняет его на токен и сохраняет.
    func signIn(ticket: String) async {
        signingIn = true
        signInError = nil
        let reply = await Fetcher.run("ticket", input: ["ticket": ticket, "service": GarminSSO.service])
        signingIn = false
        switch reply.status {
        case "ok":
            signedIn = true
            message = nil
            onSignedIn?()
            Task { await refresh() }
        case "rate": signInError = "Garmin is limiting sign-ins. Wait a few minutes and try again."
        case "auth": signInError = "Garmin did not accept this sign-in. Try again."
        default: signInError = reply.message ?? "Could not finish the sign-in. Try again."
        }
    }

    func signOut() async {
        _ = await Fetcher.run("logout")
        signedIn = false
    }
}
