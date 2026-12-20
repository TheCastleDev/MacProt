# MacProt — AGENTS.md

Para mantener el proyecto consulta también [`.agent/skills/macprot/SKILL.md`](.agent/skills/macprot/SKILL.md); resume arquitectura y el flujo de actualización para futuros agentes.

> Memoria del proyecto. Leer **antes** de proponer arquitectura, tocar el sistema o prometer rendimiento.
> Última actualización: 2026-11-28 (creación del proyecto).

---

## 0. Reglas de trabajo

1. **Responder en español.** El usuario escribe con faltas de ortografía; no corregirlo, entenderlo.
2. **Verificar hardware con comandos reales** antes de afirmar nada (ya falló una vez por asumir Intel).
3. **No prometer FPS.** Distinguir «GPU acelerado» de «nativo». La ruta NVK sigue presentando por copias a Metal drawables.
4. **No modificar EFI, NVRAM, SIP, kexts ni el driver NullMoth sin backup y confirmación explícita.** MacProt solo **lee** la EFI (montaje `readOnly`) y escribe en su propio directorio de soporte. Excepciones autorizadas por el usuario: crear/escribir `MacProton - <base>` en carpetas de herramientas de launchers detectados y habilitar la UI nativa de Steam con el parche reversible descrito en §3.27; ambos deben tener backup/restauración.
5. **Ser honesto con las correcciones**: aquí se anota lo que se descartó para no repetirlo.
6. El usuario quiere **un proyecto propio**, reutilizando OSS existente como bloques (igual que `BlenderNVMTL`).
7. El usuario quiere **Proton**, no Wine suelto: Wine le falló con el **input multijugador** de juegos simples de Epic (ej. *Bread and Fred*). El motivo son los parches de entrada/Steam Input de GE-Proton, no el renderer.

---

## 1. Objetivo (en palabras del usuario)

- «quiero proton porque wine me a dado problemas con input multijugador de juegos simples de epic como bread and fred»
- «este proyecto debe sustituir la api de vulkan por la de metal fake de mi hackintosh»
- «lee mi efi y lo entenderas porque tengo el driver de nvidia de nullmouth y una 4070»
- Formato elegido: **App SwiftUI + CLI**.
- Seguridad elegida: **no tocar EFI/NVRAM/SIP/driver; solo leer**.

---

## 2. Hardware y estado real (medido 2026-11-28)

| Dato | Valor medido |
|---|---|
| Modelo | `MacPro7,1` (Hackintosh/OpenCore) |
| CPU | AMD Ryzen 7 7800X3D, x86_64 |
| RAM | 32 GB |
| macOS | 26.7.3 |
| GPU | NVIDIA GeForce RTX 4070, `0x10de:2786`, 12 GB, **Metal 4** |
| iGPU AMD | `0x164e`, sin kext cargado |
| Driver | NullMoth 3.1: `com.nullmoth.NVRM`, `NVAccel`, `NVRMFB`, `NVRMAGDC` |
| Metal plugin | `/Library/GPUBundles/NVMTLDriver.bundle` (contiene `libnvmtl_translate.dylib`) |
| **Vulkan nativo (NVK)** | `/Library/GPUBundles/nvmtl/nvk_icd.json` → `libvulkan_nouveau.dylib`, `api_version 1.3.0` |
| boot-args | `-v debug=0x100 keepsyms=1 -amfipassbeta nvfb=1 nvaccel=1 nvfbheads=4 -nvkmsnosmooth amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0` |
| EFI | `~/Documents/EFI/OC/config.plist` (activa). Backup:`~/Desktop/Respaldo-USB-MACOS/EFI`. El config trae entrada `NullMothSafe.efi` |
| Virtualización | `kern.hv_support=0` → sin VM acelerada hoy |
| Steam | `/Applications/Steam.app` instalado. No hay CrossOver, Whisky, GPTK ni Wine |
| Toolchain | Swift 6.3.3 (target x86_64 macOS 26), git/cmake/ninja/patch/curl/tar disponibles |

Comandos de verificación:
```
system_profiler SPDisplaysDataType | head -20
kextstat | grep -i nullmoth
cat /Library/GPUBundles/nvmtl/nvk_icd.json
nvram boot-args
plutil -p ~/Documents/EFI/OC/config.plist | grep -i boot-args
```

