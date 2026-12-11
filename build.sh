#!/bin/bash
# Compila el gestor MacProt con los Command Line Tools (Swift) y, si se pide,
# lo instala en /Applications. No toca EFI, NVRAM, SIP ni el driver NullMoth.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/build"
APP="$OUT/MacProt Manager.app"
BIN="$APP/Contents/MacOS/MacProt"
SDK="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"
CLI="$OUT/macprot"

mkdir -p "$APP/Contents/MacOS" "$OUT"
rm -f "$BIN" "$CLI"

echo "Compilando con Swift $(swift --version 2>&1 | head -1)…"

swiftc -O -parse-as-library -swift-version 5 \
  -sdk "$SDK" \
  -framework SwiftUI -framework Combine -framework AppKit \
  -o "$BIN" \
  "$ROOT"/Sources/Core/*.swift "$ROOT"/Sources/App/*.swift

# La CLI se compila aparte: comparte Core pero no tiene @main de SwiftUI.
swiftc -O -swift-version 5 -sdk "$SDK" \
  -o "$CLI" \
  "$ROOT"/Sources/Core/*.swift "$ROOT"/tools/cli.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="0.9">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>es</string>
  <key>CFBundleExecutable</key><string>MacProt</string>
  <key>CFBundleIdentifier</key><string>io.macprot.manager</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>MacProt Manager</string>
  <key>CFBundleDisplayName</key><string>MacProt Manager</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><false/>
</dict>
</plist>
PLIST

touch "$APP"

echo "App: $APP"
echo "CLI: $CLI"

MODE="${1:-}"
if [[ "$MODE" == "--install" ]]; then
  echo "Instalando en /Applications (se puede pedir contraseña)…"
  /usr/bin/osascript -e "do shell script \"rm -rf '/Applications/MacProt Manager.app' && ditto '$APP' '/Applications/MacProt Manager.app' && xattr -cr '/Applications/MacProt Manager.app' && touch '/Applications/MacProt Manager.app'\" with administrator privileges"
  echo "Listo: /Applications/MacProt Manager.app"
  exit 0
fi

if [[ "$MODE" == "--dmg" ]]; then
  DMG_STAGING="$OUT/dmg-staging"
  DMG_NAME="MacProt-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo 0.1)-$(uname -m).dmg"
  DMG_PATH="$OUT/$DMG_NAME"
  RUNTIME_SRC="${MACPROT_DMG_RUNTIME:-$HOME/Library/Application Support/MacProt/Runtimes/GE-Proton11-14}"
  echo "Preparando DMG autocontenido…"
  rm -rf "$DMG_STAGING"
  mkdir -p "$DMG_STAGING/Runtimes"
  ditto "$APP" "$DMG_STAGING/MacProt Manager.app"
  cp "$CLI" "$DMG_STAGING/macprot"
  chmod +x "$DMG_STAGING/macprot"
  ln -s /Applications "$DMG_STAGING/Applications"

  # Plugin Millennium (opcional) para pestaña/controles de compatibilidad en Steam.
  if [ -d "$ROOT/millennium-plugin" ]; then
    mkdir -p "$DMG_STAGING/Millennium-Plugin"
    ditto "$ROOT/millennium-plugin" "$DMG_STAGING/Millennium-Plugin/macprot_compat"
    echo "Incluido plugin Millennium: macprot_compat"
  fi
  # Código fuente Millennial clonado (referencia/port macOS) si existe.
  if [ -d "$HOME/MacProt/Sources/Millennium/.git" ] && [ "${MACPROT_DMG_INCLUDE_MILLENNIUM_SRC:-0}" = "1" ]; then
    echo "Incluyendo fuente Millennium (puede tardar)…"
    tar -C "$HOME/MacProt/Sources" --exclude='.git' -czf "$DMG_STAGING/Millennium-source.tar.gz" Millennium
  fi

  cat > "$DMG_STAGING/LEEME.txt" <<'TXT'
MacProt (Intel/macOS) — paquete autocontenido
=============================================
No necesita Homebrew para USAR el runtime incluido (los binarios Wine/PE
son autocontenidos; solo usan libSystem de macOS).

1. Arrastra "MacProt Manager.app" a Aplicaciones.
2. Ejecuta "Instalar runtime.command" para copiar el runtime incluido a:
   ~/Library/Application Support/MacProt/Runtimes/
   (MacProt Manager también detecta runtimes junto a la app o dentro del .app).
3. Abre MacProt Manager, pestaña MacProton / Launchers, e instala
   "MacProton - GE-Proton11-14" en Heroic/Steam.
4. En Heroic elige la herramienta MacProton para el juego.
5. (Opcional) En la pestaña Juegos puedes crear un prefijo y lanzar un .exe
   con presets (Redmatch 2, Bread & Fred, Unity, Unreal...).

Notas:
- No modifica EFI, NVRAM, SIP ni kexts. Solo usa el ICD NVK de NullMoth.
- Para COMPILAR un runtime desde código sí hacen falta herramientas
  (Xcode CLT, cmake/ninja/bison/llvm-mingw). Para usar el runtime incluido, no.
- El mando Xbox funciona con PROTON_ENABLE_HIDRAW=1 (incluido en wrappers).
- Redmatch 2 / juegos: usa el preset correspondiente; no se lanza ningún juego
  automáticamente. El soporte es por variables/argumentos (DXVK/NVK/hidraw).
TXT

  cat > "$DMG_STAGING/Instalar runtime.command" <<'CMD'
#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/Library/Application Support/MacProt/Runtimes"
mkdir -p "$DEST"
found=0
for rt in "$ROOT"/Runtimes/*; do
  [ -d "$rt" ] || continue
  name="$(basename "$rt")"
  echo "Copiando runtime $name -> $DEST/$name"
  rm -rf "$DEST/$name"
  ditto "$rt" "$DEST/$name"
  found=1
done
if [ "$found" -eq 0 ]; then
  echo "No hay runtimes en $ROOT/Runtimes."
  exit 1
fi
echo "Listo. Abre MacProt Manager."
CMD
  chmod +x "$DMG_STAGING/Instalar runtime.command"

  if [ -d "$RUNTIME_SRC" ]; then
    RT_NAME="$(basename "$RUNTIME_SRC")"
    echo "Incluyendo runtime $RT_NAME desde: $RUNTIME_SRC"
    ditto "$RUNTIME_SRC" "$DMG_STAGING/Runtimes/$RT_NAME"
  else
    echo "Aviso: no se encontró runtime en $RUNTIME_SRC (el DMG llevará solo la app)."
    echo "       Exporta MACPROT_DMG_RUNTIME=/ruta/al/runtime para incluirlo."
  fi

  rm -f "$DMG_PATH"
  hdiutil create -volname "MacProt" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_PATH"
  echo "DMG: $DMG_PATH"
  shasum -a 256 "$DMG_PATH" || true
  exit 0
fi

echo "Para instalar en /Applications: ./build.sh --install"
echo "Para crear DMG autocontenido:  ./build.sh --dmg  (incluye runtime si existe)"
