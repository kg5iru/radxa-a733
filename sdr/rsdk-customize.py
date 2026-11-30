#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Add the SX1255/MMDVM stack to an rsdk checkout before `rsdk build`.

rsdk leaves two places in src/share/rsdk/build/rootfs.jsonnet for image
customization: a package list and a list of customize hooks. This script
fills them in, and stages the sources and installer under
src/libexec/rsdk/build/, which rsdk copies into the new rootfs before any
package is installed.

    sdr/rsdk-customize.py --rsdk . --sdr sdr --sources sdr-src --hat m17
"""

from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

PACKAGES_MARKER = '// "nano",'
HOOKS_MARKER = "// Adding additional customization commands"
INSTALLER_DIR = "usr/local/share/radxa-a733-sdr"
HATS = ("sxceiver", "sxceiver-v1.0", "m17", "none")


def read_packages(path: Path) -> list[str]:
    packages = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            packages.append(line)
    return packages


def insert_after_line(text: str, marker: str, addition: str) -> str:
    """Insert addition after the line containing marker, keeping its indent."""
    lines = text.splitlines(keepends=True)
    hits = [i for i, line in enumerate(lines) if marker in line]
    if len(hits) != 1:
        raise SystemExit(f"expected one '{marker}' in rootfs.jsonnet, found {len(hits)}")
    index = hits[0]
    indent = lines[index][: len(lines[index]) - len(lines[index].lstrip())]
    block = "".join(f"{indent}{line}\n" for line in addition.splitlines())
    return "".join(lines[: index + 1]) + block + "".join(lines[index + 1 :])


def insert_before_line(text: str, marker: str, addition: str) -> str:
    lines = text.splitlines(keepends=True)
    hits = [i for i, line in enumerate(lines) if marker in line]
    if len(hits) != 1:
        raise SystemExit(f"expected one '{marker}' in rootfs.jsonnet, found {len(hits)}")
    index = hits[0]
    indent = lines[index][: len(lines[index]) - len(lines[index].lstrip())]
    block = "".join(f"{indent}{line}\n" for line in addition.splitlines())
    return "".join(lines[:index]) + block + "".join(lines[index:])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--rsdk", type=Path, required=True, help="rsdk checkout")
    parser.add_argument("--sdr", type=Path, required=True, help="this repository's sdr/ directory")
    parser.add_argument(
        "--sources",
        type=Path,
        required=True,
        help="directory holding SoapySX-M17-HAT (with submodules) and MMDVM-Display",
    )
    parser.add_argument("--hat", choices=HATS, required=True)
    parser.add_argument("--jobs", type=int, default=0, help="build jobs inside the image (0: all CPUs)")
    args = parser.parse_args()

    rootfs = args.rsdk / "src/share/rsdk/build/rootfs.jsonnet"
    stage = args.rsdk / "src/libexec/rsdk/build"
    if not rootfs.is_file() or not stage.is_dir():
        raise SystemExit(f"{args.rsdk} does not look like an rsdk checkout")

    for name in ("SoapySX-M17-HAT", "MMDVM-Display"):
        if not (args.sources / name / ".git").exists():
            raise SystemExit(f"missing source checkout {args.sources / name}")

    # Sources go where the SoapySX-M17-HAT README expects them.
    for name in ("SoapySX-M17-HAT", "MMDVM-Display"):
        dest = stage / "usr/src" / name
        if dest.exists():
            shutil.rmtree(dest)
        shutil.copytree(args.sources / name, dest, symlinks=True)

    installer = stage / INSTALLER_DIR
    if installer.exists():
        shutil.rmtree(installer)
    shutil.copytree(args.sdr, installer, symlinks=True)

    text = rootfs.read_text(encoding="utf-8")
    if "radxa-a733-sdr" in text:
        raise SystemExit(f"{rootfs} is already customized")

    packages = read_packages(args.sdr / "packages.txt")
    text = insert_after_line(text, PACKAGES_MARKER, "\n".join(f'"{p}",' for p in packages))

    jobs = f" --jobs {args.jobs}" if args.jobs > 0 else ""
    hook = (
        "// radxa-a733-sdr: build the SX1255/MMDVM stack inside the new rootfs.\n"
        f"'chroot \"$1\" /{INSTALLER_DIR}/install-sdr-stack.sh --no-apt --hat {args.hat}{jobs}',"
    )
    text = insert_before_line(text, HOOKS_MARKER, hook)
    rootfs.write_text(text, encoding="utf-8")

    print(f"Customized {rootfs}: {len(packages)} packages, HAT profile {args.hat}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
