import SwiftUI

let metricKeys = ["readiness", "sleep", "bodyBattery", "restingHR", "stress"]

private struct CardBox<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Все карточки подряд. Отдельно от прокрутки, чтобы снимать картинкой целиком.
struct DashboardContent: View {
    let data: GarminData
    @State private var hrvPick: Date?
    @State private var loadPick: Date?

    var body: some View {
        VStack(spacing: 10) {
            if data.status?.phrase != nil || data.status?.vo2max != nil {
                StatusLine(data: data).padding(.horizontal, 4)
            }
            if !Norms.rows(data).isEmpty {
                CardBox { AgeNormsCard(data: data) }
            }
            CardBox { HRVCard(data: data, selection: $hrvPick).frame(height: 250) }
            CardBox { AcuteLoadCard(data: data, selection: $loadPick).frame(height: 250) }
            CardBox { LoadFocusCard(data: data) }
            ForEach(metricKeys, id: \.self) { key in
                // Готовность показана в карточке Acute Load; отдельной карточкой — только если нагрузки нет.
                if let metric = data.metric(key), !metric.days.isEmpty,
                   key != "readiness" || (data.load?.days ?? []).isEmpty {
                    CardBox { MetricCard(data: data, key: key).frame(height: 130) }
                }
            }
        }
    }
}

struct Dashboard: View {
    @ObservedObject private var updater = Updater.shared
    @ObservedObject var state: AppState
    var signIn: () -> Void
    var quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 10) {
                    if let text = banner {
                        Text(text)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Palette.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let data = state.data {
                        DashboardContent(data: data)
                    } else {
                        Missing(title: "Garmin", text: state.signedIn ? "Loading the last 30 days" : "Sign in to Garmin Connect to see your charts")
                            .frame(height: 120)
                            .padding(14)
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 440, height: 700)
        .background(Palette.background)
        .preferredColorScheme(.dark)
    }

    private var banner: String? {
        if let message = state.message { return message }
        if state.data?.demo == true { return "Sample data. Sign in to Garmin Connect to see yours." }
        return nil
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Garmin").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Palette.dim)
            }
            Spacer()
            if !state.signedIn {
                Button("Sign in", action: signIn).controlSize(.small)
            } else if state.busy {
                ProgressView().controlSize(.small)
            } else {
                Button { Task { await state.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Refresh")
            }
            Menu {
                if state.signedIn {
                    Button("Sign out") { Task { await state.signOut() } }
                } else {
                    Button("Sign in to Garmin Connect", action: signIn)
                }
                Divider()
                if let version = updater.available {
                    Button("Update to \(version)") { Task { await updater.install() } }
                } else {
                    Button("Check for Updates") { Task { await updater.check(manual: true) } }
                }
                Toggle("Update Automatically", isOn: $updater.automatic)
                Text(updater.status ?? "Version \(updater.current)")
                Divider()
                Button("Quit Garmin Widgets", action: quit)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var subtitle: String {
        guard let data = state.data else { return state.signedIn ? "Signed in" : "Not signed in" }
        if data.demo == true { return "Sample data" }
        guard let updated = data.updatedDate else { return "Last 30 days" }
        return "Last 30 days, updated \(updated.formatted(date: .omitted, time: .shortened))"
    }
}
