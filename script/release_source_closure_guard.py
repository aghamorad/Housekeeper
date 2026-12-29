#!/usr/bin/env python3
"""Read-only preflight for the held full-desktop source correspondence candidate.

Successful --check-source means only that locked notice/source-plan metadata is
internally consistent. --require-release is deliberately NOT a publish path:
this version cannot clear any release, even if a manifest Boolean is edited.
"""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path, PurePosixPath

HOLD_EXIT = 78
HEX64 = re.compile(r"^[0-9a-f]{64}$")
NOTICES = Path("docs/dependency-notices")
LOCK = Path("docs/runtime-dependency-lock.json")
INVENTORY = Path("docs/release-source-closure-inventory.json")


def need(condition, reason):
    if not condition:
        raise ValueError(reason)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def safe_flat(name):
    need(isinstance(name, str) and name not in ("", ".", "..")
         and PurePosixPath(name).name == name and "/" not in name
         and "\\" not in name and not any(ord(c) < 32 or ord(c) == 127 for c in name),
         "notice must have a safe single-component name")
    return name


def safe_relative(name):
    need(isinstance(name, str) and name and "\\" not in name and not any(ord(c) < 32 for c in name),
         "unsafe source-asset path")
    path = PurePosixPath(name)
    need(not path.is_absolute() and all(v not in (".", "..") for v in path.parts)
         and path.as_posix() == name,
         "source asset must be a canonical relative path")
    return path


def regular_file(root, relative):
    root = root.resolve(strict=True)
    relative = Path(safe_relative(str(relative)).as_posix())
    cur = root
    for part in relative.parts:
        cur = cur / part
        need(not cur.is_symlink(), "symlink refused in source closure: " + str(relative))
    need(cur.is_file() and cur.resolve().is_relative_to(root),
         "missing source closure file: " + str(relative))
    return cur


def read_json(root, relative):
    path = regular_file(root, relative)
    need(path.stat().st_size <= 2 * 1024 * 1024, "oversized source closure metadata")
    def pairs(items):
        out = {}
        for k, v in items:
            need(k not in out, "duplicate JSON key: " + k)
            out[k] = v
        return out
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=pairs)


def collect_notice_pins(root, lock=None):
    """Exact flat source-notice pins; future reviewed private packager may use it.

    No owner licence or bundled runtime licence may be subsumed under another:
    keep every explicitly projected/core notice as a separate exact file.
    """
    root = root.resolve(strict=True)
    lock = read_json(root, LOCK) if lock is None else lock
    ff, ll, bb = (lock["ffmpeg"], lock["llama_cpp"], lock["bookbind"])
    pins = {}
    groups = (
        ff["core_license_text_sha256"],
        ll["known_source_notice_projection"],
        ff["known_source_notice_projection"],
        bb["core_license_text_sha256"],
        bb["corresponding_source_candidates"]["notice_text_sha256"],
        bb["proposed_combined_executable_license_review"],
    )
    for group in groups:
        need(type(group) is dict and group, "empty notice projection group")
        for name, value in group.items():
            safe_flat(name)
            h = value["sha256"] if isinstance(value, dict) else value
            need(isinstance(h, str) and HEX64.fullmatch(h), "invalid notice digest")
            need(name not in pins or pins[name] == h, "conflicting notice pin: " + name)
            pins[name] = h
    required = {
        "llama-MIT.txt", "llama-llamafile-Mozilla-MIT-header.txt",
        "FFmpeg-LGPL-2.1.txt", "FFmpeg-LGPL-3.txt",
        "FFmpeg-IJG-ACKNOWLEDGEMENT.md", "FFmpeg-IJG-jfdctfst-header.txt",
        "FFmpeg-IJG-jfdctint-template-header.txt", "FFmpeg-IJG-jrevdct-header.txt",
        "Mutagen-COPYING.txt", "PyInstaller-COPYING.txt",
        "Bookbind-COMBINED-GPLv3-license-text-for-proposed-distribution.txt",
        "CPython-PSF.txt", "Expat-2.11.0-COPYING.txt", "OpenSSL-3.5.10-LICENSE.txt",
        "MPL-2.0.txt", "certifi-2026.10.23-LICENSE.txt",
    }
    need(required <= set(pins), "required actual component notices missing")
    path = root / NOTICES
    need(not path.is_symlink() and path.is_dir() and not (root / "docs").is_symlink(),
         "notice directory containment changed")
    actual_names = {p.name for p in path.iterdir()}
    need(actual_names == set(pins) | {"README.md"}, "unlisted/missing notice files")
    for name, expected in pins.items():
        p = regular_file(root, NOTICES / name)
        need(p.stat().st_size <= 256 * 1024 and digest(p) == expected,
             "notice hash mismatch: " + name)
    regular_file(root, NOTICES / "README.md")
    original = regular_file(root, Path("LICENSE")).read_bytes()
    need(b"MIT License" in original and b"Morad Moazami" in original
         and hashlib.sha256(original).hexdigest() == lock["candidate"]["owner_mit_sha256"],
         "original owner MIT notice missing")
    return dict(sorted(pins.items()))


