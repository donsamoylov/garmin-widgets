import AppKit

// Код верхнего уровня идет в главном потоке, но компилятору это надо сказать явно.
MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    if arguments.count >= 4, arguments[1] == "--render" {
        exit(Render.run(dataPath: arguments[2], outDir: arguments[3]))
    }

    // Второй экземпляр не нужен: значок в меню уже есть.
    let twins = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    if twins.contains(where: { $0 != NSRunningApplication.current }) {
        // Повторный запуск из Finder или Spotlight просит работающий экземпляр показаться.
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("io.github.donsamoylov.garminwidgets.open"), object: nil, userInfo: nil, deliverImmediately: true)
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
