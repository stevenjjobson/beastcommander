"""Build the CurseForge upload: BeastCommander-<version>.zip with a single BeastCommander/ folder inside.

usage: python -I tools/build_release.py [out_dir]     (out_dir defaults to ../release/BeastCommander)

Leaves out what only matters for development: tools/, preview.png, git files, README.md, .pkgmeta and Python caches.
"""
import re
import sys
import zipfile
from pathlib import Path

ADDON = Path(__file__).resolve().parent.parent
NAME = ADDON.name
SKIP_DIRS = {"tools", "__pycache__", ".git"}
SKIP_FILES = {"preview.png", ".pkgmeta", ".gitignore", ".gitattributes", "README.md", "Pet Abilities.txt"}


def version():
    toc = (ADDON / f"{NAME}.toc").read_text(encoding="utf-8")
    m = re.search(r"^## Version:\s*(\S+)", toc, re.M)
    if not m:
        sys.exit("no ## Version in the .toc")
    return m.group(1)


def files():
    for p in sorted(ADDON.rglob("*")):
        rel = p.relative_to(ADDON)
        if p.is_dir() or rel.parts[0] in SKIP_DIRS or any(part in SKIP_DIRS for part in rel.parts):
            continue
        if rel.name in SKIP_FILES or p.suffix in (".py", ".pyc"):
            continue
        yield p, rel


def check_toc(listed):
    """Every file the .toc loads must be in the zip."""
    toc = (ADDON / f"{NAME}.toc").read_text(encoding="utf-8")
    for line in toc.splitlines():
        line = line.strip()
        if line and not line.startswith("#") and (ADDON / line).as_posix() not in listed:
            sys.exit(f"the .toc lists {line}, which isn't there")


def main():
    out_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else ADDON.parent / "release" / NAME
    out_dir.mkdir(parents=True, exist_ok=True)
    out = out_dir / f"{NAME}-{version()}.zip"
    entries = list(files())
    check_toc({p.as_posix() for p, _ in entries})
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for p, rel in entries:
            z.write(p, f"{NAME}/{rel.as_posix()}")
    print(f"wrote {out} ({len(entries)} files, {out.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
