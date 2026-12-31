#!/usr/bin/env bash
# Empaqueta build/DarkMatter.app con el motor de Splash incluido, para usarla sin tener Splash.app.
# No toca dist/ ni /Applications. Origen del motor: SPLASH_RUNTIME o la Splash.app instalada.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/DarkMatter.app"
RUNTIME="${SPLASH_RUNTIME:-/Applications/Splash.app/Contents/Resources/splash}"
for f in install/launcher.py python/bin/python3 LICENSE THIRD_PARTY_NOTICES; do
  [[ -e "$RUNTIME/$f" ]] || { echo "ERROR: falta $RUNTIME/$f" >&2; exit 1; }
done
if pgrep -f "$APP/Contents/MacOS/DarkMatter" >/dev/null; then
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

cp "$ROOT/assets/DarkMatter.icns" "$NEW/Contents/Resources/DarkMatter.icns"
PLIST="$NEW/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile DarkMatter" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string DarkMatter" "$PLIST"

# Sin --deep: el Python y las bibliotecas de Splash conservan su firma original.
codesign --force -s - "$NEW"
codesign --verify --strict "$NEW"

rm -rf "$APP/Contents"
ditto --norsrc --noextattr "$NEW" "$APP"
codesign --verify "$APP"
echo "Listo: $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))"