---

## 3. Correcciones importantes (no repetir)

1. **Proton no se ejecuta en macOS tal cual.** Sus binarios son ELF de Linux y dependen del runtime/container de Steam for Linux. `proton` fuera de Steam en Linux ya es «unsupported» (GE-Proton lo dice explícitamente). En macOS no hay Steam Play.
2. **«Wine + NVK» no es lo que pidió el usuario.** Wine suelto le falló en input; por eso MacProt toma los **parches de GE-Proton** (Steam Input, XInput/hidraw, foco, multimedia) y los compila dentro de un Wine Mach-O. Es lo más parecido a Proton que puede correr en macOS Intel sin VM.
3. **Protium / Hadron / FX Steam Launcher son Apple Silicon only**. Descartados para este equipo (`MacPro7,1`, x86_64).
4. **NotProton** da Steam Play en macOS pero es **Apple Silicon only (`arm64`)** — verificado en su appcast: `sparkle:hardwareRequirements = arm64` (usa FEX/Rosetta) — y exige **CrossOver 26.3 / Preview** (de pago, no instalado). Encima no usa la ruta NVK de NullMoth. Descartado para este `MacPro7,1` x86_64; MacProt sólo lo detecta de forma informativa. Sí es referencia de cómo se engancha Steam.
5. **KosmicKrisp/MoltenVK**: en este equipo no hace falta MoltenVK. NullMoth ya expone un ICD Vulkan nativo que dibuja sobre NVMTL/Metal 4. MacProt **no instala MoltenVK** y fuerza `VK_ICD_FILENAMES` al ICD NVK.
6. **HighDelay/nvidia-macos-driver-nvk** trae Wine+DXVK+vkd3d+DLSS nativos, pero **reemplaza el driver actual** y requiere reinicio. No se instalará sin autorización nueva. MacProt detecta si está presente y lo usa como backend opcional, sin instalarlo.
7. **No prometer que GE-Proton parcheará limpio sobre Wine-Crossover.** Cada versión se comprueba primero (`check`); laUI muestra ✅/❌ por grupo de parches, igual que BlenderNVMTL.
8. **GE-Proton11-14 no compila tal cual en macOS**: sus parches están escritos contra otra versión de Wine/Linux. NO arreglar a mano el árbol y olvidarlo: todos los arreglos están en `BuildPipeline.applyMacOSPortabilityPatches`. Los imprescindibles son: stubs EGL/DRM en `win32u/opengl.c`, `gettid()` → `pthread_threadid_np` en `win32u/vulkan.c`, `__NR_futex=0` en los dos `fsync.c`, `arch_prctl` y `BOOL use_nascar25_hack` en `signal_x86_64.c`, `sysfs_parse_bitmap`/`fill_performance_core_info` stubs en `ntdll/unix/system.c`, cabeceros `linux/types.h` → `stdint.h`, declaración `struct sony_consumer *consumer, *next_consumer` en `win32u/rawinput.c` (parche 0197), `preloader_mac.o` en `loader64`, bison de Brew y `msgfmt` (gettext) en el PATH, y **prefijo de compilación sin espacios**. `fsync.c` NO se quita del server: deja símbolos sin definir.
9. **El nombre visible no es el `name` del release de GitHub**. GitHub devuelve `name: "GE-Proton11-14 Released"`; se usa el **tag** (`GE-Proton11-14`). Además, Heroic en macOS **ignora `tools/proton`**: `getMacOsWineSet()` sólo escanea `tools/wine` y muestra `CFBundleName - CFBundleShortVersionString` del `Contents/Info.plist`. Por eso se registra también un bundle allí con `MacProton` / `GE-Proton11-14`. Los nombres tipo «Wine Staging - 11.21-DXMT» que aparecen en Heroic son herramientas preexistentes, no MacProt. Los wrappers deben asignar `WINEPREFIX` con `if [ -z ... ]; then WINEPREFIX='ruta con espacios'; fi`: `${WINEPREFIX:-'ruta'}` deja comillas literales y Wine rechaza el prefijo.
10. **Un runtime con `--enable-archs=none` está roto aunque `wine --version` responda**: no genera DLLs PE `x86_64-windows`, y arranca con `wine: failed to load .../x86_64-unix/ntdll.dll error c0000135`. Los `.so` Unix y los fake modules de `winebuild --dll --fake-module` no los sustituyen. El build correcto usa `--enable-archs=x86_64 --with-mingw=llvm-mingw` (toolchain `~/MacProt/Toolchains/llvm-mingw-...`) y debe terminar con cientos de DLLs PE en `lib/wine/x86_64-windows`.
11. **llvm-mingw y las cabeceras de Wine no se mezclan sin orden**: Wine genera sus propias cabeceras IDL (`wtypes.h`, `objidl.h`, `propidl.h`, …). Hay que generarlas con `make include/*.h` **antes** del `make -jN` general; si no, las reglas PE caen en `wtypesbase.h`/`objidl.h` de llvm-mingw y fallan con `WINBOOL`, `WINOLEAPI` y `_SECURITY_ATTRIBUTES` redefinido. Los arreglos (`-DWINBOOL=int`, guard de `_SECURITY_ATTRIBUTES_`) viven en `BuildPipeline`.
12. **El makedep rompe las rutas `EXTRAINCL`/`VKD3D_PE_CFLAGS`**: recorta `-I$(srcdir)/...` a `-I<raíz>/...` y expande `$(top_srcdir)` como si fuera `libs/vkd3d`, dejando `-I<raíz>/libs/vkd3d/libs/vkd3d/include`. `patchExtraIncludes` restaura las rutas de fluidsynth/ldap/mpg123/musl/vkd3d **por bloque de regla PE** (no global: `-I<raíz>/include` está en casi todas las líneas) y corrige **sólo** el prefijo duplicado en `include`/`include/private`; aplanar también `libs/vkd3d-common`, `libs/vkd3d-shader` o los `.c` rompe el build porque esos sí viven dentro de `libs/vkd3d/libs/`. Además toca el `Makefile` para que `make` no lo regenere sin los parches.
13. **El parche GE 0175 no aplica limpio sobre `proton_11.0`**: deja los usos de `translate` en `process_hid_report()` sin la declaración (`undeclared identifier 'translate'`). `BuildPipeline.applyMacOSPortabilityPatches` la declara como `ext->desc.spoof_dualshock4 || ext->desc.spoof_dualshock4_v1`; no editar el árbol a mano.
14. **El parche ACE `psgetcontextthread-thunk` aplica a medias**: sobre `proton_11.0` mete el thunk asm de `PsGetContextThread` pero su primer hunk falla y falta el cuerpo de `get_context_thread` (`ld.lld: undefined symbol`). `BuildPipeline` inserta la implementación (KernelMode → `STATUS_UNSUCCESSFUL`, `ObOpenObjectByPointer` + `NtGetContextThread` + `NtClose`) antes del thunk. Si aparecen `.rej` en el árbol, es este parche; no re aplicarlo a mano.
15. **Wine-Staging es obligatorio**: `protonprep-valve-staging.sh` aplica `../wine-staging/staging/patchinstall.py --all` antes de los parches GE. Sin el submodule (gitlink `6cc805ea…` en GE-Proton11-14) faltan `state_lock`, `current_state`, `set_current_state`, `controller_available`, `sony_gamepad_product_id`, `auto_sony_xinput`, etc.; los parches GE 0195/0197 quedan a medias y `dlls/xinput1_3/main.c` no compila. `BuildPipeline` clona wine-staging en `<sourceRoot>/wine-staging` si no existe. No parchear esos símbolos a mano: reclamar el árbol con staging y reaplicar.
16. **El makedep rompe las rutas `EXTRAINCL` por bloque de regla**: el parche de rutas debe rastrear qué librería (`fluidsynth`, `ldap`, `mpg123`, `musl`, `vkd3d`) corresponde a cada bloque PE (la línea de target abre el bloque); aplicarlo globalmente añade `-I<raíz>/include` donde no toca y deja `portable.h` / `liblber` sin su include. `patchExtraIncludes` ya lo hace por bloque.
17. **El commit de Wine debe ser el del gitlink de GE-Proton**: la punta de `proton_11.0` (`957ac7c…`) ya no tiene `state_lock`/`current_state`/`set_current_state` en `dlls/xinput1_3/main.c`; GE-Proton11-14 fija `a47c73f52fd7b2efafc1c560710f3a5099ae51e0`. `BuildPipeline` lee `git ls-tree HEAD wine` del repo GE y hace `fetch --depth 1` + `reset --hard` a ese commit antes de parchear. Clonar sólo `--branch proton_11.0` deja los parches 0195/0197 a medias y `xinput1_3` no compila. No parchear los símbolos a mano: usar el commit correcto.
18. **`__fastfail` duplicado con llvm-mingw**: clang define `_MSC_VER` al compilar PE; la declaración `DECLSPEC_NORETURN void __fastfail(unsigned int);` dentro de `#ifdef _MSC_VER` en `include/winnt.h` gana sobre la definición `static FORCEINLINE` posterior (UB en C) y cada `.o` exporta `T __fastfail` → `ld.lld: duplicate symbol` al enlazar `libldap`/`wldap32`. `BuildPipeline` elimina esa declaración **y** añade `-Wl,--allow-multiple-definition` a `x86_64_LDFLAGS` porque el símbolo sigue emitiéndose.
19. **`patchExtraIncludes` no debe romper `-I<raíz>/include/msvcrt`**: el reemplazo de `-I<raíz>/include` por `-I<raíz>/include -I<raíz>/libs/<lib>/include` debe respetar el límite del token (no coincide si sigue `/`). Si se rompe, `schema.c`/`io.c` de OpenLDAP incluyen los headers del toolchain en vez de `include/msvcrt/stdio.h` y faltan `snprintf`, `fprintf`, `strcasecmp`, `read`, `write`, `close` al enlazar `wldap32`. `BuildPipeline` y `resume-build.sh` ya comprueban el carácter posterior.
20. **Wine se compilaba SIN Vulkan y nadie se enteraba**: `configure` busca `-lvulkan`, pero el loader de NullMoth está en `/Library/GPUBundles/nvmtl` (fuera de la ruta de enlace) y no hay cabeceras Vulkan. El build termina «bien», pero `win32u` escribe `err:vulkan:vulkan_init_once Wine was built without Vulkan support` y `dlopen` no se compila (`include/config.h`: `/* #undef SONAME_LIBVULKAN */`). Entonces DXVK no crea device, el juego cae a OpenGL y muere. `BuildPipeline` pasa `ac_cv_lib_soname_vulkan=/Library/GPUBundles/nvmtl/libvulkan.1.dylib` a configure (no hacen falta headers) y **verifica** `#define SONAME_LIBVULKAN` en `include/config.h`; si falta, aborta el build. El soname debe ser absoluto: el loader tiene `@rpath/libvulkan.1.dylib` y `@rpath` no resuelve.
21. **El mando no llega a XInput en macOS sin `PROTON_ENABLE_HIDRAW`**: `dlls/winebus.sys/bus_iohid.c` marca todo gamepad del bus IOHID como `is_hidraw = TRUE`, e `is_hidraw_enabled()` devuelve FALSE para mandos Xbox (en Linux existe además el evdev, aquí no). Resultado: `warn:hid:bus_main_thread ignoring hidraw device 045e:028e with usages 0001:0005` y el dispositivo desaparece. Con `PROTON_ENABLE_HIDRAW=1` (o `0xVID/0xPID`) winebus crea el hidraw, `winexinput.sys` expone el pad y XInput lo ve. Los wrappers de MacProt (runtime y Heroic/Steam) lo exportan por defecto. Verificado con sonda Win32: `pad 0: result=0`, 20.551 reportes HID en 12 s.
22. **El vídeo del juego sale negro**: el runtime no trae decodificadores (`winegstreamer` no existe y `include/config.h` no tiene `HAVE_LIBAVCODEC_*` ni GStreamer; no hay `ffmpeg`/`gstreamer` en Brew). Unity reproduce el vídeo por Media Foundation → sin decoder, pantalla negra pero la UI sigue. El clip está dentro de `Bread&Fred_Data/sharedassets0.resource` y es **H.264/AAC** (`ftyp`/`avc1`/`mp4a`), así que la ruta real es GStreamer (`winegstreamer` + `gst-libav`), no libav/DMO. Error exacto: `WindowsVideoMedia error 0xc00d36bb ... Context: CreateObjectFromByteStream` (MF_E_UNEXPECTED) repetido cientos de veces. No afecta a jugar; para arreglarlo hay que compilar con GStreamer (ruta pesada, no hecha).
23. **Rewired y el mando en macOS**: el juego usa Rewired con `SharpDX.XInput` (1.1/1.2/1.3) y `Rewired_DirectInput.dll` (`DINPUT8.dll`), no XInput suelto. Con `PROTON_ENABLE_HIDRAW=1` el pad `045e:028e` aparece en las tres APIs: XInput (`pad 0: result=0`, 20.551 reportes HID/12 s con botones reales), **DirectInput** (`EnumDevices` → `Controller (XBOX 360 For Windows)`, `Acquire` OK, estado cambia) y RawInput lo **enumera** (`usage 0001:0005 vid 045e pid 028e`) aunque `WM_INPUT` no entregó eventos en la sonda (Wine registra el dispositivo pero no reenvía los reportes HID a la ventana; Rewired no depende de eso porque usa XInput/DInput para mandos). Sondas: `~/MacProt/xi_probe.exe`, `xi_poll.exe`, `dinput_probe.exe`, `rawinput_probe.exe`.
24. **Multijugador local necesita un mando por jugador**: el co-op de *Bread & Fred* es para 2 jugadores; con un solo pad conectado (`045e:028e`) solo hay jugador 1. Hay que conectar el segundo mando (Xbox/DualSense/DS4; los Sony los spoojea GE 0195/0197) y volver a pasar las sondas para ver `pad 0` y `pad 1`. El **online** no es viable hoy: EOS falla en `StartLoginWithLoginTypeAndToken` con `InvalidParameters` / `Failed to login` porque Heroic/Legendary no aportan el token de Epic (además `EOSOverlay: PATH_NOT_CONFIGURED`).
25. **El menú de Millennium en la barra de Steam necesita una ruta válida**: el botón `steam://millennium/settings` puede llegar al handler sin una pestaña (`action` vacía). En ese caso navega al root `/millennium/settings`; concatenar `undefined` deja la vista sin abrir. El acceso `steam://millennium/sidebar` abre Quick Access. Si se cambian estas rutas, actualizar también `TheCastleHub/tools/millennium-macos-port.patch`, rebuildar `.frontend.bin`, empaquetar el payload y aumentar el hash de versión.
26. **Causa real de los menús visibles pero inertes en macOS**: Steam recibía las URLs, pero `src/engine/cdp_connector.cc` caía en el fallback `CDP pipe transport is not available on this platform`, así que no se conectaba al SharedJSContext ni se inyectaba el frontend. La implementación macOS debe conectar a `MILLENNIUM_DEBUG_PORT`, leer `/json/version`, abrir el WebSocket CDP de loopback y transportar frames. Validar `window.MILLENNIUM_API`, `window.PLUGIN_LIST.core` y el recurso `millennium-frontend.js` en CEF; el menú AppKit por sí solo no demuestra que Millennium frontend esté cargado. Build instalado y confirmado el 2026-12-12: `v3.7.0-1-g38953e29-dirty-macos-76bcb04e`.
27. **Steam nativo y Compatibilidad en macOS**: Steam ya trae su página React `AppProperties_CompatibilityPage`, pero `sp.js` la esconde con dos gates `(0,h.CI)()` que significan “Linux”. El plugin MacProt 0.3.0 modifica solo esos dos prefijos a `true`, después de comprobar que existan exactamente dos y guardar `sp.js.original` + marcador en `~/Library/Application Support/MacProt/Backups/Steam/`. Al retirar el plugin, restaurar solo si `sp.js` sigue teniendo exactamente el parche; si Steam actualizó el archivo, no sobrescribirlo. La biblioteca nativa usa `@sSteamCmdForcePlatformType windows` en `steam_dev.cfg`, con backup/marker equivalente. NotProton logra Steam Play completo mediante hooks C++ en dylib y arm64; su `stub_x86_64.c` confirma que ese mecanismo no funciona en este Mac Intel. No copiar ni afirmar que el parche de UI por sí solo añade las capacidades C++ de NotProton: la página nativa depende de las APIs de compatibilidad que Steam exponga. Verificado en el `sp.js` local del 2026-12-13: dos gates exactos.
28. **Etiqueta C++ en plugins Millennium**: declarar `requires_cpp = true` dentro de `[plugin]` en `millennium.toml`. El gestor consulta ese campo en el manifiesto al cargar el plugin y muestra un badge morado `C++` junto a la versión; omitirlo o usar `false` no muestra el badge. La propiedad que recibe la UI es `requiresCpp`. MacProt Compatibility declara `false`: no carga su propio módulo C++.