def check_inventory(root, lock, inventory):
    need(inventory.get("schema") == 1 and inventory.get("status") ==
         "held_source_inventory_proposal_not_source_offer", "unexpected source inventory state")
    need(lock["redistribution"]["approved"] is False, "review cannot be promoted by editing approval")
    transition = lock["bookbind"]["fresh_minimal_compression_transition"]
    bb = lock["bookbind"]
    expected_fresh = {
        "new_output_manifest_sha256": bb["portable_output_inventory_sha256"],
        "new_server_sha256": bb["server_sha256"],
        "actual_verified_transfer_sha256": "e1c41ffe5a651628376294e27db95d30ec028c5f3b650e0c995606e5e5d05140",
        "runtime_only_transfer_manifest_sha256": "5d24e84b417d022a65ca05418f8ead9c2c633b6a948083c49b0de2e9f397f482",
        "private_qa_receipt_sha256": "e0b3139cda37e3db696bf7b1fa3c454c7d3e7c2df01546ae4ed4576c5e92a86f",
        "closure_sha256": "13060e1c0599136145a7a8ec099f225683e2fe0e8edc398c56c592fcd96525a4",
        "bootstrap_negative_no_network_sha256": "b8cd31169523e55955a8aca478ef90c2d1806b8d586740cfbcd2545cabbeb06b",
        "source_cli_receipt_sha256": bb["synthetic_source_cli_receipt_sha256"],
    }
    need(transition["state"] == "exact_verified_private_minimal_compression_transfer_registered_release_held"
         and transition["prior_frozen_output_pins_are_reference_only"] is True
         and transition["required_exclusions"] == ['lzma', '_lzma', 'compression.lzma', 'compression.zstd', 'compression.zstd._zstdfile', '_zstd']
         and all(transition[k] == v for k, v in expected_fresh.items())
         and bb["server_sha256"] == "1e3b13e88a73bc194e35427ead8a3e0ad855eb77027231c03c704696126387e7"
         and bb["portable_output_inventory_sha256"] == "01fe85021cde6433fc875108109f44e0e8920894e2b5c29239584a5ab9b085bd"
         and bb["synthetic_source_cli_receipt_sha256"] == "fe4a71bf8949776307a42bc27b08fdd73447237f3c92ec86ccb2500413a8084e"
         and transition["new_runtime_paths"] == 89 and transition["new_runtime_bytes"] == 133753949
         and transition["new_runtime_native_files"] == 47 and transition["new_runtime_symlinks"] == 4
         and transition["full_transfer_paths"] == 138 and transition["full_transfer_bytes"] == 134096859
         and bb["superseded_private_lzma_freeze_reference"]["server_sha256"] != bb["server_sha256"]
         and bb["superseded_private_no_lzma_freeze_reference"]["new_server_sha256"] != bb["server_sha256"]
         and bb["native"]["lzma_native_absent"] is True and bb["native"]["zstd_native_absent"] is True
         and transition["native_component_receipt_sha256"] == bb["frozen_component_floor_receipt_sha256"]
         and transition["actual_removed_pyz_names_from_previous_no_lzma"] == ["compression.zstd", "compression.zstd._zstdfile"],
         "stale or unreviewed runtime pin; verify actual exact successor")
    lease = inventory["fresh_lease"]
    need(lease["actual_release_authorized"] is False
         and lease["fresh_minimal_compression_output_manifest_sha256"] == transition["new_output_manifest_sha256"]
         and lease["fresh_minimal_compression_full_transfer_sha256"] == transition["actual_verified_transfer_sha256"]
         and lease["fresh_minimal_compression_runtime_transfer_manifest_sha256"] == transition["runtime_only_transfer_manifest_sha256"]
         and all(lease[k] is None for k in ("source_bundle_sha256", "final_binary_zip_sha256")),
         "held source asset must not appear release-ready")
    source = inventory["final_release_source_required"]
    need(source["commit"] is None and source["sha256"] is None,
         "final release source archive must not be invented")
    artifacts = inventory["source_archive_inventory"]
    need(len(artifacts) == 23 and sum(x["size"] for x in artifacts) == inventory["source_archive_total_bytes"],
         "correspondence source-input count or bytes changed")
    seen = set()
    for item in artifacts:
        p = safe_relative(item["relative_output"])
        need(p.parts[0] == "upstream" and item["relative_output"] not in seen,
             "duplicate/non-upstream source asset")
        seen.add(item["relative_output"])
        need(type(item["size"]) is int and item["size"] > 0
             and HEX64.fullmatch(item["expected_sha256"]) is not None
             and item["source_url"].startswith("https://"),
             "invalid source-asset descriptor")
    expected = {lock["ffmpeg"]["source_sha256"], lock["llama_cpp"]["source_sha256"],
                lock["bookbind"]["python"]["official_source_sha256"]}
    expected |= {x[k]["sha256"] for x in lock["bookbind"]["packages"] for k in ("sdist", "wheel")}
    currents = lock["bookbind"]["corresponding_source_candidates"]
    for key in ("openssl_3.5.10", "zstd_1.6.0", "xz_5.2.3", "mpdecimal_4.0.1"):
        expected.add(currents[key]["sha256"])
    need(expected == {v["expected_sha256"] for v in artifacts}, "inventory hashes are not exact source lock inputs")
    return artifacts


