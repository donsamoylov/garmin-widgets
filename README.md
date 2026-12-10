# Garmin Widgets

Mac desktop widgets and a menu bar panel with 30 days of Garmin Connect data:
HRV status with the balanced / unbalanced / low zones, acute load with the
optimal range and training readiness, load focus (anaerobic / high aerobic /
low aerobic), sleep score, Body Battery, resting heart rate, stress, and where
your HRV and resting heart rate sit against population norms for your age and sex.

![Training Load widget](docs/load-large.png)

The screenshots in `docs/` are made from sample data.

## Build

Needs macOS 14 or later, the Xcode command line tools and [uv](https://docs.astral.sh/uv/).

```bash
./build.sh --install
```

This builds the app and the widget extension with `swiftc`, installs
`~/Applications/Garmin Widgets.app`, creates a Python environment in
`~/Library/Application Support/GarminWidgets` and starts the app at login.

## Sign in

Click any widget, or open the app. The sign-in window shows Garmin's own
sign-in page; the password goes to Garmin only. The app keeps the token Garmin
issues in `~/Library/Application Support/GarminWidgets/tokens` (readable by
your user only).

## How it works

- `fetch/garmin_fetch.py` loads the data with the unofficial
  [garminconnect](https://github.com/cyberjunky/python-garminconnect) library
  and writes one snapshot, `shared/data.json`. The panel and the widgets read it.
- `GarminWidgets --render data.json out/` renders the panel and the widgets to
  PNG without launching the app; `garmin_fetch.py demo` writes sample data.

Garmin has no public API for personal data, so this relies on the same
endpoints as Garmin Connect and may stop working when Garmin changes them.
Not affiliated with Garmin.

## Age norms

Population reference, not a Garmin rating. Sources are listed in
`Sources/Shared/Norms.swift`: HRV by age and sex from the Lifelines cohort
(Tegegne et al., 2020), resting heart rate by sex (Quer et al., 2020),
VO2 max by age and sex (Cooper Institute table from the Garmin manual).