---

## 4. Arquitectura

```
macOS x86_64 (MacProt Manager, SwiftUI + CLI)
 ├─ MachineProbe: EFI solo-lectura, boot-args, kexts, GPU, ICD NVK
 ├─ VersionCatalog: GitHub releases (GE-Proton, Proton/Valve) + grupos de parches
 ├─ PatchEngine: comprueba y aplica grupos de patches de GE-Proton
 │    ├─ lsteamclient        → Steam Input fallback / perfiles  (INPUT)
 │    ├─ proton-ds5-haptic   → xinput / hidraw / hotplug mando  (INPUT)
 │    ├─ game-patches        → foco, activación, multi-launcher (INPUT)
 │    ├─ proton              → de-steamify, ntdll, FSR          (CORE)
 │    ├─ ge-video-rework     → multimedia                       (VIDEO)
 │    └─ nvk-bridge (propio) → env wrapper vía MoltenVK (Vulkan→Metal)         (GPU)
 ├─ BuildPipeline: Wine de Valve (ValveSoftware/wine @ proton_11.0) + parches GE → Mach-O x86_64
 ├─ Installer: ~/Library/Application Support/MacProt/Runtimes/<tag>
 ├─ LauncherInstaller: detecta Heroic/Steam/NotProton y crea `MacProton - <base>` en
 │    tools/proton, compatibilitytools.d y runners; en macOS además bundle en Heroic tools/wine
 │    con Info.plist (CFBundleName=MacProton, versión=<base>) porque Heroic ignora tools/proton
 ├─ PrefixManager: WINEPREFIX por juego + lanzador
 └─ Backend gráfico: Vulkan → NVK nativo (`nvk_icd.json`) → NVMTL → Metal 4 → RTX 4070
                     (NO MoltenVK, NO shader translation)
```