def validate_held_source(root):
    root = root.resolve(strict=True)
    lock = read_json(root, LOCK)
    inventory = read_json(root, INVENTORY)
    pins = collect_notice_pins(root, lock)
    inputs = check_inventory(root, lock, inventory)
    return {"state": "source_notice_and_input_plan_checked_release_held",
            "notice_files": len(pins), "source_input_descriptors": len(inputs),
            "owner_mit_sha256": digest(regular_file(root, Path("LICENSE"))),
            "release_clearance": False,
            "note": "The plan and pinned private-runtime identities are consistent metadata only; this check does not rehash runtime bytes, authenticate a final source bundle/package or authorize release."}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check-source", action="store_true")
    mode.add_argument("--require-release", action="store_true")
    args = parser.parse_args(argv)
    root = Path(__file__).resolve().parents[1]
    if args.require_release:
        print("HOLD: no public release path in this source-only closure. Verify exact fresh runtime, "
              "corresponding source, component terms, macOS minimum and actual app acceptance; "
              "implement a separately reviewed release gate.", file=sys.stderr)
        return HOLD_EXIT
    try:
        if not __debug__:
            raise ValueError("checks disabled")
        print(json.dumps(validate_held_source(root), indent=2))
    except (ValueError, KeyError, TypeError, OSError) as exc:
        print("HOLD: source closure validation failed: " + str(exc), file=sys.stderr)
        return HOLD_EXIT
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
