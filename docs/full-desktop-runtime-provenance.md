# Full desktop runtime provenance: proposed build plan, not release automation

This is a private **source-only** full Housekeeper desktop integration. Keep the
existing product, native bundle identity, UI and updater channel. No Core edition,
no prebuilt engine/server or media tools from another app, no model weights, no
new public workflow run, no private profile/credentials, no protected media
acquisition operation. The old release workflow and original packaging scripts
are not approved to run for this candidate; they document past behavior and are
left unchanged until a replacement build recipe is independently verified.
Keep the previous installed and public version untouched.

## Pinned candidate sources, verified metadata only (29 December 2026)

Official repositories' tag references were checked without fetching executables
or source archives. These are **proposed pins**, not built, tested, or claimed
drop-in compatible. Verify source tar signatures/checksums from upstream and
review exact dependencies before compiling. Save the actual source and license
receipts, not just these links.

| Component | Proposed exact upstream source | Official license at that source |
|---|---|---|
| FFmpeg/ffprobe 9.0 | [FFmpeg n9.0](https://github.com/FFmpeg/FFmpeg/tree/d32b387f2b0a484599d4587d651891f0c63c4238), peeled commit `d32b387f2b0a484599d4587d651891f0c63c4238`, annotated tag `5b9252abfe2fda0ccb71ed45cd7a954cc45d2b6f` (GitHub tag signature reported verified) | [LICENSE.md](https://github.com/FFmpeg/FFmpeg/blob/d32b387f2b0a484599d4587d651891f0c63c4238/LICENSE.md), LGPL/GPL terms depend on actual configure and linked code |
| CPython 3.15.2 | [CPython v3.15.2](https://github.com/python/cpython/tree/5e58eaad7c58df58dfa8ea549c87996e01dd1077), peeled commit `5e58eaad7c58df58dfa8ea549c87996e01dd1077`, annotated tag `a4ed3466611d5941876ff91610601eb29543a5ff` (GitHub tag signature not reported verified; existing official installer signature/hash separate) | [LICENSE](https://github.com/python/cpython/blob/5e58eaad7c58df58dfa8ea549c87996e01dd1077/LICENSE) |
| PyInstaller 6.22.3 | [v6.22.3](https://github.com/pyinstaller/pyinstaller/tree/ecd7993d65c43b254f4e3f718e36d5b4a70a3ed5), commit `ecd7993d65c43b254f4e3f718e36d5b4a70a3ed5` | [COPYING.txt](https://github.com/pyinstaller/pyinstaller/blob/ecd7993d65c43b254f4e3f718e36d5b4a70a3ed5/COPYING.txt), GPL and bootloader exception; review actual packaged components |
| Mutagen 1.47.0 | [release-1.47.0](https://github.com/quodlibet/mutagen/tree/e38a475b4e00e248e04c50901d75b526464550d3), commit `e38a475b4e00e248e04c50901d75b526464550d3` | [COPYING](https://github.com/quodlibet/mutagen/blob/e38a475b4e00e248e04c50901d75b526464550d3/COPYING), retain GPL terms and required corresponding source |
| llama.cpp / ggml | official [v1.2.0](https://github.com/ggml-org/llama.cpp/tree/7b923e60af99239b876f33c192b736623ab573cf), peeled commit `7b923e60af99239b876f33c192b736623ab573cf`, annotated tag `d05926e610eaa78888e7ef07e34e8c2d3faa8a6c` (GitHub tag signature not reported verified). This is a new proposed candidate, not proof of the old binary's source. | [LICENSE](https://github.com/ggml-org/llama.cpp/blob/7b923e60af99239b876f33c192b736623ab573cf/LICENSE), MIT; verify ggml and every additional component |

The remaining version-pinned Python requirements in
`script/bookbind-runtime-requirements.txt` need corresponding exact official
source/wheel hashes, transitive build dependency lock and licenses before freeze.
If an exact version or compatible dual-architecture environment is unavailable,
hold, do not change requirements silently.

## Prospective reproducible build sequence (do not run on an active workstation)

1. In isolated reviewed scratch/worktree, verify source commit, clean tracked
   input, private output absence, official source/provenance and approved
   toolchain. Preserve prior caches read-only. Record actual compiler, SDK,
   deployment target, source tar SHA256 and configuration. No existing app
   installs, internet downloads of binaries, or release CI invocation.
2. FFmpeg/ffprobe: build both arm64 and x86_64 from the **same** verified FFmpeg
   revision, explicit configuration and minimum macOS supported by Housekeeper.
   Start from native LGPL-compatible codecs/containers: explicitly
   disable GPL, nonfree, version3 and automatic detection of unreviewed host
   libraries where supported by that exact configure. Do not enable external
   libs blindly. Use deterministic reviewed static or relocatable product
   dependencies, no host-specific absolute loader paths. Bookbind's inspected
   source uses native AAC and FLAC encoding, stream copy and probe; exercise
   all approved local input formats, chapters/seek/duration and ordering using
   generated PCM fixtures only, both architectures. Only if actual tested
   requirements necessitate another library, review exact source/license and
   choose an authorized compliant config before adding it. Preserve complete
   corresponding source, patches, precise commands, configuration and notices
   required by every distributed FFmpeg/ffprobe library for both slices,
   including applicable LGPL relinking/modification conditions. Review actual
   `-version` / `-L` output before package; a generic upstream link is not enough.
3. Bookbind: build the embedded 1.5.5 source in this checkout (native owned-child
   gate and versioned local source), not the previously frozen 1.5.2 engine
   or a sibling app's installed server. Either build CPython from the pinned
   source or verify the pinned official signed universal installer, extract in
   an isolated build directory, then freeze a **single universal2 onedir**
   BookbindServer with exact hashed pinned dependencies; preserve complete
   `_internal` and licenses/source. Do not lipo separately frozen executables.
   Replace legacy arm64/intel FFmpeg inputs in
   `script/build_bookbind_runtime.sh` with the reviewed new build's exact
   manifest; ensure `script/bookbind_runtime_manifest.py` verifies embedded
   source and content identity, both actual architectures, no stale runtime.
   Document and retain exact corresponding source/build recipe for the frozen
   GPL-covered combined work including Mutagen and relevant dependencies.
4. llama-server: first verify current Housekeeper client's protocol/CLI
   compatibility with chosen pinned upstream; this is not established. Build
   native server slices from that exact source using official build options
   reviewed at the revision, reviewed CMake/build toolchain and compatible
   Metal/CPU settings. Avoid an internet-connected model download or loading
   the user's models. Test inert launch/help/health and fixture protocol in
   isolated directory with no private data. Require both actual slices, exact
   source/binary/build config manifest, safe loader dependencies, notices and
   no weights bundled. Do not reuse the legacy ignored server or old release.
5. Recipe must be hardened before packaging: reject stale/mismatched/unknown
   runtime manifests, ensure exact source/license receipt set, verify all
   Mach-O architectures and loader paths, no untracked inputs, no historical
   ZIP dependency substitution. Existing workflow copied server and ARM
   media tools from an old release; replace that dependency acquisition only
   after new recipes prove complete, then review workflow with authorization.
   No actual build, installer or workflow changes are implied by this document.

## Full desktop gates after fresh source builds

One provisional full app (existing product identity) with embedded local Bookbind
and lawful, user-authorized local Media Studio workflow. Run strict both-arch
compile, source/static safety, ownership and generic process fixture checks,
fresh 17-case isolated acceptance, both architecture Bookbind frozen engine
bind/seek tests, approved runtime/protocol and package verification. Preserve
normal privileged helper identity and explicit administrator authorization;
use simulated/dedicated disposable environment, no actual current daemon,
credentials or installed app. Audit source/archive privacy and licenses,
exact source commit/Swift digest, both slices, extracted bundle signature and
actual downloaded Gatekeeper assessment; distinguish build, test, physical
hardware and public release. No release until exact real package exists and
reviewed obligations are met. No new product/edition and no historical binary
relabeled as new.
