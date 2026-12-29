# Exact optional-compression exclusion: portable rebuild control (held proposal)

This is a source-only portable projection of the separately verified native
freeze workflow. The new transferred candidate is now independently pinned; this source-control projection is not a final release until a fresh app build and source/download checks pass. It has not
been executed end to end as a portable build. No existing package or git
candidate has been modified. It contains no local user paths, private build
logs, credentials, source book content, or downloaded installer.

## Why this is the bounded path

The actual preceding no-LZMA runtime included the optional CPython standard
library modules `compression.zstd`, `compression.zstd._zstdfile` (PYZ) and
`_zstd.cpython-315-darwin.so` plus `libzstd.1.dylib` (native). The only
non-library-self loader of libzstd was that extension on each architecture.
The exact source of Bookbind (four tracked files) and the official wheels for
Mutagen (57 Python files) and Certifi (5 Python files) do not call these
compression families. Of all 221 actual PYZ names, 162 were exact CPython
source files and the remaining 59 were Mutagen/Certifi names; only the
removed modules and guarded optional imports in `shutil`, `zipfile`,
`tarfile`, and `zipimport` referred to LZMA or Zstandard. The current base
ZIP had 152 entries, all method 0 (stored). Ordinary zlib/bzip2 remain intact.

The exact 3.15.3 CPython source tar's `Mac/BuildScript/build-installer.py`
does not contain zstd build steps; configure uses libzstd detection or
explicit flags. The original signed official installer includes libzstd
1.6.0 and the actual extracted framework's sysconfig records custom build
lib/include paths and universal2 flags. These identify the original binary's
source/version/interface, not the exact missing native library compiler recipe.
The macOS release manager directly confirmed that the additional recipe was
not in the CPython repository for the preceding 3.14.9/.10 official macOS
installer generation: [official Pythonmac-SIG November 2026 provenance thread](https://mail.python.org/archives/list/pythonmac-sig@python.org/thread/K62QDWISCLKTN6AWCNEUISB7UBUULYLV/).
This is why we do not claim independent bit-for-bit reconstruction of the
original Python.org installer or invent a zstd packaging recipe.

The actual separately verified fresh M1 freeze excludes exactly:
`lzma`, `_lzma`, `compression.lzma`, `compression.zstd`,
`compression.zstd._zstdfile`, `_zstd`. It must not remove the ordinary
`compression` package, zlib or bzip2. No manual delete from a sealed package.
Zstandard/XZ source archives and notices retained in the source-input inventory
are historical/official builder dependency context, **not claims of native
modules or libraries shipped**. The production corresponding-source scope
must describe the actual native/embedded files that are shipped, plus the
actual build and installation controls. Upstream CPython source remains
complete, including optional source code.

## Rebuild prerequisites and controls

- macOS with Apple tools (CLT/SDK, lipo/otool/codesign) and native arm64 and
  Rosetta x86_64 execution; sufficient private scratch. No SDK redistributions.
- Exact approved tracked tree, corresponding-source attachment extracted to
  one local input directory, the exact official Python3.15.3 universal
  installer downloaded separately from the verified publisher URL and
  digest in the runtime lock; never install/replace the system Python.
- The paired source-built FFmpeg 9.0 output with exact locked binaries and
  source/configuration/control scripts in the same source attachment.
  Rebuilding those from the provided source may produce different hashes on
  another toolchain; the documented audited artifact pins deliberately
  reject different outputs. To reproduce a modified build, explicitly
  review/recompute hashes and component validations rather than bypassing
  the guard or pretending the same source produces byte-identical binaries.
- Invoke the source input checker first; it hashes all locked source archive
  bytes and refuses unsafe paths. The controlled wrapper itself also checks
  the actual archive digest and cannot fetch or silently install anything.
- From the approved final tracked tree, the tracked source now contains this source-only script as
  `script/runtime-closure/freeze_bookbind.py` and sibling verifier as
  `script/runtime-closure/verify_bookbind_optional_codec_closure.py`. Use:

      python3 -B script/runtime-closure/freeze_bookbind.py \
        --inputs "$SOURCE_INPUTS" \
        --python-pkg "$OFFICIAL_PYTHON_PKG" \
        --ffmpeg-bin "$SOURCE_BUILT_FFMPEG_PAIR" \
        --work "$NEW_PRIVATE_WORKBENCH" \
        --execute-reviewed-local-build

- The wrapper stages an exact private source slice, hash-locked source
  distributions/wheels and native inputs; checks the official installer
  signer; expands and relocates its framework without system install;
  explicitly disables network and external writes/ambient home reads during
  native subprocesses; installs only hashed wheel files inside extracted
  Python; checks installed native bootloaders against both wheel and source
  tar; runs one universal2 onedir freeze with six exact exclusions; collects
  actual notices; retains raw output and separately verifies/repairs only the
  nested framework resource seal if the known exact failure appears. Its
  byte/relative-path delta gate refuses any other change. It verifies
  CArchive/PYZ and ZIP members/compression methods, both native architecture
  slices, loader dependencies and strict ad-hoc signatures.
- The wrapper intentionally does **not** create a release-ready marker. For a new portable rebuild, re-run remaining CPython/OpenSSL/Expat
  version-origin probes, actual both-arch frozen bootstrap under deny-network,
  exact source CLI synthetic generated-WAV/AAC bind/verify/restore with both
  optional families masked (these passed separately on actual pinned M1 freeze),
  and actual frozen HTTP/full Swift app behavior (still held). Original raw and verified output retained. No
  release or legal conclusion from source/static closure alone.

## Distribution scope and installation / replacement

Preserve Morad's MIT on owned Swift/Bookbind source, separate FFmpeg
LGPL-2.1-or-later component, and actual original upstream terms and notices.
Conservatively review separate frozen executable under combined GPLv3-
compatible terms due to Mutagen plus Apache2 OpenSSL, without relicensing
Morad's source/the entire Swift executable. The portable source attachment
must contain actual relevant source, configuration/necessary scripts and
modification/relink/replacement instructions as described in the final
source docs. Providing the official installer URL + digest is a pinned
build-input retrieval instruction, not a substitute for complete source.
Replace embedded Bookbind only inside a private application build with the
complete new verified bin directory, updated runtime artifact lock and
required notices; app package construction and signing layout must be audited
from actual new source. Do not copy it over the installed application, remove
existing user data, reuse a stale app archive, or relabel the old release.
No oldest macOS 13.3 runtime certification or legal clearance is implied.
