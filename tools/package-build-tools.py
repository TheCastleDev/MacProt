#!/usr/bin/env python3
"""Prepare the GNU tools payload for the manager on the build machine."""
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def output(*args):
    return subprocess.check_output(args, text=True).strip()


brew = shutil.which("brew") or next((p for p in ("/usr/local/bin/brew", "/opt/homebrew/bin/brew") if Path(p).exists()), None)
if not brew:
    raise SystemExit("Falta Homebrew en la máquina que empaqueta las herramientas.")
prefix = Path(output(brew, "--prefix"))
formulas = ["autoconf", "automake", "bison", "flex", "gettext", "libtool", "m4", "pkgconf", "vulkan-loader", "molten-vk", "freetype"]
destination = Path(sys.argv[1]).resolve()
destination.parent.mkdir(parents=True, exist_ok=True)

with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary) / "gnu"
    (root / "bin").mkdir(parents=True)
    (root / "opt").mkdir()
    pending = list(formulas)
    copied = {}
    while pending:
        formula = pending.pop()
        if formula in copied:
            continue
        source = (prefix / "opt" / formula).resolve(strict=True)
        target = root / "Cellar" / source.parent.name / source.name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(source, target, symlinks=True)
        copied[formula] = (source, target)
        (root / "opt" / formula).symlink_to(os.path.relpath(target, root / "opt"))
        for item in target.rglob("*"):
            if item.is_symlink() or not item.is_file() or "share" in item.relative_to(target).parts:
                continue
            with item.open("rb") as stream:
                magic = stream.read(4)
            if magic not in (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
                continue
            for line in output("/usr/bin/otool", "-L", str(item)).splitlines()[1:]:
                dep = line.strip().split(" (", 1)[0]
                if dep.startswith(str(prefix / "opt") + "/"):
                    pending.append(dep.split("/")[4 if str(prefix) == "/usr/local" else 4])
                elif dep.startswith(str(prefix / "Cellar") + "/"):
                    pending.append(Path(dep).relative_to(prefix / "Cellar").parts[0])

    # Rewrite Mach-O dependencies to paths relative to each bundled library.
    for source, target in copied.values():
        for item in target.rglob("*"):
            if item.is_symlink() or not item.is_file() or "share" in item.relative_to(target).parts:
                continue
            with item.open("rb") as stream:
                magic = stream.read(4)
            if magic not in (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
                continue
            changes = []
            for line in output("/usr/bin/otool", "-L", str(item)).splitlines()[1:]:
                dep = line.strip().split(" (", 1)[0]
                if dep.startswith("@rpath/") and (source / "lib" / Path(dep).name).exists():
                    real = (source / "lib" / Path(dep).name).resolve()
                elif dep.startswith(str(prefix) + "/"):
                    real = Path(dep).resolve()
                else:
                    continue
                match = next(((src, dst) for src, dst in copied.values() if real.is_relative_to(src)), None)
                if match is None:
                    raise SystemExit(f"Dependencia sin incluir: {dep}")
                src, dst = match
                relative = os.path.relpath(dst / real.relative_to(src), item.parent)
                changes.extend(["-change", dep, "@loader_path/" + relative])
            if changes:
                subprocess.run(["/usr/bin/install_name_tool", *changes, str(item)], check=True)
                subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(item)], check=True)
    for formula in formulas:
        _, target = copied[formula]
        for item in (target / "bin").glob("*"):
            link = root / "bin" / item.name
            if not link.exists() and not link.is_symlink():
                link.symlink_to(os.path.relpath(item, link.parent))
    # Collect FreeType and its non-system dependencies for the built Wine runtime.
    runtime_lib = root / "runtime-lib"
    runtime_lib.mkdir()
    queue = [prefix / "opt/freetype/lib/libfreetype.6.dylib"]
    seen = set()
    while queue:
        path = queue.pop().resolve()
        if path in seen:
            continue
        seen.add(path)
        dest = runtime_lib / path.name
        shutil.copy2(path, dest)
        changes = []
        for line in output("/usr/bin/otool", "-L", str(path)).splitlines()[1:]:
            dep = line.strip().split(" (", 1)[0]
            if dep.startswith(str(prefix) + "/"):
                child = Path(dep).resolve()
            elif dep.startswith("@rpath/") and (path.parent / Path(dep).name).exists():
                child = (path.parent / Path(dep).name).resolve()
            else:
                continue
            if child != path:
                queue.append(child)
                changes.extend(["-change", dep, "@loader_path/" + child.name])
        subprocess.run(["/usr/bin/install_name_tool", "-id", "@rpath/" + path.name, *changes, str(dest)], check=True)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(dest)], check=True)
    (root / "prefix.txt").write_text(str(prefix))
    subprocess.run(["/usr/bin/tar", "-czf", str(destination), "-C", temporary, "gnu"], check=True)
