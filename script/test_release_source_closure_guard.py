#!/usr/bin/env python3
"""Lightweight source fixture tests, no native builds, downloads, app launch or publication."""
import copy
import hashlib
import importlib.util
import json
import pathlib
import shutil
import subprocess
import tempfile
import unittest

import release_source_closure_guard as guard

ROOT = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("rebuild_plan", ROOT/"script/runtime-closure/rebuild_plan.py")
plan = importlib.util.module_from_spec(spec); spec.loader.exec_module(plan)

class HeldSourceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.r = pathlib.Path(self.temp.name)
        (self.r/"docs").mkdir()
        for n in ("LICENSE", "docs/runtime-dependency-lock.json", "docs/release-source-closure-inventory.json"):
            shutil.copyfile(ROOT/n, self.r/n)
        shutil.copytree(ROOT/"docs/dependency-notices", self.r/"docs/dependency-notices")
    def tearDown(self):
        self.temp.cleanup()
    def edit(self, relative, mutation):
        p = self.r/relative; data=json.loads(p.read_bytes()); mutation(data)
        p.write_text(json.dumps(data, indent=2))
    def assert_hold(self):
        with self.assertRaises((ValueError, KeyError, TypeError, OSError)):
            guard.validate_held_source(self.r)
    def test_exact_source_plan_checked_but_held(self):
        v=guard.validate_held_source(self.r)
        self.assertEqual(v["notice_files"],40)
        self.assertEqual(v["source_input_descriptors"],23)
        self.assertFalse(v["release_clearance"])
    def test_tampered_notice_and_owner_mit_refused(self):
        p=self.r/"docs/dependency-notices/llama-llamafile-Mozilla-MIT-header.txt"
        p.write_text("changed")
        self.assert_hold()
        shutil.copyfile(ROOT/"docs/dependency-notices"/p.name,p)
        (self.r/"LICENSE").write_text("MIT License Morad Moazami")
        self.assert_hold()
    def test_symlink_or_extra_notice_refusal(self):
        p=self.r/"docs/dependency-notices/FFmpeg-IJG-ACKNOWLEDGEMENT.md";p.unlink()
        p.symlink_to(ROOT/"docs/dependency-notices"/p.name);self.assert_hold()
        p.unlink();shutil.copyfile(ROOT/"docs/dependency-notices"/p.name,p)
        (p.parent/"unexpected-license.txt").write_text("extra")
        self.assert_hold()
    def test_absent_required_notice_pin_refused(self):
        self.edit("docs/runtime-dependency-lock.json",
                  lambda d:d["llama_cpp"]["known_source_notice_projection"].pop("llama-llamafile-Mozilla-MIT-header.txt"))
        self.assert_hold()
    def test_stale_runtime_refused(self):
        self.edit("docs/runtime-dependency-lock.json",lambda d:d["bookbind"].update(server_sha256=d["bookbind"]["superseded_private_lzma_freeze_reference"]["server_sha256"]))
        self.assert_hold()
    def test_fresh_runtime_transfer_wrong_balance_denied(self):
        self.edit("docs/runtime-dependency-lock.json",lambda d:d["bookbind"]["fresh_minimal_compression_transition"].update(new_runtime_paths=91))
        self.assert_hold()
    def test_fake_release_approval_denied(self):
        self.edit("docs/runtime-dependency-lock.json",lambda d:d["redistribution"].update(approved=True))
        self.assert_hold()
    def test_fake_final_source_offer_denied(self):
        self.edit("docs/release-source-closure-inventory.json",lambda d:d["final_release_source_required"].update(commit="changed"))
        self.assert_hold()
    def test_duplicate_json_and_unsafe_paths(self):
        p=self.r/"docs/runtime-dependency-lock.json";p.write_text('{"duplicate":1,"duplicate":2}')
        self.assert_hold()
        for k in ("../notice.txt","/absolute/license","x\\y","a/b"):
            with self.assertRaises(ValueError):guard.safe_flat(k)
        for k in ("../asset","upstream/../asset","/x","upstream//x","upstream/./x"):
            with self.assertRaises(ValueError):guard.safe_relative(k)
    def test_correspondence_inventory_pins_exact(self):
        self.edit("docs/release-source-closure-inventory.json",
                  lambda d:d["source_archive_inventory"][0].update(expected_sha256="0"*64))
        self.assert_hold()
    def test_legacy_entrypoints_remain_unconditional_hold(self):
        for args in ([str(ROOT/"script/release_source_closure_guard.py"),"--require-release"],
                     [str(ROOT/"script/package_release.sh"),str(self.r/"unexpected")],
                     [str(ROOT/"script/build_bookbind_runtime.sh")]):
            cmd=(["/usr/bin/python3","-B"] if args[0].endswith(".py") else ["/bin/bash"])+args
            x=subprocess.run(cmd,cwd=ROOT,capture_output=True,timeout=5)
            self.assertEqual(x.returncode,78)
            self.assertFalse((self.r/"unexpected").exists())
    def test_rebuild_argv_controls(self):
        f=plan.get_plan("ffmpeg");l=plan.get_plan("llama");b=plan.get_plan("bookbind")
        self.assertTrue(all(not v["release_clearance"] for v in (f,l,b)))
        for v in (f,l,b):
            text=json.dumps(v)
            self.assertNotIn("/Users/",text);self.assertNotIn("/Volumes/",text)
        self.assertIn("--disable-x86asm",f["commands"][2]["argv"])
        self.assertIn("-DLLAMA_BUILD_UI=OFF",l["commands"][0]["argv"])
        freeze=next(v["argv"] for v in b["commands"] if "PyInstaller" in v["argv"])
        for n in ("lzma","_lzma","compression.lzma","compression.zstd","compression.zstd._zstdfile","_zstd"):
            i=freeze.index(n);self.assertEqual(freeze[i-1],"--exclude-module")
        self.assertEqual(len(b["requirements_hashes"]),8)
    def test_small_input_fixture_hash_path_and_symlink(self):
        root=self.r/"input";(root/"upstream").mkdir(parents=True)
        p=root/"upstream/a";p.write_bytes(b"fixture")
        m={"source_archive_inventory":[{"relative_output":"upstream/a","size":7,
            "expected_sha256":hashlib.sha256(b"fixture").hexdigest()}]}
        self.assertEqual(plan.verify_inputs(root,m)["verified"],1)
        p.write_bytes(b"tamper!")
        self.assertRaises(ValueError,plan.verify_inputs,root,m)
        p.unlink();p.symlink_to(ROOT/"LICENSE")
        self.assertRaises(ValueError,plan.verify_inputs,root,m)
if __name__=="__main__":
    unittest.main()
