import Foundation
import WidgetKit

struct Reply: Sendable {
    var status: String
    var message: String?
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
        signedIn = GarminClient.signedIn
        Sample.installIfNeeded()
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
        let reply = await GarminFetch.run()
        switch reply.status {
        case "ok": message = reply.message
        case "auth":
            signedIn = false
            message = "Garmin sign-in expired. Sign in again."
        case "rate": message = "Garmin is limiting requests. Will retry later."
        default: message = reply.message ?? "Could not load data."
        }
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Вход билетом со страницы Garmin: меняем его на токен и сохраняем.
    func signIn(ticket: String) async {
        signingIn = true
        signInError = nil
        do {
            try await GarminClient.signIn(ticket: ticket, service: GarminSSO.service)
            signingIn = false
            signedIn = true
            message = nil
            onSignedIn?()
            Task { await refresh() }
        } catch {
            signingIn = false
            switch error {
            case GarminError.rate: signInError = "Garmin is limiting sign-ins. Wait a few minutes and try again."
            case GarminError.auth: signInError = "Garmin did not accept this sign-in. Try again."
            default: signInError = (error as? GarminError)?.text ?? "Could not finish the sign-in. Try again."
            }
        }
    }

    func signOut() async {
        // Вместе со входом убираем все, что получено от Garmin, и возвращаем пример данных.
        GarminClient.signOut()
        for name in ["raw", "cache", "shared/data.json", "mfa_state.json"] {
            try? FileManager.default.removeItem(at: Store.support.appendingPathComponent(name))
        }
        signedIn = false
        Sample.install()
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
