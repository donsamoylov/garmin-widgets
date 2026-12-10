import AppKit
import SwiftUI

/// Снимки панели и виджетов в PNG из файла данных: проверка вида без запуска приложения.
///   GarminWidgets --render data.json out/
@MainActor
enum Render {
    static let small = CGSize(width: 170, height: 170)
    static let medium = CGSize(width: 364, height: 170)
    static let large = CGSize(width: 364, height: 382)

    static func run(dataPath: String, outDir: String) -> Int32 {
        guard let data = Store.load(URL(fileURLWithPath: dataPath)) else {
            FileHandle.standardError.write(Data("cannot read \(dataPath)\n".utf8))
            return 1
        }
        let out = URL(fileURLWithPath: outDir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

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

    private static func widget(_ view: some View, _ size: CGSize) -> some View {
        view
            .padding(16)
            .frame(width: size.width, height: size.height)
            .background(Palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private static func save(_ view: some View, _ dir: URL, _ name: String) {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("cannot render \(name)\n".utf8))
            return
        }
        try? png.write(to: dir.appendingPathComponent("\(name).png"))
    }
}
