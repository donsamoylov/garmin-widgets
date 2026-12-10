#!/bin/zsh
# Релиз Garmin Widgets с этого Mac: сборка, подпись архива ключом обновлений, релиз на GitHub.
#   tools/release.sh 1.0.1
# Ключ обновлений — ~/Developer/GarminWidgets-keys/update_key.txt (вне репозитория). Установленные приложения
# находят новый релиз сами и ставят его, если подпись архива сходится с ключом из Info.plist.
set -euo pipefail
cd "${0:A:h}/.."
VERSION=${1:?версия: tools/release.sh 1.0.1}
[[ $VERSION =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "версия вида 1.0.1"; exit 1; }
KEY=${GARMINWIDGETS_UPDATE_KEY_FILE:-~/Developer/GarminWidgets-keys/update_key.txt}
[[ -f $KEY ]] || { echo "нет ключа обновлений: $KEY"; exit 1; }
[[ -z $(git status --porcelain) ]] || { echo "есть незакоммиченные правки"; exit 1; }
! gh release view "v$VERSION" >/dev/null 2>&1 || { echo "релиз v$VERSION уже есть"; exit 1; }

VERSION=$VERSION BUILD=$(git rev-list --count HEAD) ./build.sh --zip
GARMINWIDGETS_UPDATE_KEY_FILE=$KEY swift tools/update_key.swift sign build/GarminWidgets.zip > build/GarminWidgets.zip.sig
swift tools/update_key.swift verify build/GarminWidgets.zip build/GarminWidgets.zip.sig "$(plutil -extract GWUpdatePublicKey raw Info.plist)"
git push origin HEAD
gh release create "v$VERSION" build/GarminWidgets.zip build/GarminWidgets.zip.sig \
  --target "$(git rev-parse HEAD)" --title "Garmin Widgets $VERSION" --generate-notes
echo "Релиз: https://github.com/donsamoylov/garmin-widgets/releases/tag/v$VERSION"
