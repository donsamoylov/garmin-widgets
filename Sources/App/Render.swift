import AppKit
import SwiftUI

/// Снимки панели и виджетов в PNG из файла данных: проверка вида без запуска приложения.
///   GarminWidgets --render data.json out/
@MainActor
enum Render {
    static let small = CGSize(width: 170, height: 170)
    static let medium = CGSize(width: 364, height: 170)
    static let large = CGSize(width: 364, height: 382)

    static func run(dataPath: String, outDir: String, screenshots: Bool = false) -> Int32 {
        guard var data = Store.load(URL(fileURLWithPath: dataPath)) else {
            FileHandle.standardError.write(Data("cannot read \(dataPath)\n".utf8))
            return 1
        }
        let out = URL(fileURLWithPath: outDir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        if screenshots {
            // Картинки для страницы и README: пример данных без метки SAMPLE.
            data.demo = false
            save(Showcase.desktop(data), out, "screenshot-desktop")
            save(Showcase.social(data), out, "social")
            save(DashboardContent(data: data).padding(12).frame(width: 440).background(Palette.background), out, "screenshot-panel")
            save(widget(HRVCard(data: data, density: .large), large), out, "screenshot-hrv")
            save(widget(TrainingLoadCard(data: data, density: .large), large), out, "screenshot-load")
            save(widget(AgeNormsCard(data: data, density: .large), large), out, "screenshot-norms")
            return 0
        }
        save(DashboardContent(data: data).padding(12).frame(width: 440).background(Palette.background), out, "panel")
        save(widget(AgeNormsCard(data: data, density: .medium), medium), out, "norms-medium")
        save(widget(AgeNormsCard(data: data, density: .large), large), out, "norms-large")
        save(widget(HRVCard(data: data, density: .small), small), out, "hrv-small")
        save(widget(HRVCard(data: data, density: .medium), medium), out, "hrv-medium")
        save(widget(HRVCard(data: data, density: .large), large), out, "hrv-large")
        save(widget(TrainingLoadCard(data: data, density: .medium), medium), out, "load-medium")
        save(widget(TrainingLoadCard(data: data, density: .large), large), out, "load-large")
        save(widget(AcuteLoadCard(data: data, density: .small), small), out, "acute-small")
        save(widget(AcuteLoadCard(data: data, density: .medium), medium), out, "acute-medium")
        save(widget(LoadFocusCard(data: data, density: .small), small), out, "focus-small")
        save(widget(LoadFocusCard(data: data, density: .medium), medium), out, "focus-medium")
        save(widget(MetricCard(data: data, key: "readiness", density: .medium), medium), out, "readiness-medium")
        save(widget(MetricCard(data: data, key: "sleep", density: .small), small), out, "sleep-small")
        save(widget(MetricCard(data: data, key: "bodyBattery", density: .medium), medium), out, "bodybattery-medium")
        return 0
    }

    static func widget(_ view: some View, _ size: CGSize) -> some View {
        view
            .padding(16)
            .frame(width: size.width, height: size.height)
            .background(Palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private static func save(_ view: some View, _ dir: URL, _ name: String) {
        // Подписи осей — как в английском интерфейсе: «1,000», а не по языку системы.
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark).environment(\.locale, Locale(identifier: "en_US")))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("cannot render \(name)\n".utf8))
            return
        }
        try? png.write(to: dir.appendingPathComponent("\(name).png"))
    }
}

/// Сцены для скриншотов: виджеты на рабочем столе и картинка для соцсетей 1200×630.
@MainActor
enum Showcase {
    private static var wallpaper: some View {
        LinearGradient(colors: [Color(red: 0.16, green: 0.20, blue: 0.36), Color(red: 0.36, green: 0.22, blue: 0.40),
                                Color(red: 0.12, green: 0.14, blue: 0.22)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static func shadowed(_ view: some View) -> some View {
        view.shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    static func desktop(_ data: GarminData) -> some View {
        let gap: CGFloat = 18
        return HStack(alignment: .top, spacing: gap) {
            VStack(spacing: gap) {
                shadowed(Render.widget(HRVCard(data: data, density: .large), Render.large))
                shadowed(Render.widget(AgeNormsCard(data: data, density: .medium), Render.medium))
            }
            VStack(spacing: gap) {
                shadowed(Render.widget(TrainingLoadCard(data: data, density: .large), Render.large))
                shadowed(Render.widget(MetricCard(data: data, key: "bodyBattery", density: .medium), Render.medium))
            }
            VStack(spacing: gap) {
                HStack(spacing: gap - 6) {
                    shadowed(Render.widget(MetricCard(data: data, key: "sleep", density: .small), Render.small))
                    shadowed(Render.widget(MetricCard(data: data, key: "stress", density: .small), Render.small))
                }
                shadowed(Render.widget(MetricCard(data: data, key: "readiness", density: .medium), Render.medium))
                shadowed(Render.widget(MetricCard(data: data, key: "restingHR", density: .medium), Render.medium))
            }
        }
        .padding(.horizontal, 70)
        .padding(.vertical, 60)
        .background(wallpaper)
    }

    static func social(_ data: GarminData) -> some View {
        HStack(spacing: 44) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Garmin Widgets").font(.system(size: 54, weight: .bold)).foregroundStyle(.white)
                Text("HRV status, training load, readiness, sleep and stress from Garmin Connect, as Mac desktop widgets.")
                    .font(.system(size: 26)).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                Text("Free / open source / macOS 14 or later").font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            }
            .frame(width: 560, alignment: .leading)
            shadowed(Render.widget(HRVCard(data: data, density: .large), Render.large))
        }
        .frame(width: 1200, height: 630)
        .background(wallpaper)
    }
}
