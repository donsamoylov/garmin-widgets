# Garmin Widgets for Mac

Free Mac app that puts your Garmin Connect data on the desktop as native macOS widgets:
HRV status with balanced / unbalanced / low zones, acute training load with the optimal
range and training readiness, load focus (anaerobic / high aerobic / low aerobic), sleep
score, Body Battery, stress and resting heart rate for the last 30 days, and where your
HRV, resting heart rate and VO2 max sit against population norms for your age and sex.

**[Download for Mac](https://github.com/donsamoylov/garmin-widgets/releases/latest/download/GarminWidgets.zip)** /
[Website](https://donsamoylov.github.io/garmin-widgets/) / [По-русски](#по-русски)

![Garmin Widgets on the Mac desktop](docs/screenshot-desktop.jpg)

Unofficial, not affiliated with Garmin. Screenshots show sample data.

## Install

1. Download `GarminWidgets.zip` and move **Garmin Widgets** to Applications.
2. Open it. The app is free and not notarized by Apple, so macOS asks first: open
   **System Settings → Privacy & Security** and click **Open Anyway**.
3. Sign in to Garmin Connect in the window that opens. It is Garmin's own sign-in page;
   your password goes to Garmin only.
4. Right-click the desktop, choose **Edit Widgets**, find **Garmin Widgets** and drag the
   widgets you like to the desktop. Click any widget to open the panel with all charts.

Needs macOS 14 or later, Apple Silicon or Intel. The app starts at login and updates itself:
each new version is checked against an Ed25519 signature before it replaces the app.
Automatic updates can be turned off in the panel menu.

## Privacy

- The sign-in window shows Garmin's own page; the app never sees your password, only the
  one-time ticket Garmin returns after sign-in, which it exchanges for a token.
- The token is stored in `~/Library/Application Support/GarminWidgets/tokens`, readable by
  your user only. Sign out in the panel menu removes it together with all downloaded data.
- Data goes straight from Garmin to your Mac. There is no server in between and no analytics.

Garmin has no public API for personal data, so the app uses the same endpoints as Garmin
Connect (the requests follow [python-garminconnect](https://github.com/cyberjunky/python-garminconnect))
and may stop working when Garmin changes them.

## Build

Needs the Xcode command line tools.

```bash
./build.sh --install
```

builds the app and the widget extension with `swiftc` (no Xcode project), installs
`~/Applications/Garmin Widgets.app` and starts it at login.

- `GarminWidgets --render data.json out/` renders the panel and the widgets to PNG without
  launching the app; `--screenshots` makes the pictures in `docs/` from `Resources/sample.json`.
- `GarminWidgets --fetch` loads the data with the saved sign-in and prints the result.
- Releases: `tools/release.sh 1.0.1` builds both architectures, signs the archive for
  automatic updates and publishes a GitHub release.

## Age norms

Population reference, not a Garmin rating. Sources are listed in `Sources/Shared/Norms.swift`:
HRV by age and sex from the Lifelines cohort (Tegegne et al., 2020), resting heart rate by sex
(Quer et al., 2020), VO2 max by age and sex (Cooper Institute table from the Garmin manual).

## По-русски

Бесплатное приложение для Mac выводит данные Garmin Connect на рабочий стол виджетами:
статус HRV с зонами, острая нагрузка с оптимальным диапазоном и готовностью к тренировке,
фокус нагрузки (анаэробная / высокая аэробная / низкая аэробная), оценка сна, Body Battery,
стресс и пульс покоя за 30 дней, а еще нормы HRV, пульса покоя и VO2 max для вашего возраста и пола.

[Скачать для Mac](https://github.com/donsamoylov/garmin-widgets/releases/latest/download/GarminWidgets.zip) /
[Страница на русском](https://donsamoylov.github.io/garmin-widgets/ru/)

Установка: перенесите **Garmin Widgets** в Программы и откройте; macOS спросит разрешение —
**Системные настройки → Конфиденциальность и безопасность → Все равно открыть**. Войдите
в Garmin Connect на странице самого Garmin, затем правый клик по рабочему столу,
**Изменить виджеты**, найдите **Garmin Widgets**. Приложение обновляется само.

Неофициальное, не связано с Garmin.

## License

[MIT](LICENSE). Garmin and Garmin Connect are trademarks of Garmin Ltd. or its subsidiaries.
