#!/usr/bin/env bash
# Empaqueta build/DarkMatter.app con el motor de Splash incluido, para usarla sin tener Splash.app.
# ./package-app.sh <carpeta> arma ahí la app, el ZIP y su SHA-256 sin tocar build/, aunque DarkMatter esté abierta.
# No toca dist/ ni /Applications. Origen del motor: SPLASH_RUNTIME o la Splash.app instalada.
set -euo pipefail

VERSION="3.5.1"
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/DarkMatter.app"
RELEASE_DIR="${1:-}"
RUNTIME="${SPLASH_RUNTIME:-/Applications/Splash.app/Contents/Resources/splash}"
for f in install/launcher.py python/bin/python3 LICENSE THIRD_PARTY_NOTICES; do
  [[ -e "$RUNTIME/$f" ]] || { echo "ERROR: falta $RUNTIME/$f" >&2; exit 1; }
done
if [[ -z "$RELEASE_DIR" ]] && pgrep -f "$APP/Contents/MacOS/DarkMatter" >/dev/null; then
  echo "ERROR: cierra DarkMatter antes de empaquetar." >&2; exit 1
fi

(cd "$ROOT/DarkMatterApp" && swift build -c release --scratch-path .build/rel)

# iCloud añade metadatos a las carpetas del Escritorio que impiden firmar: se arma fuera y se copia.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
NEW="$WORK/DarkMatter.app"
ditto --norsrc --noextattr "$APP" "$NEW"
rm -rf "$NEW/Contents/Resources/splash"
ditto --norsrc --noextattr "$RUNTIME" "$NEW/Contents/Resources/splash"
cp "$ROOT/DarkMatterApp/.build/rel/release/DarkMatter" "$NEW/Contents/MacOS/DarkMatter"
strip -S "$NEW/Contents/MacOS/DarkMatter" 2>/dev/null # sin datos de depuración ni rutas de esta Mac
# SwiftPM marca el ejecutable con el SDK de macOS 15 y macOS lo dibuja como una app antigua, con botones de
# ventana más pequeños y juntos. Se marca con el SDK con el que se compiló de verdad.
SDK="$(xcrun --sdk macosx --show-sdk-version)"
vtool -set-build-version macos 15.0 "$SDK" -replace -output "$WORK/marked" "$NEW/Contents/MacOS/DarkMatter" 2>/dev/null
mv "$WORK/marked" "$NEW/Contents/MacOS/DarkMatter"
chmod 755 "$NEW/Contents/MacOS/DarkMatter"

# Licencias de las bibliotecas que van dentro del ejecutable.
cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$NEW/Contents/Resources/"
for f in "$ROOT"/DarkMatterApp/.build/rel/checkouts/*/{LICENSE,NOTICE}*; do
  [[ -f "$f" ]] && printf '\n===== %s =====\n\n' "$(basename "$(dirname "$f")")/$(basename "$f")" && cat "$f"
done > "$NEW/Contents/Resources/ThirdPartyLicenses.txt"

cp "$ROOT/assets/DarkMatter.icns" "$NEW/Contents/Resources/DarkMatter.icns"
PLIST="$NEW/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile DarkMatter" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string DarkMatter" "$PLIST"

plist() { /usr/libexec/PlistBuddy -c "Set :$1 $2" "$PLIST" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$PLIST"; }
plist CFBundleShortVersionString "$VERSION"
plist CFBundleVersion "$VERSION"
plist LSMinimumSystemVersion 15.0

# Sin --deep: el Python y las bibliotecas de Splash conservan su firma original.
codesign --force -s - "$NEW"
codesign --verify --strict "$NEW"

if [[ -n "$RELEASE_DIR" ]]; then
  mkdir -p "$RELEASE_DIR"
  ZIP="DarkMatter-$VERSION-arm64.zip"
  ditto -c -k --norsrc --keepParent "$NEW" "$RELEASE_DIR/$ZIP"
  (cd "$RELEASE_DIR" && shasum -a 256 "$ZIP" | tee "$ZIP.sha256")
  exit 0
fi

rm -rf "$APP/Contents"
ditto --norsrc --noextattr "$NEW" "$APP"
codesign --verify "$APP"
echo "Listo: $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))"
