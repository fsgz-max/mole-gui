#!/bin/bash
# Packs build/Mole GUI.app into a disk image: drag the app onto «Applications», read the note on first launch.
# Run scripts/build.sh (better with --universal) first.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/Mole GUI.app"
[ -d "$APP" ] || { echo "No $APP: run scripts/build.sh first" >&2; exit 1; }
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
OUT="build/Mole-GUI-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Как установить.txt" <<'NOTE'
Mole GUI — установка

1. Перетащите «Mole GUI» на папку «Applications» (Программы) в этом окне.
2. Откройте «Mole GUI» из «Программ». macOS скажет, что не может проверить разработчика:
   приложение подписано без платного сертификата Apple. Нажмите «Готово»,
   откройте «Системные настройки» → «Конфиденциальность и безопасность»,
   внизу у строки про Mole GUI нажмите «Всё равно открыть» и подтвердите паролем.
3. Для очистки нужна программа Mole. Если её нет, приложение покажет экран
   «Подготовка» с кнопкой «Установить всё»: оно само поставит Homebrew
   (официальный установщик, пароль спросит macOS) и Mole.
   Показатели в строке меню работают и без Mole.

Нужна macOS 14 или новее. Подходит для Mac с Apple Silicon и с Intel.
Исходный код: https://github.com/fsgz-max/mole-gui
NOTE
rm -f "$OUT"
hdiutil create -volname "Mole GUI $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
echo "Built: $OUT"
