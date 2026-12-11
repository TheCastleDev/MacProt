# MacProt Manager

Gestor nativo de macOS (SwiftUI + CLI) para tener **builds tipo Proton en un Mac Intel con driver NullMoth / NVMTL** (RTX 4070 detectada, `0x10de:2786`, Metal 4).

MacProt existe por dos motivos concretos:

1. **El input**: Wine suelto falló en juegos multijugador sencillos de Epic (*Bread and Fred*). MacProt incorpora los grupos de parches de **GE-Proton** que arreglan Steam Input, XInput/hidraw, hotplug de mando y foco de ventana (`lsteamclient`, `proton-ds5-haptic`, `game-patches`, `proton`).
2. **El gráfico**: en macOS la ruta habitual es `DXVK → MoltenVK → Metal`. Aquí se sustituye por el **Metal falso del hackintosh**: el ICD Vulkan nativo de NullMoth (`/Library/GPUBundles/nvmtl/nvk_icd.json`) dibuja directamente sobre NVMTL/Metal 4. **No se instala ni se usa MoltenVK.**

> **Honestidad**: Proton de Valve son binarios ELF de Linux y no se ejecutan en macOS. MacProt compila un **Wine Mach-O x86_64** con los parches de GE-Proton y lo lanza con el runtime NVK. Es lo más cercano a Proton que puede correr en este equipo sin modificar EFI, NVRAM, SIP ni el driver. El 100% de Proton real sólo es posible dentro de una VM Linux (integración futura con LinMac, hoy bloqueada porque `kern.hv_support=0`).

## Qué hace

- **Catálogo**: descarga los releases de `GloriousEggroll/proton-ge-custom` (GE-Proton) y las etiquetas de `ValveSoftware/Proton` desde GitHub.
- **Verificación ✅/❌**: comprueba, para cada versión, qué grupos de parches existen en ese tag antes de compilar (igual que `BlenderNVMTL`).
- **Compilación**: clona `ValveSoftware/wine` (rama `proton_11.0`, el árbol sobre el que GE aplica parches), aplica los grupos seleccionados con `patch -p1`, compila para macOS e instala en `~/Library/Application Support/MacProt/Runtimes/<tag>`. En Ajustes se puede cambiar la fuente a `Gcenx/wine` si se prefiere un base CrossOver.
- **Prefijos por juego**: crea un `WINEPREFIX` por juego y genera un lanzador que fija `VK_ICD_FILENAMES` al NVK de NullMoth.
- **Instalación como herramienta de compatibilidad**: detecta Heroic, Steam y NotProton y registra el runtime con el nombre **`MacProton - <nombre de en que se basa>`** (ej. `MacProton - GE-Proton11-14`, `MacProton - Proton 11.0-3`). Crea la carpeta de herramientas si no existe; no toca la configuración del launcher ni la EFI.
- **Sonda de máquina**: lee GPU/kexts/boot-args y la EFI de OpenCore **en solo lectura**; muestra si el ICD NVK y los boot-args `nvfb/nvaccel` están presentes.

## Estado real de esta máquina

Medido el 2026-11-28: `MacPro7,1`, Ryzen 7 7800X3D, macOS 26.7.3, RTX 4070 con Metal 4, NullMoth 3.1 (`NVRM`, `NVAccel`, `NVRMFB`, `NVRMAGDC`), ICD NVK en `/Library/GPUBundles/nvmtl/`, boot-args con `nvfb=1 nvaccel=1 nvfbheads=4 -nvkmsnosmooth`. Ver `AGENTS.md`.

## Compilación e instalación del gestor

No hace falta Xcode completo; alcanzan los Command Line Tools (se comprobó con Swift 6.3.3).

```bash
./build.sh              # compila app + CLI en build/
./build.sh --install    # instala la app en /Applications (pide contraseña)
./build.sh --dmg        # crea DMG autocontenido (incluye runtime si existe)
```

Herramientas necesarias para compilar Wine:

