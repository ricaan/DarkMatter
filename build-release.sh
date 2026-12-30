#!/usr/bin/env bash
set -euo pipefail

VERSION="v3.2.0"
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT_DIR/DarkMatterApp"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="DarkMatter.app"
TEMPLATE_APP="${TEMPLATE_APP:-$HOME/Desktop/Coding projects/anderssplash/DarkMatter.app}"
OUT_APP="$DIST_DIR/$APP_NAME"
ZIP_NAME="DarkMatter-${VERSION}-macos-arm64.zip"
OUT_ZIP="$DIST_DIR/$ZIP_NAME"

echo "==> 1. Compilando DarkMatter (Release, arm64)..."
cd "$APP_SRC"
swift build -c release --disable-sandbox

echo "==> 2. Preparando paquete $APP_NAME en $DIST_DIR..."
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

if [[ -d "$TEMPLATE_APP" ]]; then
  cp -R "$TEMPLATE_APP" "$OUT_APP"
else
  echo "ERROR: No se encontró la app plantilla con el runtime Splash en: $TEMPLATE_APP" >&2
  exit 1
fi

BUILT_BIN="$APP_SRC/.build/release/DarkMatter"
cp "$BUILT_BIN" "$OUT_APP/Contents/MacOS/DarkMatter"
chmod 755 "$OUT_APP/Contents/MacOS/DarkMatter"

echo "==> 3. Verificando recursos integrados..."
APP_SIZE="$(du -sh "$OUT_APP" | awk '{print $1}')"
echo "    Tamaño de $APP_NAME: $APP_SIZE"
test -x "$OUT_APP/Contents/MacOS/DarkMatter"

echo "==> 4. Creando ZIP de distribución..."
ditto -c -k --sequesterRsrc --keepParent "$OUT_APP" "$OUT_ZIP"

echo "==> 5. Calculando SHA-256..."
shasum -a 256 "$OUT_ZIP" | tee "$OUT_ZIP.sha256"

echo "✓ Listo: $OUT_ZIP ($APP_SIZE)"
