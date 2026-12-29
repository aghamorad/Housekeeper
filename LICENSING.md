# Licensing and third-party components

Housekeeper's original software and associated documentation are available under the [MIT License](LICENSE), copyright © 2026 Morad Moazami. You may use, study, modify, fork, and redistribute that code, including commercially, provided you retain its copyright and permission notice.

The licence applies to original material that the project is entitled to license. It does not relicense third-party code, libraries, model weights, media or other material. The Housekeeper and Benign Monster names, distinctive mascot artwork, app icon and promotional banner are not granted a separate licence for use as another project's identity. Please use a different name and artwork for a redistributed fork so it is not mistaken for an official Housekeeper build.

## Components used by packaged releases

The repository and the downloadable app are not identical sets of files. Packaged releases include separate runtimes, and each dependency retains its own copyright and licence conditions.

- [llama.cpp / ggml](https://github.com/ggml-org/llama.cpp/blob/master/LICENSE): MIT. Preserve the upstream licence and any applicable notices for its bundled dependencies.
- [Bookbind](https://github.com/aghamorad/bookbind): the snapshot in `Runtime/Bookbind` is documented in [Runtime/README.md](Runtime/README.md). The original code is MIT-licensed in this repository; the frozen engine distributed together with [Mutagen](https://mutagen.readthedocs.io/en/latest/) must be distributed in accordance with the applicable GNU GPL v2-or-later terms for that combined work. The MIT licence on the original code is compatible with those terms; it does not override them.
- [FFmpeg / FFprobe](https://ffmpeg.org/legal.html): the prospective fresh Bookbind runtime uses exact n9.0 builds reporting LGPL-2.1-or-later on both architectures (GPL/nonfree/version3 disabled), not the previous historical vendor GPL binaries. Retain precise corresponding source/configuration/rebuild information and applicable LGPL relinking/modification terms; see [runtime lock](docs/runtime-dependency-lock.json) and [provenance](docs/full-desktop-runtime-provenance.md).
- [Python](https://docs.python.org/3/license.html), [PyInstaller](https://pyinstaller.org/en/stable/license.html), and the packages pinned in [bookbind-runtime-requirements.txt](script/bookbind-runtime-requirements.txt): each remains under its respective licence, including any exceptions or required notices.
- The actual prospective CPython3.15.3 frozen native runtime includes [OpenSSL 3.5.10](https://github.com/openssl/openssl/tree/openssl-3.5.10) (Apache-2.0), [zstd 1.6.0](https://github.com/meta/zstd/tree/v1.6.0) (upstream BSD/GPL alternatives) and vendored Expat2.11.0. Actual frozen component versions checked on both architectures. Exact source candidates and selected [notices](docs/dependency-notices/README.md) for these and XZ5.2.3/mpdecimal4.0.1 are retained; actual static/transitive correspondence, remaining notices, signature/authentication limitations and applicable redistribution obligations still require review.
- Downloadable AI model weights are optional, separate downloads. Their individual model-card licences apply; the project's MIT licence does not grant permission to redistribute those weights.
- Tools obtained from Homebrew, uv or other sources after installation remain subject to their own licences.

## Release checklist

For each new downloadable build, include the Housekeeper MIT notice and the applicable third-party licence notices in the package; record exact dependency versions, source revisions, and build configuration. Provide the complete corresponding source and build information required for any GPL-covered distributed binaries, including the actual source and patches used for both FFmpeg architectures and the components required by their configurations. Do not substitute a generic upstream project link for exact corresponding source.

The existing runtime build scripts already preserve several upstream notices. The presence of this page or the MIT licence alone is not a certification that an existing binary fulfils all third-party distribution obligations. Verify those obligations against the actual release artifacts before the next binary publication.

**Prospective source candidate hold:** fresh dependency artifact verification is not the complete application or legal redistribution clearance. The legacy package/CI restoration routes intentionally stop until a reviewed exact fresh-runtime recipe and complete release review are available. Do not publish an older ZIP as this version.
