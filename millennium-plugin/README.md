# macprot_compat (Millennium plugin, experimental)

Plugin base para integrar MacProt con Steam vía [Millennium](https://github.com/SteamClientHomebrew/Millennium).

## Estado real

- Millennium **no soporta macOS oficialmente** todavía (upstream actual: Windows/Linux). Este plugin está preparado para la estructura de plugins Millennium (Lua backend + frontend), pero **requiere** un port de Millennium a macOS (Intel primero, luego Apple Silicon).
- MacProt ya instala la herramienta de compatibilidad en `~/Library/Application Support/Steam/compatibilitytools.d/MacProton - <base>`. Eso es lo que Steam/NotProton espera a nivel de compat tool.
- Steam macOS nativo no expone Steam Play igual que Linux; la inyección/compatibilidad completa depende de un loader tipo NotProton/Millennium-port.

## Qué hace hoy

Backend Lua (`backend/main.lua`):
- `GetStatus()`: lista runtimes MacProt instalados y tools `MacProton -*` en `compatibilitytools.d`.
- `Log(msg)`: escribe en el log de Millennium.

Frontend (`frontend/index.js`): stub mínimo que consulta el backend y deja el objeto en `window.MacProtCompat` para desarrollo.

## Instalación manual (cuando haya Millennium en macOS)

Copiar esta carpeta a:

```bash
~/Library/Application Support/Millennium/plugins/macprot_compat
```

## Objetivo siguiente

- Portar el loader de Millennium a macOS x86_64 (Steam Intel) y luego universal/arm64.
- Añadir UI en propiedades de juego para seleccionar tool MacProton y aplicar launch options/env sin args DLL manuales.
- Usar la API de Steam Client (`SteamClient.Apps.SetAppLaunchOptions`, compat tool settings) cuando esté disponible en el runtime macOS.
