#!/usr/bin/env python3
"""Reject thin Mach-O files and dependencies on the build machine.

Scans nested Python extensions and libraries as well as executable entry points.
No software is executed and no files are modified.
"""
import argparse
from pathlib import Path
import struct
import subprocess
import re

MACHO_MAGICS = {0xFEEDFACE, 0xCEFAEDFE, 0xFEEDFACF, 0xCFFAEDFE,
                0xCAFEBABE, 0xBEBAFECA, 0xCAFEBABF, 0xBFBAFECA}


MACOS_FLOOR = (13, 3, 0)
ARCHES = ("arm64", "x86_64")


def parse_macos_minimum(load_commands):
    values = []
    for block in re.split(r"Load command \d+", load_commands):
        if not re.search(r"\bcmd LC_(?:BUILD_VERSION|VERSION_MIN_MACOSX)\b", block):
            continue
        if "LC_BUILD_VERSION" in block:
            platform = re.search(r"^\s+platform (\S+)$", block, re.M)
            if not platform or platform[1] not in ("1", "MACOS"):
                raise ValueError("expected macOS LC_BUILD_VERSION platform")
        minimum = re.search(r"^\s+(?:minos|version) (\d+\.\d+(?:\.\d+)?)$", block, re.M)
        if not minimum:
            raise ValueError("missing native minimum version")
        parts = tuple(map(int, minimum[1].split(".")))
        values.append(parts + (0,) * (3 - len(parts)))
    if len(values) != 1:
        raise ValueError("missing or ambiguous native minimum version")
    return values[0]


def verify_main_minimum(path):
    for arch in ARCHES:
        commands = subprocess.check_output(["otool", "-arch", arch, "-l", str(path)], text=True)
        if parse_macos_minimum(commands) != MACOS_FLOOR:
            raise ValueError(f"{path}: main {arch} was not compiled for macOS 13.3")
    return True


def verify(root):
    root = Path(root)
    paths = [root] if root.is_file() else sorted(root.rglob('*'))
    checked = []
    failures = []
    for path in paths:
        if not path.is_file() or path.is_symlink():
            continue
        with path.open('rb') as stream:
            header = stream.read(4)
        if len(header) != 4 or struct.unpack('>I', header)[0] not in MACHO_MAGICS:
            continue
        arches = subprocess.check_output(['lipo', '-archs', str(path)], text=True).split()
        if set(arches) != {'arm64', 'x86_64'}:
            failures.append(f'{path}: expected arm64 + x86_64, found {arches}')
        libraries = subprocess.check_output(['otool', '-L', str(path)], text=True)
        for line in libraries.splitlines():
            if not line.startswith('\t'):
                continue
            dependency = line.strip().split(' (compatibility version', 1)[0]
            if dependency.startswith('/') and not dependency.startswith(('/usr/lib/', '/System/Library/')):
                failures.append(f'{path}: external dependency {dependency}')
            if dependency.startswith('@loader_path/'):
                target = (path.parent / dependency[len('@loader_path/'):]).resolve()
                if not target.exists() or not target.is_relative_to(root.resolve()):
                    failures.append(f'{path}: missing or external relative dependency {dependency}')
        for arch in ARCHES:
            load_commands = subprocess.check_output(["otool", "-arch", arch, "-l", str(path)], text=True)
            try:
                minimum = parse_macos_minimum(load_commands)
                if minimum > MACOS_FLOOR:
                    failures.append(f"{path}: {arch} declares macOS {minimum}; candidate floor is 13.3")
            except ValueError as exc:
                failures.append(f"{path}: {arch}: {exc}")
        checked.append(str(path))
    if not checked:
        failures.append(f'{root}: no Mach-O programs or libraries found')
    if failures:
        raise ValueError('\n'.join(failures))
    return checked


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('paths', nargs='+')
    args = parser.parse_args()
    try:
        for path in args.paths:
            checked = verify(path)
            print(f'{path}: {len(checked)} universal Mach-O files; no external absolute dependencies')
    except (ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f'Universal bundle validation failed: {error}\n')
