#!/bin/zsh
# Сборка Garmin Widgets: приложение в верхнем меню и виджеты рабочего стола.
#   ./build.sh            — собрать build/Garmin Widgets.app
#   ./build.sh --install  — поставить в ~/Applications, завести окружение Python и автозапуск
set -euo pipefail
cd "${0:A:h}"
NAME="Garmin Widgets"
APP="build/$NAME.app"
EXT="$APP/Contents/PlugIns/GarminWidgetsExtension.appex"
LABEL=io.github.donsamoylov.garminwidgets
AGENT=~/Library/LaunchAgents/$LABEL.plist
SUPPORT=~/Library/Application\ Support/GarminWidgets
TARGET=arm64-apple-macos14

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$EXT/Contents/MacOS"
swiftc -O -target $TARGET Sources/Shared/*.swift Sources/App/*.swift -o "$APP/Contents/MacOS/GarminWidgets"
# Расширение виджетов: точка входа — NSExtensionMain, она сама зовет main из @main.
swiftc -O -target $TARGET -parse-as-library -application-extension -module-name GarminWidgetsExtension \
  Sources/Shared/*.swift Sources/Widget/*.swift \
  -Xlinker -e -Xlinker _NSExtensionMain -o "$EXT/Contents/MacOS/GarminWidgetsExtension"
cp Info.plist "$APP/Contents/Info.plist"
cp Widget-Info.plist "$EXT/Contents/Info.plist"
cp fetch/garmin_fetch.py "$APP/Contents/Resources/garmin_fetch.py"
# Виджет обязан жить в песочнице; читать ему разрешена только папка shared со снимком данных.
codesign --force --timestamp=none --sign - --entitlements Widget.entitlements "$EXT"
codesign --force --timestamp=none --sign - "$APP"
codesign --verify --strict --deep "$APP"

if [[ ${1:-} == --install ]]; then
  mkdir -p "$SUPPORT/shared" && chmod 700 "$SUPPORT"
  if [[ ! -x "$SUPPORT/venv/bin/python" ]]; then
    uv venv --python 3.13 "$SUPPORT/venv"
  fi
  uv pip install --quiet --python "$SUPPORT/venv/bin/python" --upgrade garminconnect
  launchctl bootout gui/$UID/$LABEL 2>/dev/null || true
  pkill -x GarminWidgets 2>/dev/null || true
  # Старый процесс расширения держит прежний набор виджетов, система поднимет новый сама.
  pkill -x GarminWidgetsExtension 2>/dev/null || true
  while pgrep -x GarminWidgets >/dev/null; do sleep 0.1; done
  rm -rf ~/Applications/"$NAME.app"
  mkdir -p ~/Applications
  cp -R "$APP" ~/Applications/
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f ~/Applications/"$NAME.app"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>$HOME/Applications/$NAME.app/Contents/MacOS/GarminWidgets</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
	<key>LimitLoadToSessionType</key>
	<string>Aqua</string>
	<key>ProcessType</key>
	<string>Interactive</string>
</dict>
</plist>
PLIST
  launchctl bootstrap gui/$UID "$AGENT"
  echo "Установлено: ~/Applications/$NAME.app, автозапуск: $AGENT"
fi