### Backends

| id | qué es | estado |
|---|---|---|
| `native` | Wine Mach-O compilado con parches GE + ICD NVK (por defecto) | **compilado e instalado** (`GE-Proton11-14`, `wine-11.0`) |
| `system-wine` | Wine macOS ya instalado + wrapper NVK | implementado |
| `fork-nvk` | Wine/DXVK del fork HighDelay si está instalado | solo detección/uso, **nunca instala el driver** |
| `vm` | Proton 100% real dentro de Linux (integración con LinMac) | **stub documented**, bloqueado por `kern.hv_support=0` |

### Qué sustituye a Vulkan

En macOS la ruta habitual es `DXVK → MoltenVK → Metal`. Aquí se sustituye por:

```
Juego (D3D11/12) → Wine parcheado → DXVK / vkd3d-proton
                 → Vulkan ICD de NullMoth (NVK, libvulkan_nouveau.dylib)
                 → NVMTL → Metal 4 → RTX 4070
```

El wrapper de lanzamiento fija `VK_ICD_FILENAMES` y `VK_DRIVER_FILES` al ICD NVK, y no carga `libMoltenVK`. Es el «Metal falso» del hackintosh: el driver NVIDIA presenta una capa Metal al sistema y NVK dibuja sobre ella. Sin tocar kexts ni boot-args.

