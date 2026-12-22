import Foundation

enum BuildError: Error, LocalizedError {
    case missingTool(String)
    case failed(String, ShellResult)

    var errorDescription: String? {
        switch self {
        case .missingTool(let t): return "Falta la herramienta: \(t). Instálala con Command Line Tools / Homebrew."
        case .failed(let step, let r): return "Falló \(step) (código \(r.code)):\n\(r.stderr.isEmpty ? r.stdout : r.stderr)"
        }
    }
}

enum BuildPipeline {

    static let geRepoURL = "https://github.com/GloriousEggroll/proton-ge-custom.git"

    /// Lee el gitlink del tag elegido. Una rama de Wine puede avanzar mientras
    /// el tag de Proton conserva el commit con el que se prepararon sus parches.
    private static func gitlink(_ name: String, in repo: String, revision: String,
                                git: String) throws -> String {
        let tree = shellRun(git, args: ["-C", repo, "ls-tree", revision, "--", name])
        let fields = tree.stdout.split(whereSeparator: { $0.isWhitespace })
        guard tree.ok, fields.count == 4, fields[0] == "160000", fields[1] == "commit",
              fields[2].count == 40, fields[2].allSatisfy({ $0.isHexDigit }), fields[3] == Substring(name) else {
            throw BuildError.failed("gitlink \(name)", ShellResult(code: 1, stdout: "", stderr: "No se encontró el commit de \(name) en \(revision)."))
        }
        return String(fields[2])
    }

