#!/usr/bin/env python3
"""Materialize explicit argv plans from verified local source correspondence.

Planning is not a build or license clearance. No command spawned here downloads,
executes a previous binary, installs a system runtime or signs with a keychain.
The descriptor verifies actual archive bytes only on explicit --check-inputs.
A separate authorized native lane must execute reviewed plans, provide remaining
exact build tools, isolate writes/network and verify output from those inputs.
"""
import argparse
import hashlib
import json
import re
import shlex
import sys
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[2]
DOC = ROOT / "docs/full-desktop-rebuild-recipe-projection.json"
MANIFEST = ROOT / "docs/release-source-closure-inventory.json"
LOCK = ROOT / "docs/runtime-dependency-lock.json"
CC = ROOT / "script/runtime-closure/ffmpeg"
CC_SHA = "c84ce8b18bf139a416e047ebc72d7f2dbd2f42bf2f2dc2f9c5d991960d4d29fe"


def check(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def exact_input(path, size, expected):
    check(not path.is_symlink() and path.is_file()
          and path.stat().st_size == size and sha(path) == expected,
          "source-input mismatch: " + path.name)


def input_path(base, name):
    rel = PurePosixPath(name)
    check(not rel.is_absolute() and rel.as_posix() == name
          and all(v not in (".", "..") for v in rel.parts)
          and "\\" not in name, "unsafe source-input path")
    path = base
    for part in rel.parts:
        path /= part
        check(not path.is_symlink(), "symlink refused in source input")
    check(path.resolve(strict=True).is_relative_to(base), "source input escapes root")
    return path


def verify_inputs(base, manifest):
    check(not base.is_symlink() and base.is_dir(), "expected actual source-input root")
    base = base.resolve(strict=True)
    records = manifest["source_archive_inventory"]
    for row in records:
        exact_input(input_path(base, row["relative_output"]),
                    row["size"], row["expected_sha256"])
    return {"verified": len(records), "bytes": sum(v["size"] for v in records),
            "note": "Input byte identity only, not final corresponding source or release approval."}


def command(cwd, argv):
    check( isinstance(argv, list) and all(isinstance(s, str) and "\n" not in s for s in argv),
           "invalid argv")
    return {"working_directory": cwd, "argv": argv}


def get_plan(component):
    d = json.loads(DOC.read_text());lock = json.loads(LOCK.read_text())
    commands = []
    pre = []
    if component == "ffmpeg":
        for arch in ("arm64", "x86_64"):
            check(sha(CC / ("cc-" + arch)) == CC_SHA, "compiler wrapper drift")
            argv = shlex.split(d[component][arch]["exact_configure_command"])
            check(argv[0] == "../source/configure" and all(flag in argv for flag in (
                "--disable-gpl", "--disable-version3", "--disable-nonfree",
                "--disable-autodetect", "--disable-network", "--enable-zlib",
                "--enable-static", "--disable-shared")), "configure policy drift")
            check("--disable-x86asm" in argv if arch == "x86_64" else "--disable-x86asm" not in argv,
                  "recorded Intel fallback changed")
            # Substitute only the proven system SDK root, never evaluate shell text.
            argv = [arg.replace("/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk", "${SDK}") for arg in argv]
            commands += [command("${WORK}/build-" + arch, argv),
                         command("${WORK}/build-" + arch, ["/usr/bin/make", "-j2", "ffmpeg", "ffprobe"])]
        for exe in ("ffmpeg", "ffprobe"):
            commands += [command("${WORK}", ["/usr/bin/lipo","-create", "build-arm64/"+exe, "build-x86_64/"+exe, "-output","out/"+exe]),
                         command("${WORK}", ["/usr/bin/codesign","--force","--sign","-","out/"+exe]),
                         command("${WORK}", ["/usr/bin/codesign","--verify","--strict","out/"+exe])]
        pre = ["Verify and extract exact upstream/ffmpeg/n9.0-d32b387-source.tar.gz to fresh WORK/source; safe containment and known archive root. Keep archive immutable; capture exact source modifications if any.",
               "Copy exact tracked cc-arm64 and cc-x86_64 wrappers to WORK; preserve executable mode. Create empty distinct build directories/out. SDK from actual Apple CLT, system zlib only.",
               "Run in private fresh WORK with source/toolchain read only, no network and no credentials. Capture configure, actual license/loader and native codec fixture logs.",
               "Include all build scripts/flags/source/configuration and relink/replace instructions in final corresponding source; no declared result yet."]
    elif component == "llama":
        for arch in ("arm64", "x86_64"):
            argv = shlex.split(d[component][arch]["configure_command_path_projection"])
            check(argv[0] == "/opt/homebrew/bin/cmake" and all(flag in argv for flag in (
                "-DBUILD_SHARED_LIBS=OFF", "-DGGML_NATIVE=OFF", "-DLLAMA_BUILD_UI=OFF",
                "-DLLAMA_USE_PREBUILT_UI=OFF", "-DLLAMA_OPENSSL=OFF",
                "-DLLAMA_BUILD_COMMIT="+lock["llama_cpp"]["source_commit"])), "llama policy drift")
            argv[0] = "${CMAKE}"
            argv = [arg.replace("/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk", "${SDK}") for arg in argv]
            commands += [command("${WORK}", argv),
                         command("${WORK}", ["${CMAKE}", "--build", "${WORK}/build-"+arch, "--target", "llama-server", "--parallel", "2"])]
        commands += [command("${WORK}", ["/usr/bin/lipo","-create","build-arm64/bin/llama-server","build-x86_64/bin/llama-server","-output","out/llama-server"]),
                     command("${WORK}", ["/usr/bin/codesign","--force","--sign","-","out/llama-server"])]
        pre = ["Verify and extract exact upstream/llama/bdeb855-source.tar.gz to safe fresh WORK/source, no new model or UI files.",
               "This projects the actual prior 13.0-target build, not a resolved macOS13.3 BLAS issue. Review compatible alternative/actual minimum before actual final release build.",
               "No network, no weights. Check actual native slices/signatures/loader/notice/missing-model evidence and perform separately authorized synthetic runtime acceptance.",
               "Retain exact flags, source/patch status and qualified no-UI/no-inference scope."]
    elif component == "bookbind":
        packages = lock["bookbind"]["packages"]
        req = [f'{v["name"]}=={v["version"]} --hash=sha256:{v["wheel"]["sha256"]}' for v in packages]
        python = "${WORK}/frameworks/Python.framework/Versions/3.15/bin/python3.15"
        commands = [
            command("${WORK}", ["/usr/sbin/pkgutil","--check-signature","${PYTHON_PKG}"]),
            command("${WORK}", ["/usr/sbin/pkgutil","--expand-full","${PYTHON_PKG}","python-pkg"]),
            command("${WORK}", ["/usr/bin/ditto","python-pkg/Python_Framework.pkg/Payload","frameworks/Python.framework"]),
            command("${WORK}", ["/usr/bin/python3","-B","${REPO}/script/prepare_bookbind_python.py","${WORK}/frameworks/Python.framework/Versions/3.15"]),
            command("${WORK}", [python,"-s","-B","-c","import sys; assert sys.version_info[:3]==(3,15,3)"]),
            command("${WORK}", [python,"-m","ensurepip"]),
            command("${WORK}", [python,"-m","pip","install","--no-index","--find-links","${INPUTS}/upstream/python/wheels","--require-hashes","--no-deps","--only-binary=:all","--disable-pip-version-check","-r","requirements-hashes.txt"]),
            command("${WORK}", [python,"-m","pip","check"]),
            command("${WORK}", [python,"-m","PyInstaller","--target-arch","universal2","--onedir","--name","BookbindServer",
                "--distpath","${WORK}/freeze-dist","--workpath","${WORK}/freeze-work","--specpath","${WORK}/freeze-spec","--collect-submodules","mutagen","--collect-data","certifi",
                "--exclude-module","lzma","--exclude-module","_lzma","--exclude-module","compression.lzma",
                "--exclude-module","compression.zstd","--exclude-module","compression.zstd._zstdfile","--exclude-module","_zstd",
                "--add-data","${REPO}/Runtime/Bookbind/static:static","${REPO}/Runtime/Bookbind/app.py"]),
            command("${WORK}", ["/usr/bin/ditto","freeze-dist/BookbindServer","out/bin"]),
            command("${WORK}", ["/usr/bin/python3","-B","${REPO}/script/bookbind_runtime_manifest.py","write","${REPO}/Runtime/Bookbind","out/bin/runtime-manifest.json"]),
            command("${WORK}", ["/usr/bin/ditto","out/bin","verified/bin"]),
        ]
        pre = ["Verify all locked source and wheel inputs, exact official installer checksum/signature (and source), never install system Python. Use fresh extracted framework only.",
               "Prepare exact requirements-hashes.txt from locked values below; offline no-index/no-deps, private HOME/TMP, no user site or fallback network. Set isolated extracted PYTHONHOME for actual interpreter and clear it for system Python commands. Check native two-arch imports and PyInstaller installed bootloader against source/wheel.",
               "Before the separate verified copy, copy only exact verified source-built ffmpeg+ffprobe binaries with reviewed hashes/slices and collect all actual upstream notices, using private generated output. No vendor or old runtime restoration.",
               "After output, repair only actual proven framework-seal mismatch on a separate copy; no --deep re-sign or system identity. Validate exact allowed changes, all nested file hashes/symlinks/signatures, native architectures, actual LZMA/XZ and Zstandard absence across CArchive/PYZ/ZIP/files/native loaders, and actual remaining library versions. Re-run actual frozen HTTP/owned native acceptance separately.",
               "These commands project the reviewed fresh optional-compression exclusion scope; actual transferred runtime must prove both excluded families absent. Original exact official CPython installer contains those optional build-input components but they must not be in the delivered runtime. A portable controlled wrapper is provided separately from this argv plan, and its own end-to-end execution and source/distribution acceptance remain separate. Retain actual relevant source/build inputs and exact tested steps. No old HTTP success inherited."]
    else:
        raise ValueError("unknown component")
    out = {"scope": "argv plan for reviewed private fresh build, not execution or publication",
           "parameters": "Substitute WORK/SDK/CMAKE/INPUTS/REPO/PYTHON_PKG using arguments as data, not shell eval; do not allow paths outside explicit owned root.",
           "prerequisites": pre, "commands": commands,
           "release_clearance": False}
    if component == "bookbind":
        out["requirements_hashes"] = req
        out["python_installer_sha256"] = lock["bookbind"]["python"]["official_installer_sha256"]
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--describe", choices=("ffmpeg","llama","bookbind"))
    mode.add_argument("--check-inputs", type=Path)
    args = parser.parse_args()
    try:
        if args.describe:
            print(json.dumps(get_plan(args.describe), indent=2))
        else:
            print(json.dumps(verify_inputs(args.check_inputs, json.loads(MANIFEST.read_text())), indent=2))
    except (ValueError, KeyError, TypeError, OSError) as exc:
        print("HOLD: rebuild plan/input check failed: " + str(exc), file=sys.stderr)
        return 78
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