---

## 5. Estado actual

- **No se ha modificado nada del sistema**: solo lecturas de EFI/config/GPU y escrituras en directorios propios de MacProt y en las carpetas de herramientas de Heroic/Steam.
- `ValveSoftware/wine` (commit fijado por el gitlink de GE-Proton11-14, `a47c73f…`, rama `proton_11.0`) **compila e instala de forma reproducible** con `./build/macprot build GE-Proton11-14`. `BuildPipeline.swift` clona wine-staging, usa el commit exacto (no la punta de la rama), aplica todos los parches GE + arreglos de portabilidad macOS (ver §3) y hace `git reset --hard && git clean -fdx` al reutilizar el árbol. Si `make` se interrumpe, `~/MacProt/resume-build.sh` reanuda desde el árbol parcheado sin reaplicar GE.
- Runtime real instalado: `~/Library/Application Support/MacProt/Runtimes/GE-Proton11-14` (**614 DLLs PE** + 31 `.so` Unix, `wine-11.0`, wrapper `bin/macprot-env.sh` fijando el ICD NVK). Prefijo de compilación sin espacios: `~/MacProt/Runtimes/GE-Proton11-14`. `wine cmd /c ver` devuelve `Microsoft Windows 10.0.19045` tanto con `bin/wine` como con `bin/macprot-env.sh` (el primer arranque tarda por `wineboot --init`; no es un cuelgue). Avisos no fatales: `/etc/machine-id` ausente y FreeType no encontrado.
- `./build/macprot install GE-Proton11-14` **ya escribió herramientas reales** con el nombre correcto `MacProton - GE-Proton11-14` (sin «Released»): Heroic `tools/proton/` y **Heroic macOS `tools/wine/MacProton - GE-Proton11-14` con `Contents/Info.plist`** (Heroic en macOS sólo detecta ese bundle; muestra `CFBundleName - CFBundleShortVersionString`), y Steam `compatibilitytools.d/`. Los wrappers `proton` y `Contents/Resources/wine/bin/wine64` responden `wine-11.0` con `VK_ICD_FILENAMES` apuntando a `/Library/GPUBundles/nvmtl/nvk_icd.json`. El nombre antiguo con « Released» se limpia automáticamente al reinstalar.
- **Verificado en la máquina real (2026-12-03)**: *Bread and Fred* arranca desde el runtime (`DXVK v1.10.3-20230507-async`, `nvrm: upload queue async copy engine: found`, Unity cargando assets) y se mantiene a ~261 % CPU. Antes crasheaba por `0x20474343` al no haber Vulkan (ver §3.20). El mando Xbox 360 (`045e:028e`) llega a XInput con `PROTON_ENABLE_HIDRAW=1` (§3.21), comprobado con `~/MacProt/xi_probe.exe` y `~/MacProt/xi_poll.exe`. Pendiente: probar el input multijugador dentro del juego con dos mandos y confirmar que Heroic lo detecta al relanzar. El vídeo de intro sale negro (§3.22); la UI para saltarlo responde.
- Pendiente de validar en la máquina real: seleccionar la herramienta en Heroic y probar *Bread and Fred* (Epic), especialmente el input multijugador. La configuración real `~/Library/Application Support/heroic/GamesConfig/2a86a842f0fa46d38228b590b9ea3dc5.json` ya apunta a `MacProton - GE-Proton11-14`. **No dar por funcionando hasta probarlo; no prometer FPS.**

---

## 6. Referencias

- GE-Proton: `github.com/GloriousEggroll/proton-ge-custom` (tags `GE-Proton11-N`; `patches/lsteamclient`, `patches/proton-ds5-haptic`, `patches/game-patches`, `patches/proton`, `patches/ge-video-rework`)
- Wine macOS: `github.com/Gcenx/wine`
- Driver: `github.com/nullmoth/nvidia-macos-driver` (issue #586 / PR #619), `github.com/nullmoth/1401`
- Fork NVK: `github.com/HighDelay/nvidia-macos-driver-nvk` (no instalar sin permiso)
- Steam Play en macOS: `github.com/NotProtonNot/NotProton` (referencia, exige CrossOver)
- Proyecto hermano: `../Blender-NVMTL` (mismo patrón de app, EFI y motor de parches)
- Nota del usuario sobre rendimiento: no prometer FPS; `AGENTS.md` de `../LinMac` §2/§3/§11.3.