```bash
brew install git cmake ninja   # ya presentes en esta máquina
```

## Uso

1. Abre **MacProt Manager** → pestaña **Máquina**: verifica GPU, NullMoth, boot-args e ICD NVK.
2. Pestaña **Versiones**: elige GE-Proton (recomendado) o Proton de Valve. Pulsa **Verificar parches**: cada grupo muestra ✅/❌ para ese tag.
3. Selecciona los grupos (por defecto los de **input**) y pulsa **Descargar, parchear y compilar**. El log shows what applied, what was already included and what failed.
4. Pestaña **MacProton / Launchers**: elige la versión base y pulsa **Instalar MacProton**. Se detectan y se crean, si faltan, estas carpetas:
   - Heroic → `~/Library/Application Support/heroic/tools/proton/`
   - Steam → `~/Library/Application Support/Steam/compatibilitytools.d/`
   - NotProton → `~/Library/Application Support/notproton/runners/` (sólo si está instalado; es Apple Silicon/arm64, en tu Intel aparece como no detectado)
   Dentro se escribe `MacProton - <base>/proton`, `files/bin/wine`, `files/bin/wineserver`, los `.vdf` y `MacProtTool.json`. El nombre se deriva de la versión: `MacProton - GE-Proton11-14`.
5. Pestaña **Juegos**: crea un prefijo, apunta al `.exe` y lanza. El lanzador usa el ICD NVK; no MoltenVK.
6. Ajustes: rutas de Wine source, número de trabajos y opciones de arranque.

> Steam para macOS tiene Steam Play inerte: el tool se registra igualmente por si se usa con NotProton/CrossOver. Heroic sí muestra las herramientas de `tools/proton`.

### CLI

```bash
swiftc -O -o /tmp/macprot Sources/Core/*.swift tools/cli.swift
/tmp/macprot probe
/tmp/macprot catalog
/tmp/macprot check GE-Proton11-14
/tmp/macprot build GE-Proton11-14
/tmp/macprot launchers
/tmp/macprot install GE-Proton11-14
/tmp/macprot games
```

### Backends

| id | descripción |
|---|---|
| `native` | Wine Mach-O con parches GE + NVK (por defecto) |
| `system-wine` | Wine macOS instalado + wrapper NVK (sin compilar nada) |
| `fork-nvk` | Runtime del fork HighDelay si ya está instalado (MacProt **no** instala el driver) |
| `vm` | Proton real en Linux; documentado, no operativo hoy (`kern.hv_support=0`) |

## Seguridad

MacProt **no** modifica EFI, NVRAM, SIP, boot-args ni kexts. La lectura de EFI monta la partición en solo lectura y copia los `config.plist` a `~/Library/Application Support/MacProt/EFI`. Todo lo demás se escribe bajo `~/Library/Application Support/MacProt/` y `~/Library/Application Support/MacProt/Runtimes/`.

No hay promesas de FPS: la presentación sigue usando copias a drawables de Metal y composición de macOS.

## Estructura

```
Sources/Core/     modelos, sonda EFI, catálogo, motor de parches, pipeline, instalador, prefijos
Sources/App/      interfaz SwiftUI y modelo observable
tools/            CLI verificable desde terminal
build.sh          compilación del .app con swiftc
AGENTS.md         memoria del proyecto (leer antes de continuar)
```
 la partición en solo lectura y copia los `config.plist` a `~/Library/Application Support/MacProt/EFI`. Todo lo demás se escribe bajo `~/Library/Application Support/MacProt/` y `~/Library/Application Support/MacProt/Runtimes/`.

No hay promesas de FPS: la presentación sigue usando copias a drawables de Metal y composición de macOS.

## Estructura

```
Sources/Core/     modelos, sonda EFI, catálogo, motor de parches, pipeline, instalador, prefijos
Sources/App/      interfaz SwiftUI y modelo observable
tools/            CLI verificable desde terminal
build.sh          compilación del .app con swiftc
AGENTS.md         memoria del proyecto (leer antes de continuar)
```
