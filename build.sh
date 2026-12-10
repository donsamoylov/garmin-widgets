#!/bin/zsh
# Сборка Garmin Widgets: приложение в верхнем меню и виджеты рабочего стола. Нужны только Command Line Tools.
#   ./build.sh            — собрать build/Garmin Widgets.app
#   ./build.sh --install  — поставить в ~/Applications и в автозапуск
#   ./build.sh --zip      — упаковать build/GarminWidgets.zip для релиза
# Переменные: VERSION (1.2.0; без нее 0.0.0 — пробная сборка, сама не обновляется), BUILD (номер сборки).
set -euo pipefail
cd "${0:A:h}"
VERSION=${VERSION:-0.0.0}
BUILD=${BUILD:-0}
NAME="Garmin Widgets"
APP="build/$NAME.app"
EXT="$APP/Contents/PlugIns/GarminWidgetsExtension.appex"
LABEL=io.github.donsamoylov.garminwidgets
AGENT=~/Library/LaunchAgents/$LABEL.plist
SUPPORT=~/Library/Application\ Support/GarminWidgets
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$EXT/Contents/MacOS" build/AppIcon.iconset
# Универсальная сборка: Apple Silicon и Intel.
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos14 Sources/Shared/*.swift Sources/App/*.swift -o build/app-$arch
  # Расширение виджетов: точка входа — NSExtensionMain, она сама зовет main из @main.
  swiftc -O -target $arch-apple-macos14 -parse-as-library -application-extension -module-name GarminWidgetsExtension \
    Sources/Shared/*.swift Sources/Widget/*.swift -Xlinker -e -Xlinker _NSExtensionMain -o build/ext-$arch
done
lipo -create build/app-arm64 build/app-x86_64 -output "$APP/Contents/MacOS/GarminWidgets"
lipo -create build/ext-arm64 build/ext-x86_64 -output "$EXT/Contents/MacOS/GarminWidgetsExtension"
rm build/app-* build/ext-*

swift tools/make_icon.swift build/AppIcon.iconset >/dev/null
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset
sed "s/__VERSION__/$VERSION/; s/__BUILD__/$BUILD/" Info.plist > "$APP/Contents/Info.plist"
sed "s/__VERSION__/$VERSION/; s/__BUILD__/$BUILD/" Widget-Info.plist > "$EXT/Contents/Info.plist"
cp Resources/sample.json "$APP/Contents/Resources/sample.json"
# Виджет обязан жить в песочнице; читать ему разрешена только папка shared со снимком данных.
# Подпись ad-hoc: сертификата разработчика Apple у проекта нет.
codesign --force --timestamp=none --sign - --entitlements Widget.entitlements "$EXT"
codesign --force --timestamp=none --sign - "$APP"
codesign --verify --strict --deep "$APP"
# Копия в build/ не должна числиться у macOS отдельным приложением — иначе клик по виджету может уйти ей.
$LSREGISTER -u "$PWD/$APP" 2>/dev/null || true

if [[ ${1:-} == --zip ]]; then
  ditto -c -k --keepParent "$APP" build/GarminWidgets.zip
  echo "Архив: build/GarminWidgets.zip"
fi

if [[ ${1:-} == --install ]]; then
  mkdir -p "$SUPPORT/shared" && chmod 700 "$SUPPORT"
  launchctl bootout gui/$UID/$LABEL 2>/dev/null || true
  pkill -x GarminWidgets 2>/dev/null || true
  # Старый процесс расширения держит прежний набор виджетов, система поднимет новый сама.
  pkill -x GarminWidgetsExtension 2>/dev/null || true
  while pgrep -x GarminWidgets >/dev/null; do sleep 0.1; done
  rm -rf ~/Applications/"$NAME.app"
  mkdir -p ~/Applications
  cp -R "$APP" ~/Applications/
  $LSREGISTER -f ~/Applications/"$NAME.app"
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
