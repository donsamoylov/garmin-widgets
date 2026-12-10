import SwiftUI
import WebKit

/// Вход на настоящей странице Garmin. Почту, пароль и код вводит владелец прямо в форме Garmin,
/// приложение их не видит: ему достается только одноразовый билет, которым Garmin завершает вход.
enum GarminSSO {
    static let service = "https://connect.garmin.com/app"
    static let signIn = URL(string: "https://sso.garmin.com/portal/sso/en-US/sign-in?clientId=GarminConnect&service=\(service)")!

    /// Garmin после входа отправляет на service?ticket=ST-…; дальше страницу не грузим, билет меняем на токен сами.
    static func ticket(in url: URL) -> String? {
        guard url.host == "connect.garmin.com", url.path.hasPrefix("/app") else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        return items?.first { $0.name == "ticket" }?.value.flatMap { $0.hasPrefix("ST-") ? $0 : nil }
    }
}

struct GarminWebView: NSViewRepresentable {
    let reloadToken: Int
    let onTicket: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTicket: onTicket) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()  // куки Garmin после входа не остаются
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: GarminSSO.signIn))
        context.coordinator.loaded = reloadToken
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if context.coordinator.loaded != reloadToken {
            context.coordinator.loaded = reloadToken
            view.load(URLRequest(url: GarminSSO.signIn))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onTicket: (String) -> Void
        var loaded = 0

        init(onTicket: @escaping (String) -> Void) { self.onTicket = onTicket }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url, let ticket = GarminSSO.ticket(in: url) {
                decisionHandler(.cancel)
                onTicket(ticket)
                return
            }
            decisionHandler(.allow)
        }

        // В журнал идет только адрес без параметров: по нему видно, открылась ли страница Garmin.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            NSLog("sign-in page loaded: %@%@", webView.url?.host ?? "?", webView.url?.path ?? "")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            NSLog("sign-in page failed: %@", error.localizedDescription)
        }
    }
}

struct WebSignInView: View {
    @ObservedObject var state: AppState
    @State private var reloadToken = 0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                GarminWebView(reloadToken: reloadToken) { ticket in
                    Task {
                        await state.signIn(ticket: ticket)
                        if !state.signedIn { reloadToken += 1 }  // билет одноразовый, форму открываем заново
                    }
                }
                if state.signingIn {
                    Color.black.opacity(0.55)
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Signing in").foregroundStyle(.white)
                    }
                }
            }
            HStack(spacing: 8) {
                if let error = state.signInError {
                    Text(error).foregroundStyle(.red)
                } else {
                    Text("This is Garmin's own sign-in page. Your password goes to Garmin only.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Reload") { reloadToken += 1 }.controlSize(.small)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 520, height: 680)
    }
}
