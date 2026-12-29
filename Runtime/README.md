# Bundled Bookbind runtime

`Bookbind/` is the embedded Bookbind 1.5.5 private QA source/static snapshot,
derived from standalone candidate d37714a. The engine is shared; its independent
standalone updater and web footer are intentionally absent here. Housekeeper updates
the embedded runtime through its own release. The native launcher proves the
owned child PID and session before it exposes the page. The source manifest must
match the shipped runtime; run the two architecture smoke checks and ownership
tests before packaging.

> **Reviewed-source candidate only, not a package.** The historical vendor-input
> build recipe below documents previous builds; do not run it for the new
> distributed package. It accepts older binary inputs whose exact corresponding
> source has not been established. Use the proposed pinned source-build plan in
> [Full desktop runtime provenance](../docs/full-desktop-runtime-provenance.md)
> after independently reviewing, building and testing the replacement recipes.
> No existing release runtime has been adopted or stamped as the new engine.

Build with `bash script/build_bookbind_runtime.sh` from the Housekeeping root.
It uses only project-local build directories, downloads the signed python.org
3.15.2 universal installer, extracts and relocates its framework without installing
it, installs pinned build requirements there, and freezes a universal2 onedir
engine. The complete `_internal` folder must travel beside `BookbindServer`.
Python, its OpenSSL libraries, every extension and the bootloader contain both
architectures. Do not merge two frozen PyInstaller executables with lipo: their
embedded Python archives would not be merged correctly.

The media inputs are FFmpeg/FFprobe 9.0 static builds, combined into universal
executables and signed. Intel inputs come from `https://evermeet.cx/ffmpeg/`.
The existing Apple Silicon builds originate at `https://www.osxexperts.net/` and
are retained from Housekeeping 0.26.8. Exact download/input checksums are enforced
in the script. The default arm64 input directory is the sibling Bookbind checkout's
`bin`; to build a fresh clone, extract the checksum-pinned 0.26.8 universal release
and set `HOUSEKEEPING_MEDIA_ARM64_BIN` to its
`Housekeeping.app/Contents/Resources/Bookbind/bin` directory, as the release workflow
does. The old frozen BookbindServer/Python from that release is never reused.

FFmpeg build options and linked codecs are available from the bundled executable's
`-version` output. FFmpeg source is at `https://ffmpeg.org/releases/`; vendor build
instructions and external-library sources are linked on the vendor pages above.
Python's license is retained in the bundle's `bin/licenses` folder; Mutagen is GPL-2.0-or-later;
the GPL-enabled FFmpeg builds retain their upstream licensing. The current manifest pins project inputs, not every linked library and vendor patch.
A complete corresponding-source handoff for both architectures remains a release gate.
Packaging runs both slices of FFmpeg and FFprobe to capture their actual notices;
Intel 9.0-tessus reports GPL v3-or-later, whereas the ARM 9.0 build reports GPL v2-or-later.

`python3 script/verify_universal_bundle.py <bundle-or-runtime-folder>` scans every
native file and rejects missing slices or absolute references to non-system
libraries. `python3 script/test_bookbind_runtime.py <bin-folder> <new-fixture-folder>`
starts isolated child servers, runs actual audio jobs, checks chapters/tags and
restores generated originals on each architecture. On an Apple Silicon build Mac,
the Intel execution check requires Rosetta already installed. It never stops an
existing Bookbind or Housekeeping process. Keep fixtures for inspection.

After runtime/source changes, preserve the old `.build/bookbind-universal` folder
under another name before rebuilding. Packaging verifies the runtime's source
manifest and refuses a stale engine. The release has one universal app/ZIP.