    /// URL del submódulo según .gitmodules del tag; fallback al ajuste del usuario.
    private static func submoduleURL(_ name: String, in repo: String, revision: String,
                                     git: String, fallback: String) -> String {
        let show = shellRun(git, args: ["-C", repo, "show", "\(revision):.gitmodules"])
        guard show.ok else { return fallback }
        let lines = show.stdout.components(separatedBy: .newlines)
        var inSection = false
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[submodule \"") {
                inSection = line.contains("\"\(name)\"")
                continue
            }
            if inSection, line.lowercased().hasPrefix("url") {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, !parts[1].isEmpty { return parts[1] }
            }
        }
        return fallback
    }

    /// Wine 11 genera los DLL PE con un cross-compilador MinGW. Sin él,
    /// `--enable-archs=none` compila sólo los `.so` Unix y el Wine resultante
    /// no arranca (`ntdll.dll` / `wineboot.exe`: c0000135).
    static let peToolchainDir = NSHomeDirectory() + "/MacProt/Toolchains"
    static let peToolchainName = "llvm-mingw-20261117-ucrt-macos-universal"
    static let peToolchainURL = "https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/" +
        peToolchainName + ".tar.xz"

    /// Asegura el toolchain PE y devuelve su `bin` para anteponerlo al PATH.
    private static func ensurePECrossCompiler(log: @escaping (String) -> Void) throws -> String {
        let root = peToolchainDir + "/" + peToolchainName
        let bin = root + "/bin"
        let clang = bin + "/x86_64-w64-mingw32-clang"
        if FileManager.default.isExecutableFile(atPath: clang) { return bin }
        log("Preparando cross-compilador PE incluido (llvm-mingw)…")
        try FileManager.default.createDirectory(atPath: peToolchainDir, withIntermediateDirectories: true)
        guard let archive = BundledBuildTools.resource("llvm-mingw.tar.xz") else {
            throw BuildError.missingTool("llvm-mingw incluido en MacProt")
        }
        let ex = shellRun("/usr/bin/tar", args: ["-xf", archive.path, "-C", peToolchainDir]) { log($0) }
        guard ex.ok else { throw BuildError.failed("extraer llvm-mingw", ex) }
        guard FileManager.default.isExecutableFile(atPath: clang) else {
            throw BuildError.failed("llvm-mingw", ShellResult(code: 1, stdout: "", stderr: "No apareció \(clang)"))
        }
        return bin
    }

    // MARK: - Arreglos portables para el Wine de Valve/GE sobre macOS

    /// Quita un módulo del configure.ac generado. Sólo afecta al árbol de Wine de MacProt.
    private static func patchOutModule(_ module: String, in wineRepo: String, log: (String) -> Void) {
        let p = wineRepo + "/configure.ac"
        guard let s = try? String(contentsOfFile: p, encoding: .utf8) else { return }
        let line = "WINE_CONFIG_MAKEFILE(\(module))"
        guard s.contains(line) else { return }
        let fixed = s.replacingOccurrences(of: line + "\n", with: "")
        try? fixed.write(toFile: p, atomically: true, encoding: .utf8)
        log("  Módulo Linux \(module) desactivado para macOS")
    }

    /// Elimina una línea de fuente de un Makefile.in (por nombre de archivo).
    private static func dropSource(_ relative: String, in wineRepo: String, log: (String) -> Void) {
        let p = wineRepo + "/" + relative
        guard FileManager.default.fileExists(atPath: p) else { return }
        let makefile = (p as NSString).deletingLastPathComponent + "/Makefile.in"
        guard let s = try? String(contentsOfFile: makefile, encoding: .utf8) else { return }
        let line = (relative as NSString).lastPathComponent
        guard s.contains(line) else { return }
        var lines = s.components(separatedBy: "\n")
        lines.removeAll { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\\")) == line }
        try? lines.joined(separator: "\n").write(toFile: makefile, atomically: true, encoding: .utf8)
        log("  Fuente \(line) excluida del build macOS")
    }

    /// makedep de Wine pierde el srcdir relativo al generar el Makefile en macOS.
    private static func patchMakedepSrcdir(in wineRepo: String, log: (String) -> Void) {
        let p = wineRepo + "/configure.ac"
        guard var ac = try? String(contentsOfFile: p, encoding: .utf8) else { return }
        let needle = "\"$wine_makedep\"$makedep_flags -i\\$tmp/makefile"
        guard ac.contains(needle), !ac.contains("srcdir=\\$ABS_SRCDIR") else { return }
        ac = ac.replacingOccurrences(of: needle, with: needle + " srcdir=\\$ABS_SRCDIR")
        let marker = "wine_fn_output_makefile ()\n{\n"
        if ac.contains(marker) {
            ac = ac.replacingOccurrences(of: marker,
                                         with: marker + "    ABS_SRCDIR=`cd \"$srcdir\" && pwd`\n",
                                         options: [], range: ac.range(of: marker))
        }
        try? ac.write(toFile: p, atomically: true, encoding: .utf8)
        log("  makedep: srcdir absoluto inyectado")
    }

    /// El makedep genera las reglas PE con las `EXTRAINCL` recortadas:
    /// `-I$(srcdir)/src` acaba como `-I<árbol>/src` en vez de `-I<árbol>/libs/<lib>/src`.
    /// Restauramos las rutas reales para musl, fluidsynth, mpg123, ldap y vkd3d.
    private static func patchExtraIncludes(in wineRepo: String, log: (String) -> Void) {
        let p = wineRepo + "/Makefile"
        guard var out = try? String(contentsOfFile: p, encoding: .utf8) else { return }
        var added = 0
        let libs = ["fluidsynth", "ldap", "mpg123", "musl", "vkd3d"]
        var replacements: [(lib: String, wrong: String, correct: String)] = []
        for lib in libs {
            let mkin = wineRepo + "/libs/\(lib)/Makefile.in"
            guard let s = try? String(contentsOfFile: mkin, encoding: .utf8) else { continue }
            let marker = "-I$(srcdir)/"
            var rest = s
            var rels: [String] = []
            while let r = rest.range(of: marker) {
                let tail = rest[r.upperBound...]
                let token = tail.prefix { !$0.isWhitespace && $0 != "\\" }
                if !token.isEmpty { rels.append(String(token)) }
                rest = String(tail)
            }
            for rel in rels {
                replacements.append((lib,
                                     "-I" + wineRepo + "/" + rel,
                                     "-I" + wineRepo + "/libs/\(lib)/" + rel))
            }
        }
        // `-I<tree>/include` aparece en casi todas las líneas; sólo lo tocamos
        // dentro de los bloques PE de cada librería (la línea de target abre
        // el bloque y las de comando continúan con dos espacios).
        var lines = out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var currentLib: String?
        for i in lines.indices {
            if lines[i].hasPrefix("libs/") {
                currentLib = libs.first { lines[i].contains("libs/\($0)/x86_64-windows/") }
            }
            guard let lib = currentLib else { continue }
            for r in replacements where r.lib == lib && r.wrong != r.correct {
                guard lines[i].contains(r.wrong), !lines[i].contains(r.correct) else { continue }
                // No tocar `-I<tree>/include/msvcrt`: sólo la ruta exacta.
                var line = lines[i]
                var pos = line.startIndex
                while let r2 = line.range(of: r.wrong, range: pos..<line.endIndex) {
                    let after = line.index(after: r2.upperBound)
                    let ok = after == line.endIndex || line[after] == " " || line[after] == "\\"
                    if ok {
                        line.insert(contentsOf: " " + r.correct, at: r2.upperBound)
                        added += 1
                        pos = line.index(r2.upperBound, offsetBy: r.correct.count + 1)
                    } else {
                        pos = r2.upperBound
                    }
                    if pos >= line.endIndex { break }
                }
                lines[i] = line
            }
        }
        out = lines.joined(separator: "\n")
        // makedep expansion de VKD3D_PE_CFLAGS duplica el prefijo `libs/vkd3d`
        // SÓLO en las rutas de cabecera (`.../libs/vkd3d/libs/vkd3d/include`).
        // Aplanar también `libs/vkd3d-common`, `libs/vkd3d-shader` o los .c
        // rompe el build: esos sí viven dentro de `libs/vkd3d/libs/`.
        let nestedVkd3d = wineRepo + "/libs/vkd3d/libs/vkd3d"
        for suffix in ["/include/private", "/include"] {
            let wrong = nestedVkd3d + suffix
            let right = wineRepo + "/libs/vkd3d" + suffix
            guard out.contains(wrong) else { continue }
            out = out.replacingOccurrences(of: wrong, with: right)
            added += 1
        }

        // clang con _MSC_VER define `__fastfail` como símbolo global desde la
        // cabecera de Wine; todos los .o lo exportan y lld da duplicate symbol.
        let ldflag = "-Wl,--allow-multiple-definition"
        if out.contains("x86_64_LDFLAGS"), !out.contains(ldflag) {
            out = out.replacingOccurrences(of: "--no-default-config -fms-hotpatch -Wl,--build-id",
                                           with: "--no-default-config -fms-hotpatch -Wl,--build-id " + ldflag)
            added += 1
        }

        // makedep ya expandió EXTRACFLAGS en cada regla: el flag va en las dos partes.
        let flag = "-DWINBOOL=int"
        if out.contains("-D__WINE_PE_BUILD"), !out.contains("-D__WINE_PE_BUILD " + flag) {
            out = out.replacingOccurrences(of: "-D__WINE_PE_BUILD", with: "-D__WINE_PE_BUILD " + flag)
            added += 1
        }
        guard added > 0 else { return }
        try? out.write(toFile: p, atomically: true, encoding: .utf8)
        // `make` regenera el Makefile si tools/makedep es más nuevo: updated
        // después del parche para que no se pierdan estas rutas.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: p)
        log("  EXTRAINCL: \(added) rutas/flags restaurados en reglas PE")
    }

    /// El here-doc de configure/escapado de makedep se come la comilla de cierre.
    /// Con un prefijo sin espacios basta con la apertura para que clang reciba la ruta.
    private static func fixQuotedDirsDuringConfigure(in wineRepo: String, log: (String) -> Void) {
        let p = wineRepo + "/dlls/ntdll/Makefile.in"
        guard let s = try? String(contentsOfFile: p, encoding: .utf8) else { return }
        var out = s
        for d in ["BINDIR", "LIBDIR", "DATADIR"] {
            let v = d.lowercased()
            // Durante configure: una sola comilla, makedep añade la apertura final.
            out = out.replacingOccurrences(of: "-D\(d)=\\\"${\(v)}\\\"", with: "-D\(d)=\\\"${\(v)}")
        }
        if out != s {
            try? out.write(toFile: p, atomically: true, encoding: .utf8)
            log("  makedep: comillas de rutas normalizadas para configure")
        }
    }

    /// Restaura las comillas de cierre después de configurar (para que el C compile).
    private static func restoreQuotedDirsAfterConfigure(in wineRepo: String, log: (String) -> Void) {
        let p = wineRepo + "/dlls/ntdll/Makefile.in"
        guard let s = try? String(contentsOfFile: p, encoding: .utf8) else { return }
        var out = s
        for d in ["BINDIR", "LIBDIR", "DATADIR"] {
            let v = d.lowercased()
            out = out.replacingOccurrences(of: "-D\(d)=\\\"${\(v)} ", with: "-D\(d)=\\\"${\(v)}\\\" ")
        }
        if out != s {
            try? out.write(toFile: p, atomically: true, encoding: .utf8)
            log("  makedep: comillas de rutas restauradas para compilar")
        }
    }

    /// Los fuentes de GE/Valve están escritos para Linux. Los adaptamos sin tocar el sistema.
    private static func applyMacOSPortabilityPatches(in wineRepo: String, log: (String) -> Void) {
        func edit(_ rel: String, _ transform: (String) -> String) {
            let p = wineRepo + "/" + rel
            guard let s = try? String(contentsOfFile: p, encoding: .utf8) else { return }
            let out = transform(s)
            if out != s { try? out.write(toFile: p, atomically: true, encoding: .utf8) }
        }

        // configure.ac: makedep y módulo AMD de Linux.
        patchOutModule("dlls/amd_ags_x64", in: wineRepo, log: log)
        patchMakedepSrcdir(in: wineRepo, log: log)

        // Las cabeceras WIDL de llvm-mingw usan WINBOOL (defined en su windef.h),
        // pero las reglas PE de Wine incluyen primero windef.h de Wine (BOOL).
        edit("configure.ac") { s in
            let needle = "AS_VAR_SET([${wine_arch}_EXTRACFLAGS],[\"-D__WINE_PE_BUILD -Wall\"])"
            guard s.contains(needle), !s.contains("-DWINBOOL=int") else { return s }
            return s.replacingOccurrences(of: needle,
                                          with: "AS_VAR_SET([${wine_arch}_EXTRACFLAGS],[\"-D__WINE_PE_BUILD -Wall -DWINBOOL=int\"])")
        }

        // Wine define SECURITY_ATTRIBUTES sin el guard que usan las cabeceras mingw.
        edit("include/minwinbase.h") { s in
            let needle = "typedef struct _SECURITY_ATTRIBUTES\n{"
            guard s.contains(needle), !s.contains("#ifndef _SECURITY_ATTRIBUTES_\n#define _SECURITY_ATTRIBUTES_") else { return s }
            return s.replacingOccurrences(of: needle,
                                          with: "#ifndef _SECURITY_ATTRIBUTES_\n#define _SECURITY_ATTRIBUTES_\n" + needle + "\n#endif")
        }

        // clang define _MSC_VER al compilar PE; la declaración extern de
        // __fastfail dentro de `#ifdef _MSC_VER` gana sobre la definición
        // `static FORCEINLINE` posterior y cada .o exporta el símbolo:
        // `ld.lld: duplicate symbol: __fastfail` al enlazar libldap/wldap32.
        edit("include/winnt.h") { s in
            let decl = "DECLSPEC_NORETURN void __fastfail(unsigned int);\n"
            guard s.contains(decl) else { return s }
            return s.replacingOccurrences(of: decl, with: "")
        }

        // GE 0203 sustituye setupapi.h por cfgmgr32.h, pero 0197 dejó
        // SP_DEVICE_INTERFACE_DETAIL_DATA_W en el código compartido de xinput.
        edit("dlls/xinput1_3/main.c") { s in
            guard s.contains("SP_DEVICE_INTERFACE_DETAIL_DATA_W"),
                  !s.contains("#include \"setupapi.h\"") else { return s }
            let anchor = "#include \"cfgmgr32.h\"\n"
            guard s.contains(anchor) else { return s }
            return s.replacingOccurrences(of: anchor, with: anchor + "#include \"setupapi.h\"\n")
        }

        // El parche ACE de game-patches añade el thunk x86_64 de
        // PsGetContextThread, pero su primer hunk no aplica sobre proton_11.0
        // y falta el cuerpo de `get_context_thread` que llama.
        edit("dlls/ntoskrnl.exe/ntoskrnl.c") { s in
            let thunk = "/*********************************************************************\n *           PsGetContextThread    (NTOSKRNL.@)\n */\n#if defined(__x86_64__) && !defined(__arm64ec__)\n__ASM_GLOBAL_FUNC( PsGetContextThread,"
            let body = """
            /*********************************************************************
             *           get_context_thread    (internal)
             */
            NTSTATUS WINAPI get_context_thread( PETHREAD thread, CONTEXT *context, KPROCESSOR_MODE mode )
            {
                NTSTATUS status;
                HANDLE h;

                TRACE( "%p %p %u\\n", thread, context, mode );

                if (mode == KernelMode) return STATUS_UNSUCCESSFUL;

                if ((status = ObOpenObjectByPointer( thread, 0, NULL, THREAD_ALL_ACCESS, NULL, KernelMode, &h )))
                {
                    WARN( "Error opening thread object, status %#lx.\\n", status );
                    return status;
                }

                status = NtGetContextThread( h, context );
                NtClose( h );
                return status;
            }

            """
            guard s.contains(thunk), !s.contains("NTSTATUS WINAPI get_context_thread(") else { return s }
            return s.replacingOccurrences(of: thunk, with: body + thunk)
        }

        // GE 0175 declara `translate` contra un Wine anterior; en proton_11.0
        // el hunk no aplica pero los usos de 0191/0192 sí. Lo declaramos aquí.
        edit("dlls/winebus.sys/main.c") { s in
            let anchor = "static void process_hid_report(DEVICE_OBJECT *device, BYTE *report_buf, DWORD report_len)\n{\n    struct device_extension *ext = (struct device_extension *)device->DeviceExtension;\n"
            guard s.contains("if (translate)"), s.contains(anchor), !s.contains("BOOL translate = ext->desc.spoof_dualshock4") else { return s }
            return s.replacingOccurrences(of: anchor, with: anchor + "    BOOL translate = ext->desc.spoof_dualshock4 || ext->desc.spoof_dualshock4_v1;\n")
        }

        // Plantilla de herramientas corrupta en el tag de GE (10 bytes).
        edit("tools/gdbinit.py.in") { s in
            s.count < 32 ? "# GDB helpers for Wine (MacProt).\nset startup-with-shell off\n" : s
        }

        // fsync de ntdll y server usa futex de Linux; el servidor ya lo desactiva en macOS.
        for rel in ["dlls/ntdll/unix/fsync.c", "server/fsync.c"] {
            edit(rel) { s in
                s.contains("__NR_futex") && !s.contains("#ifndef __NR_futex\n#define __NR_futex 0")
                    ? "#ifndef __NR_futex\n#define __NR_futex 0\n#endif\n" + s : s
            }
        }

        // signal_x86_64.c: arch_prctl está tras #ifdef linux pero se usa fuera.
        edit("dlls/ntdll/unix/signal_x86_64.c") { s in
            var out = s
            if out.contains("#ifdef linux\n\n#include <asm/prctl.h>"), !out.contains("#define arch_prctl(f,p)") {
                out = out.replacingOccurrences(of: "#ifdef linux\n\n#include <asm/prctl.h>",
                                               with: "#ifndef __linux__\n#define arch_prctl(f,p) (0)\n#define ARCH_SET_GS 0x1004\n#define ARCH_GET_GS 0x1005\n#define ARCH_SET_FS 0x1002\n#define ARCH_GET_FS 0x1003\n#endif\n\n#ifdef linux\n\n#include <asm/prctl.h>")
            }
            // nascar25-protector.patch declara la variable en loader.c (no compilado aquí).
            // Hay dos sigsys_handler (Linux y macOS), así que va a ámbito de fichero tras los includes.
            let marker = "WINE_DEFAULT_DEBUG_CHANNEL(unwind);"
            if out.contains("use_nascar25_hack"), !out.contains("static BOOL use_nascar25_hack;"),
               let r = out.range(of: marker) {
                out = out.replacingOccurrences(of: marker,
                                               with: marker + "\nstatic BOOL use_nascar25_hack; /* MacProt: nascar25-protector.patch */",
                                               options: [], range: r)
            }
            return out
        }

        // loader.c: malloc.h/mallopt son de glibc.
        edit("dlls/ntdll/unix/loader.c") { s in
            var out = s.replacingOccurrences(of: "#include <malloc.h>", with: "#include <stdlib.h>")
            for v in ["0xff", "0"] {
                out = out.replacingOccurrences(of: "    mallopt( M_PERTURB, \(v) );\n",
                                               with: "#ifdef M_PERTURB\n    mallopt( M_PERTURB, \(v) );\n#endif\n")
            }
            return out
        }

        // sysfs/ntdll: declaraciones fuera de #ifdef linux.
        edit("dlls/ntdll/unix/system.c") { s in
            var out = s
            let a = "static BOOL sysfs_parse_bitmap(const char *filename, ULONG_PTR *mask);"
            let b = "static void fill_performance_core_info(void);"
            if out.contains(a) && !out.contains("#ifndef linux\nstatic BOOL sysfs_parse_bitmap") {
                out = out.replacingOccurrences(of: a, with: a + "\n#ifndef linux\nstatic BOOL sysfs_parse_bitmap(const char *filename, ULONG_PTR *mask) { return FALSE; }\n#endif", options: [], range: out.range(of: a))
            }
            if let r = out.range(of: b), !out.contains("#ifndef linux\nstatic void fill_performance_core_info") {
                out = out.replacingOccurrences(of: b, with: b + "\n#ifndef linux\nstatic void fill_performance_core_info(void) {}\n#endif", options: [], range: r)
            }
            return out
        }

        // Cabeceros de kernel ntsync copiados por GE.
        for rel in ["dlls/ntdll/unix/ntsync_tmp.h", "server/ntsync_tmp.h"] {
            edit(rel) { s in
                guard s.contains("#include <linux/types.h>") else { return s }
                return s.replacingOccurrences(of: "#include <linux/types.h>",
                                              with: "#include <stdint.h>\ntypedef uint32_t __u32;\ntypedef uint16_t __u16;\ntypedef uint8_t __u8;\ntypedef uint64_t __u64;")
            }
        }

        // EGL/DRM no existe en macOS: stubs para los símbolos usados fuera del guard.
        edit("dlls/win32u/opengl.c") { s in
            let needle = "#else /* SONAME_LIBEGL */\n\nstatic BOOL egl_init( const struct opengl_driver_funcs **driver_funcs )\n"
            guard s.contains(needle), !s.contains("MacProt: stubs EGL") else { return s }
            let stub = "#else /* SONAME_LIBEGL */\n\n/* MacProt: stubs EGL/DRM para macOS. */\n" +
                "struct framebuffer_surface { struct opengl_drawable base; struct opengl_drawable *target; };\n" +
                "static struct framebuffer_surface *framebuffer_from_opengl_drawable( struct opengl_drawable *base ) { return (struct framebuffer_surface *)base; }\n" +
                "static const struct opengl_drawable_funcs framebuffer_surface_funcs;\n" +
                "static struct opengl_drawable *framebuffer_surface_create( int format, struct client_surface *client, struct opengl_drawable *target ) { return NULL; }\n" +
                "static BOOL needs_framebuffer_surface( HWND hwnd ) { return FALSE; }\n\n" +
                "static BOOL egl_init( const struct opengl_driver_funcs **driver_funcs )\n"
            return s.replacingOccurrences(of: needle, with: stub)
        }

        // 0197-xinput-automatic-sony-fallback.patch viene de otra versión de Wine:
        // su hunk de declaración no aplica, pero el del bucle sí. Lo completamos.
        edit("dlls/win32u/rawinput.c") { s in
            let needle = "    struct device *device, *next;"
            guard s.contains("LIST_FOR_EACH_ENTRY_SAFE( consumer, next_consumer"),
                  s.contains(needle), !s.contains("struct sony_consumer *consumer, *next_consumer;") else { return s }
            return s.replacingOccurrences(of: needle,
                                          with: needle + "\n    struct sony_consumer *consumer, *next_consumer;",
                                          options: [], range: s.range(of: needle))
        }

        // gettid() es Linux-only.
        edit("dlls/win32u/vulkan.c") { s in
            let needle = "    int unix_tid = gettid();"
            guard s.contains(needle), !s.contains("pthread_threadid_np") else { return s }
            return s.replacingOccurrences(of: needle, with: """
#ifdef __linux__
    int unix_tid = gettid();
#else
    uint64_t tid64 = 0;
    pthread_threadid_np( NULL, &tid64 );
    int unix_tid = (int)tid64;
#endif
""")
        }

        // Falta pthread.h en un cabecero de GE.
        edit("dlls/winegstreamer/media-converter/media-converter.h") { s in
            s.contains("pthread_mutex_t") && !s.contains("#include <pthread.h>")
                ? "#include <pthread.h>\n\n" + s : s
        }

        // En macOS no se usa el preloader ELF.
        edit("loader64/Makefile.in") { s in
            s.replacingOccurrences(of: "PROGRAMS = wine64 wine64-preloader", with: "PROGRAMS = wine64")
             .replacingOccurrences(of: "INSTALL_LIB = wine64 wine64-preloader", with: "INSTALL_LIB = wine64")
             .replacingOccurrences(of: "wine64_preloader_OBJS = preloader.o", with: "wine64_preloader_OBJS = preloader.o preloader_mac.o")
        }
        log("  Parches de portabilidad macOS aplicados al árbol de Wine")
    }

    static func verifyTools(settings: AppSettings) throws {
        let tools: [(String, String)] = [
            ("git", settings.gitPath),
            ("patch", settings.patchPath),
            ("make", "/usr/bin/make"),
            ("clang", "/usr/bin/clang")
        ]
        for (name, path) in tools where resolve(name, preferred: path) == nil {
            throw BuildError.missingTool(name)
        }
    }

    /// Descarga GE-Proton (árbol de parches) y el Wine de Valve, aplica los grupos y compila.
    static func build(release: ProtonRelease,
                      settings: AppSettings,
                      groups: [PatchGroup],
                      log: @escaping (String) -> Void,
                      progress: ((Double, String) -> Void)? = nil) throws -> InstalledRuntime {
        let gnuTools = try BundledBuildTools.prepare(log: log)
        try verifyTools(settings: settings)
        let git = resolve("git", preferred: settings.gitPath)!
        let patch = resolve("patch", preferred: settings.patchPath)!

        let tag = release.tag
        let geRepo = settings.sourceRoot + "/GE-Proton-\(tag)"
        let wineRepo = settings.sourceRoot + "/Wine-\(tag)"
        let buildDir = settings.buildRoot + "/\(tag)"
        let runtime = settings.runtimeRoot + "/" + tag
        let bin = runtime + "/bin"
        // Prefijo de compilación sin espacios; Make de Wine no escapa bien las -D...=\"...\".
        let cfgPrefix = NSHomeDirectory() + "/MacProt/Runtimes/" + tag

        try FileManager.default.createDirectory(atPath: settings.sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: settings.buildRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: cfgPrefix, withIntermediateDirectories: true)

        // 1. Árbol de parches de GE-Proton en este tag.
        if !FileManager.default.fileExists(atPath: geRepo) {
            progress?(0.05, "Clonando GE-Proton \(tag)…")
            let r = shellRun(git, args: ["clone", "--depth", "1", "--branch", tag, geRepoURL, geRepo]) { log($0) }
            guard r.ok else { throw BuildError.failed("git clone GE-Proton", r) }
        } else {
            log("Reutilizando \(geRepo)")
        }
        let tagCommit = shellRun(git, args: ["-C", geRepo, "rev-parse", "--verify", "refs/tags/\(tag)^{commit}"])
        let headCommit = shellRun(git, args: ["-C", geRepo, "rev-parse", "HEAD"])
        guard tagCommit.ok, headCommit.ok,
              tagCommit.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == headCommit.stdout.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw BuildError.failed("tag GE-Proton", ShellResult(code: 1, stdout: "", stderr: "El checkout \(geRepo) no corresponde al tag \(tag)."))
        }
        let stagingCommit = try gitlink("wine-staging", in: geRepo, revision: "refs/tags/\(tag)", git: git)
        let wineCommit = try gitlink("wine", in: geRepo, revision: "refs/tags/\(tag)", git: git)
        let wineURL = submoduleURL("wine", in: geRepo, revision: "refs/tags/\(tag)", git: git, fallback: settings.wineSourceURL)
        let stagingURL = submoduleURL("wine-staging", in: geRepo, revision: "refs/tags/\(tag)", git: git, fallback: "https://github.com/wine-staging/wine-staging")

        // 1b. Wine-Staging: protonprep-valve-staging.sh aplica cientos de
        // parches de staging desde `../wine-staging` (relativo al árbol Wine).
        // Sin ellos faltan símbolos como `state_lock` o `current_state` y
        // los parches GE quedan a medias (xinput1_3/main.c no compila).
        let sharedStaging = settings.sourceRoot + "/wine-staging"
        let sharedHead = shellRun(git, args: ["-C", sharedStaging, "rev-parse", "HEAD"])
        let sharedMatches = sharedHead.ok && sharedHead.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == stagingCommit
        let stagingRepo = sharedMatches ? sharedStaging : settings.sourceRoot + "/wine-staging-" + stagingCommit
        if !FileManager.default.fileExists(atPath: stagingRepo + "/staging/patchinstall.py") {
            let commit = stagingCommit
            progress?(0.12, "Clonando Wine-Staging \(commit)…")
            let r = shellRun(git, args: ["clone", "--filter=blob:none", "--no-checkout",
                                         stagingURL, stagingRepo]) { log($0) }
            guard r.ok else { throw BuildError.failed("git clone wine-staging", r) }
            let co = shellRun(git, args: ["-C", stagingRepo, "checkout", "-q", commit]) { log($0) }
            guard co.ok else { throw BuildError.failed("git checkout wine-staging", co) }
        }
        let stagingHead = shellRun(git, args: ["-C", stagingRepo, "rev-parse", "HEAD"])
        guard stagingHead.ok, stagingHead.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == stagingCommit else {
            throw BuildError.failed("versión Wine-Staging", ShellResult(code: 1, stdout: "", stderr: "Se esperaba \(stagingCommit) en \(stagingRepo)."))
        }

        // 2. Wine base. GE-Proton fija un commit exacto en su gitlink; la punta
        // de `proton_11.0` puede haber avanzado y romper el contexto de los
        // parches (p. ej. ya no tiene `state_lock` en xinput1_3/main.c).
        log("\(tag): Wine \(wineCommit) (\(wineURL))")
        log("\(tag): Wine-Staging \(stagingCommit) (\(stagingURL))")
        if !FileManager.default.fileExists(atPath: wineRepo + "/.git") {
            progress?(0.15, "Clonando Wine (\(wineCommit))…")
            let r = shellRun(git, args: ["clone", "--filter=blob:none", "--no-checkout",
                                         wineURL, wineRepo]) { log($0) }
            guard r.ok else { throw BuildError.failed("git clone Wine", r) }
        } else {
            log("Limpiando \(wineRepo) antes de aplicar parches…")
        }
        let present = shellRun(git, args: ["-C", wineRepo, "cat-file", "-e", wineCommit + "^{commit}"])
        if !present.ok {
            let fetch = shellRun(git, args: ["-C", wineRepo, "fetch", "--depth", "1", wineURL, wineCommit]) { log($0) }
            guard fetch.ok else { throw BuildError.failed("git fetch Wine", fetch) }
        }
        let reset = shellRun(git, args: ["-C", wineRepo, "reset", "--hard", wineCommit]) { log($0) }
        guard reset.ok else { throw BuildError.failed("git reset Wine \(wineCommit)", reset) }
        let wineHead = shellRun(git, args: ["-C", wineRepo, "rev-parse", "HEAD"])
        guard wineHead.ok, wineHead.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == wineCommit else {
            throw BuildError.failed("versión Wine", ShellResult(code: 1, stdout: "", stderr: "No se pudo seleccionar el commit de Wine."))
        }
        let clean = shellRun(git, args: ["-C", wineRepo, "clean", "-fdx"]) { log($0) }
        guard clean.ok else { throw BuildError.failed("git clean Wine", clean) }

        // 3. Parches GE + portabilidad macOS.
        log("==> Fase: aplicando parches de GE-Proton sobre \(wineRepo)")
        progress?(0.3, "Aplicando parches…")
        let applied = PatchEngine.applyGroups(repoRoot: geRepo, wineRoot: wineRepo, stagingRoot: stagingRepo,
                                              groups: groups, patchBinary: patch, gitBinary: git, log: log)
        applyMacOSPortabilityPatches(in: wineRepo, log: log)
        fixQuotedDirsDuringConfigure(in: wineRepo, log: log)
        log("Parches: \(applied.applied.count) aplicados, \(applied.skipped.count) ya incluidos, \(applied.failed.count) fallidos.")
        if !applied.failed.isEmpty {
            throw BuildError.failed("parches GE-Proton", ShellResult(code: 1, stdout: "", stderr: "\(applied.failed.count) parches fallaron. Primer fallo: \(applied.failed[0]). Esta versión necesita adaptar los parches antes de compilar."))
        }

        // 4. Generar configure y configurar.
        log("==> Fase: configurando Wine (esto tarda varios minutos)")
        progress?(0.45, "Configurando Wine…")
        var toolEnv: [String: String] = [
            "CC": "/usr/bin/clang", "CXX": "/usr/bin/clang++",
            "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/true"
        ]
        let peBin = try ensurePECrossCompiler(log: log)
        toolEnv["PATH"] = peBin + ":" + gnuTools + "/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        toolEnv["BISON_PKGDATADIR"] = gnuTools + "/opt/bison/share/bison"
        toolEnv["M4"] = gnuTools + "/bin/m4"
        toolEnv["ACLOCAL_PATH"] = gnuTools + "/opt/automake/share/aclocal:" + gnuTools + "/opt/bison/share/aclocal"
        toolEnv["PKG_CONFIG_PATH"] = gnuTools + "/opt/vulkan-loader/lib/pkgconfig:" + gnuTools + "/opt/freetype/lib/pkgconfig"

        let autogen = wineRepo + "/autogen.sh"
        if FileManager.default.fileExists(atPath: autogen) {
            let ag = shellRun("/bin/bash", args: [autogen], cwd: wineRepo, env: toolEnv) { log($0) }
            guard ag.ok else { throw BuildError.failed("autogen.sh", ag) }
        }
        let configure = wineRepo + "/configure"
        guard FileManager.default.isExecutableFile(atPath: configure) else {
            throw BuildError.failed("configure", ShellResult(code: 1, stdout: "", stderr: "No existe \(configure)"))
        }
        // El loader se empaqueta junto al runtime. Se configura con nombre simple
        // para que dlopen lo resuelva mediante DYLD_LIBRARY_PATH al ejecutar.
        let vulkanLoaders = [gnuTools + "/opt/vulkan-loader/lib/libvulkan.1.dylib"]
        let vulkanLoader = vulkanLoaders.first { FileManager.default.fileExists(atPath: $0) }
        if let vulkanLoader {
            toolEnv["ac_cv_lib_soname_vulkan"] = "libvulkan.1.dylib"
            log("  Vulkan: loader \(vulkanLoader)")
        } else {
            log("  Aviso: no se encontró loader Vulkan; Wine saldrá sin soporte Vulkan")
        }
        // `x86_64` activa los DLL PE; llvm-mingw aporta el cross-compilador clang/lld.
        let cfgArgs = [configure, "--prefix=\(cfgPrefix)", "--enable-win64",
                       "--enable-archs=x86_64", "--with-mingw=llvm-mingw"]
        let cfg = shellRun("/bin/bash", args: cfgArgs, cwd: wineRepo, env: toolEnv) { log($0) }
        guard cfg.ok else { throw BuildError.failed("configure", cfg) }

        // Verificación dura: un runtime sin SONAME_LIBVULKAN arranca pero DXVK
        // muere al crear el device. No dejamos pasar ese build.
        let configHeader = wineRepo + "/include/config.h"
        guard var cfgText = try? String(contentsOfFile: configHeader, encoding: .utf8) else {
            throw BuildError.failed("config.h", ShellResult(code: 1, stdout: "", stderr: "No existe \(configHeader)"))
        }
        if !cfgText.contains("#define SONAME_LIBVULKAN") {
            guard let vulkanLoader else {
                throw BuildError.failed("Vulkan", ShellResult(code: 1, stdout: "",
                    stderr: "Wine se configuró sin Vulkan y no hay loader del sistema; DXVK no funcionaría"))
            }
            cfgText = cfgText.replacingOccurrences(of: "/* #undef SONAME_LIBVULKAN */",
                                                   with: "#define SONAME_LIBVULKAN \"libvulkan.1.dylib\"")
            guard cfgText.contains("#define SONAME_LIBVULKAN") else {
                throw BuildError.failed("Vulkan", ShellResult(code: 1, stdout: "",
                    stderr: "No se pudo definir SONAME_LIBVULKAN en config.h"))
            }
            try cfgText.write(toFile: configHeader, atomically: true, encoding: .utf8)
            log("  Vulkan: SONAME_LIBVULKAN configurado para loader empaquetado (\(vulkanLoader))")
        }

        restoreQuotedDirsAfterConfigure(in: wineRepo, log: log)
        // config.status再生でMakefileを作り直す。
        let cs = shellRun("/bin/bash", args: [wineRepo + "/config.status"], cwd: wineRepo, env: toolEnv) { log($0) }
        guard cs.ok else { throw BuildError.failed("config.status", cs) }

        // loader64/wine_info.plist no se genera: lo creamos como el de loader.
        let plistSrc = wineRepo + "/loader/wine_info.plist.in"
        let plistDst = wineRepo + "/loader64/wine_info.plist"
        if FileManager.default.fileExists(atPath: plistSrc) {
            let p = try? String(contentsOfFile: plistSrc, encoding: .utf8)
            let filled = p?
                .replacingOccurrences(of: "@bindir@", with: cfgPrefix + "/bin")
                .replacingOccurrences(of: "@PACKAGE_STRING@", with: "Wine 11.0")
                .replacingOccurrences(of: "@PACKAGE_VERSION@", with: "11.0")
            try? filled?.write(toFile: plistDst, atomically: true, encoding: .utf8)
        }

        log("==> Fase: compilando Wine con \(settings.jobs) trabajos (esto tarda bastante)")
        progress?(0.55, "Compilando Wine (\(settings.jobs) trabajos)…")
        let make = resolve("make", preferred: "/usr/bin/make")!
        var makeEnv = toolEnv
        makeEnv.removeValue(forKey: "PE_ARCHS")
        let bison = gnuTools + "/bin/bison"
        if FileManager.default.isExecutableFile(atPath: bison) {
            // Algunas reglas usan `bison` literal; lo fijamos en el Makefile generado.
            if let mk = try? String(contentsOfFile: wineRepo + "/Makefile", encoding: .utf8) {
                try? mk.replacingOccurrences(of: "BISON = bison", with: "BISON = \(bison)")
                    .write(toFile: wineRepo + "/Makefile", atomically: true, encoding: .utf8)
            }
        }
        patchExtraIncludes(in: wineRepo, log: log)

        // Wine genera las cabeceras IDL (wtypes.h, objidl.h, propidl.h…) con
        // su propio widl. Si `make -jN` empieza antes, las reglas PE caen en
        // las cabeceras WIDL de llvm-mingw (WINBOOL/WINOLEAPI desconocidos).
        // Generarlas primero evita la carrera sin tocar el árbol a mano.
        let headerTargets: [String]
        if let mk = try? String(contentsOfFile: wineRepo + "/Makefile", encoding: .utf8) {
            headerTargets = Set(mk.split(separator: "\n").compactMap { line in
                guard line.hasPrefix("include/"), let colon = line.firstIndex(of: ":") else { return nil }
                let target = String(line[..<colon])
                return target.hasSuffix(".h") ? target : nil
            }).sorted()
        } else {
            headerTargets = []
        }
        if !headerTargets.isEmpty {
            log("==> Generando \(headerTargets.count) cabeceras IDL de Wine")
            let hdr = shellRun(make, args: ["-j\(settings.jobs)"] + headerTargets + ["BISON=\(bison)"],
                               cwd: wineRepo, env: makeEnv) { log($0) }
            guard hdr.ok else { throw BuildError.failed("cabeceras IDL", hdr) }
            // `make` puede regenerar el Makefile al ejecutar estas reglas.
            patchExtraIncludes(in: wineRepo, log: log)
        }

        let bld = shellRun(make, args: ["-j\(settings.jobs)", "BISON=\(bison)"], cwd: wineRepo, env: makeEnv) { log($0) }
        guard bld.ok else { throw BuildError.failed("make", bld) }

        log("==> Fase: instalando runtime en \(runtime)")
        progress?(0.85, "Instalando runtime…")
        let ins = shellRun(make, args: ["install", "BISON=\(bison)"], cwd: wineRepo, env: makeEnv) { log($0) }
        guard ins.ok else { throw BuildError.failed("make install", ins) }

        // Copiar el runtime del prefijo sin espacios a la ruta de la app.
        if cfgPrefix != runtime {
            try? FileManager.default.removeItem(atPath: runtime)
            try? FileManager.default.createDirectory(atPath: runtime, withIntermediateDirectories: true)
            let cp = shellRun("/bin/cp", args: ["-a", cfgPrefix + "/.", runtime + "/"]) { log($0) }
            guard cp.ok else { throw BuildError.failed("copiar runtime", cp) }
        }

        // Copia loader e ICD Vulkan al runtime para que quede reubicable.
        let vulkanDir = runtime + "/Vulkan"
        let frameworkDir = vulkanDir + "/Frameworks"
        try FileManager.default.createDirectory(atPath: frameworkDir, withIntermediateDirectories: true)
        let runtimeLib = runtime + "/lib/macprot-deps"
        if FileManager.default.fileExists(atPath: runtimeLib) { try FileManager.default.removeItem(atPath: runtimeLib) }
        try FileManager.default.copyItem(atPath: gnuTools + "/runtime-lib", toPath: runtimeLib)
        for (source, destination) in [(gnuTools + "/opt/vulkan-loader/lib/libvulkan.1.dylib", vulkanDir + "/libvulkan.1.dylib"), (gnuTools + "/opt/molten-vk/lib/libMoltenVK.dylib", frameworkDir + "/libMoltenVK.dylib")] {
            if FileManager.default.fileExists(atPath: destination) { try FileManager.default.removeItem(atPath: destination) }
            try FileManager.default.copyItem(atPath: (source as NSString).resolvingSymlinksInPath, toPath: destination)
        }
        let icd = ["file_format_version":"1.0.0", "ICD":["library_path":"Frameworks/libMoltenVK.dylib", "api_version":"1.4.0", "is_portability_driver":true]] as [String: Any]
        let icdData = try JSONSerialization.data(withJSONObject: icd, options: [.prettyPrinted, .sortedKeys])
        try icdData.write(to: URL(fileURLWithPath: vulkanDir + "/MoltenVK_icd.json"), options: .atomic)

        // 5. Instalador del runtime (MoltenVK empaquetado + metadatos).
        let installed = Installer.installRuntime(tag: tag, path: runtime, groups: groups,
                                                 wineSourceURL: wineURL,
                                                 wineCommit: wineCommit,
                                                 wineStagingCommit: stagingCommit)
        progress?(1.0, "Listo: \(runtime)")
        _ = buildDir
        _ = bin
        return installed
    }
}
