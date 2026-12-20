---
name: macprot
description: Mantener MacProt, el runtime GE-Proton para macOS y la ruta Vulkan NVK/NVMTL de este Hackintosh. Consultar antes de tocar el build, Steam, mandos o la GPU.
---

# MacProt

Lee primero el [`AGENTS.md`](../../../AGENTS.md): es la fuente canónica del hardware medido, límites de seguridad, arquitectura y el registro exhaustivo de 24 fallos de build/runtime.

## Objetivo y límites

- MacProt es una app SwiftUI + CLI con runtime propio, basado en Wine Mach-O y grupos de parches GE-Proton. Proton de Linux no se ejecuta directamente en macOS; no vender Wine suelto como equivalente a Proton.
- El backend gráfico previsto es DXVK/vkd3d-proton → ICD NVK de NullMoth → NVMTL → Metal. No instalar MoltenVK ni el fork HighDelay ni modificar EFI, NVRAM, SIP, kexts o NullMoth.
- La EFI se consulta en solo lectura. Toda integración del launcher debe tener backup y restauración probada.
- La integración Steam 0.3.0 reutiliza la página nativa React de Compatibilidad mediante un cambio reversible de dos gates en `steamui/sp.js`; valida que sigan apareciendo exactamente dos, respalda el build que se va a parchear y nunca restaures un `sp.js` viejo sobre una actualización nueva de Steam. `@sSteamCmdForcePlatformType windows` habilita los botones nativos de instalación. El hook dylib C++ de NotProton no se porta directamente: su build deja x86_64 como stub.
- En plugins Millennium, `millennium.toml` puede declarar `[plugin] requires_cpp = true`. El backend agrega `requiresCpp` a los metadatos y el gestor presenta un badge morado `C++` junto a la versión. No marques el plugin MacProt como C++: su backend actual es Lua y su frontend no carga dylib.
- Millennium ahora tiene `Ajustes > General > Complementos nativos`: `allowCppPlugins` comienza desactivado; al activarlo solo se carga el módulo de un plugin habilitado que declare `requires_cpp = true`, y hay que reiniciar Steam. La ABI mínima es `MillenniumPluginLoad()`/`MillenniumPluginUnload()` en `native/libmillennium_plugin.dylib`. Es código dentro del proceso Steam, así que habilitar solo para plugins de confianza. MacProt Compatibility mantiene `requires_cpp = false`.
- El plugin MacProt 0.3.0 conserva un snapshot exacto del `sp.js` parcheado. Al quitarlo restaura solo si el archivo coincide byte por byte; si Steam lo cambió, deja el archivo y el backup intactos. Backup/snapshot/marcador se escriben antes de tocar `sp.js`; ante fallo de activación intenta revertir también la línea de `steam_dev.cfg`.
- No prometer FPS ni afirmar que el input multijugador está validado sin probarlo dentro del juego con dos mandos.

## Estado conocido

- Máquina medida: MacPro7,1 Hackintosh x86_64, Ryzen 7 7800X3D, RTX 4070 12 GB, NullMoth 3.1, NVK y Metal 4.
- GE-Proton11-14 se compiló con el gitlink exacto de Wine (`a47c73f…`), Wine-Staging y `--enable-archs=x86_64 --with-mingw=llvm-mingw`. El runtime instalado tenía 614 DLL PE; los detalles están en `AGENTS.md` §5.
- Steam está en `/Applications/Steam.app`. Heroic y Steam usan estructuras distintas; Heroic macOS solo detecta su bundle `tools/wine` con `Info.plist`.

## Build y errores que hay que evitar

- El bundle incluye `Resources/BuildTools/gnu-tools.tar.gz` y `llvm-mingw.tar.xz`. `BundledBuildTools` los prepara en `~/MacProt/Toolchains` y configura las rutas de Autoconf, Bison, Flex, gettext y FreeType. Homebrew se usa al empaquetar MacProt, no en la máquina del usuario. La compilación de Wine aún requiere las herramientas de desarrollo de Apple instaladas en macOS.
- Si GE-Proton cambia y fallan parches, `BuildPipeline` detiene el build antes de `autogen.sh`. Un resultado parcial no se instala como runtime válido. Revisa el primer parche fallido y adapta los parches a ese tag antes de reintentar.

- Las correcciones macOS de GE-Proton viven en `Sources/Core/BuildPipeline.swift`; no arreglar el árbol parcheado a mano y olvidarlo. El historial de `AGENTS.md` §§3.8–3.24 explica por qué.
- Mantener el commit Wine del gitlink de GE; la punta de `proton_11.0` no tiene los símbolos que necesitan los parches de mando.
- Wine necesita DLL PE x86_64. `--enable-archs=none` puede responder `wine --version` y aun así fallar al iniciar con `ntdll.dll error c0000135`.
- Generar headers IDL antes del build paralelo; conservar `patchExtraIncludes` por bloque PE y respetar los límites de tokens de include.
- Exigir que `SONAME_LIBVULKAN` apunte al loader absoluto de NVK y abortar si Wine queda sin Vulkan.
- `PROTON_ENABLE_HIDRAW=1` es necesario para que el mando IOHID llegue a XInput/DirectInput en macOS. El co-op local de Bread & Fred requiere dos mandos; un pad solo demuestra jugador 1.
- El vídeo H.264 sigue sin decoder en el runtime actual y EOS/online de Epic no quedó resuelto. No confundirlo con un fallo del renderer o del mando.

## Verificación

- Verifica hardware con comandos reales, nunca por suposición: `system_profiler SPDisplaysDataType`, `kextstat`, `cat /Library/GPUBundles/nvmtl/nvk_icd.json`, `nvram boot-args`.
- Verifica parches con `./build/macprot check <tag>` antes de aplicarlos y usa `./build/macprot build <tag>` / `install <tag>` para el flujo gestionado.
- Antes de declarar funcional un launcher, comprueba proceso real, logs, DLL PE, ICD cargado y entrada de mando. Una ventana abierta no prueba que Millennium, GE-Proton o NVK hayan cargado.

## Actualización futura

- Heroic 2.22.4 llama `gameSettings.enviromentOptions.find` al iniciar Wine. Si falta ese campo en GamesConfig, el arranque falla antes de ejecutar Wine. `HeroicGameConfig` añade `[]` solo a configuraciones MacProton que lo tengan ausente y guarda el original en `MacProt/Backups/Heroic`. El manager ofrece reparación manual y la ejecuta al registrar MacProton.

Actualiza este skill y `AGENTS.md` al cambiar de Wine/GE tag, ICD, flujo de instalación o estado medido. Añade al registro cada fallo nuevo con síntoma, causa, arreglo persistente y comando de verificación para evitar repetir trabajo.
