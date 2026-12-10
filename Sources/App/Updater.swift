import AppKit
import CryptoKit

/// Обновления из релизов GitHub. В релизе лежат GarminWidgets.zip и GarminWidgets.zip.sig — подпись архива
/// ключом Ed25519; публичная половина ключа зашита в Info.plist (GWUpdatePublicKey), поэтому подмененный
/// архив не установится. Проверка — после запуска и раз в сутки; ставится само, если это не выключено в меню.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    static let archive = "GarminWidgets.zip"

    /// Найденная, но еще не установленная версия: при выключенной автоустановке ее предлагает меню.
    @Published var available: String?
    @Published var status: String?
    @Published var automatic: Bool = UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "autoUpdate") }
    }

    private let info = Bundle.main.infoDictionary ?? [:]
    private var repo: String { info["GWUpdateRepo"] as? String ?? "" }
    private var publicKey: String { info["GWUpdatePublicKey"] as? String ?? "" }
    var current: String { info["CFBundleShortVersionString"] as? String ?? "0.0.0" }
    private var checking = false
    private var timer: Timer?
    private var pending: (zip: URL, sig: URL)?

    /// Пробная сборка без версии и копия, запущенная из карантина (ее путь временный), сами не обновляются.
    private var updatable: Bool {
        !repo.isEmpty && current != "0.0.0" && !Bundle.main.bundlePath.contains("/AppTranslocation/")
    }

    func start() {
        guard updatable else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { Task { await self.check(manual: false) } }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(manual: false) }
        }
    }

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let assets: [Asset]
    }

    func check(manual: Bool) async {
        guard !checking else { return }
        guard updatable else {
            if manual { status = current == "0.0.0" ? "This is a development build" : "Move the app to Applications to update" }
            return
        }
        checking = true
        defer { checking = false }
        if manual { status = "Checking…" }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let release = try? JSONDecoder().decode(Release.self, from: data) else {
            if manual { status = "Could not check for updates" }
            return
        }
        let version = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard Self.isNewer(version, than: current),
              let zip = release.assets.first(where: { $0.name == Self.archive }),
              let sig = release.assets.first(where: { $0.name == Self.archive + ".sig" }) else {
            if manual { status = "Garmin Widgets \(current) is the latest version" }
            return
        }
        available = version
        pending = (zip.browser_download_url, sig.browser_download_url)
        if automatic || manual { await install() } else { status = nil }
    }

    func install() async {
        guard let pending, let version = available else { return }
        status = "Installing \(version)…"
        do {
            let (archive, _) = try await URLSession.shared.data(from: pending.zip)
            let (signature, _) = try await URLSession.shared.data(from: pending.sig)
            guard let keyData = Data(base64Encoded: publicKey),
                  let sigData = Data(base64Encoded: String(decoding: signature, as: UTF8.self)
                      .trimmingCharacters(in: .whitespacesAndNewlines)),
                  try Curve25519.Signing.PublicKey(rawRepresentation: keyData).isValidSignature(sigData, for: archive)
            else { throw UpdateError("The update's signature does not match. It was not installed.") }

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("garmin-widgets-update-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let archiveURL = dir.appendingPathComponent(Self.archive)
            try archive.write(to: archiveURL)
            try Self.run("/usr/bin/ditto", ["-x", "-k", archiveURL.path, dir.path])
            let newApp = dir.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent)
            guard let bundle = Bundle(url: newApp), bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
                  let unpacked = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
                  Self.isNewer(unpacked, than: current) else {
                throw UpdateError("The downloaded update is not a newer Garmin Widgets.")
            }
            try Self.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", newApp.path])
            Self.replaceAndRelaunch(with: newApp)
        } catch {
            status = "Update failed: \(error.localizedDescription)"
        }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Старое приложение заменяется новым уже после выхода: скрипт ждет завершения процесса. Пути передаются
    /// аргументами, а не вставляются в текст скрипта. Старый процесс виджетов завершаем: он держит прежний код.
    private static func replaceAndRelaunch(with newApp: URL) {
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            /bin/rm -rf "$3.old" && /bin/mv "$3" "$3.old" && /bin/mv "$2" "$3" && /bin/rm -rf "$3.old" || { /bin/mv "$3.old" "$3" 2>/dev/null; }
            /usr/bin/xattr -dr com.apple.quarantine "$3" 2>/dev/null
            /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$3"
            /usr/bin/pkill -x GarminWidgetsExtension 2>/dev/null
            /bin/launchctl kickstart "gui/$(/usr/bin/id -u)/$4" 2>/dev/null || /usr/bin/open "$3"
            """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), newApp.path,
                          Bundle.main.bundleURL.path, Bundle.main.bundleIdentifier ?? ""]
        guard (try? task.run()) != nil else { return }
        NSApp.terminate(nil)
    }

    private static func run(_ tool: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw UpdateError("The update could not be unpacked or its signature is broken.") }
    }

    private struct UpdateError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
