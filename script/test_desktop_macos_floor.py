#!/usr/bin/env python3
"""Static minimum load command and source target parity; no native execution."""
from pathlib import Path
import plistlib
import unittest
from unittest.mock import patch
import verify_universal_bundle as v

ROOT = Path(__file__).resolve().parents[1]
def fake(minimum="13.3", platform="1"):
    return f"Load command 3\n cmd LC_BUILD_VERSION\n cmdsize 32\n platform {platform}\n minos {minimum}\n sdk 27.3\n"
class MinimumTests(unittest.TestCase):
    def test_exact_floors(self):
        self.assertEqual(v.parse_macos_minimum(fake()),(13,3,0))
        self.assertEqual(v.parse_macos_minimum("Load command 1\n cmd LC_VERSION_MIN_MACOSX\n cmdsize 16\n version 11.0\n"),(11,0,0))
    def test_missing_ambiguous_other_platform(self):
        for text in ("",fake()+fake(),fake(platform="2"),fake(minimum="unknown")):
            with self.assertRaises(ValueError):v.parse_macos_minimum(text)
    def test_main_both_arch_exact_minimum(self):
        with patch.object(v.subprocess,"check_output",return_value=fake()) as call:
            self.assertTrue(v.verify_main_minimum("synthetic"))
            self.assertEqual(call.call_count,2)
        with patch.object(v.subprocess,"check_output",side_effect=[fake(),fake("13.0")]):
            with self.assertRaisesRegex(ValueError,"not compiled"):v.verify_main_minimum("synthetic")
    def test_source_metadata_and_build_targets_equal(self):
        self.assertEqual(plistlib.loads((ROOT/"Housekeeping/Info.plist").read_bytes())["LSMinimumSystemVersion"],"13.3")
        p=(ROOT/"Housekeeping.xcodeproj/project.pbxproj").read_text()
        self.assertEqual(p.count("MACOSX_DEPLOYMENT_TARGET = 13.3;"),2)
        self.assertIn('MIN_MACOS="13.3"',(ROOT/"script/package_release.sh").read_text())
        self.assertIn("arm64-apple-macosx13.3",(ROOT/"script/typecheck.sh").read_text())
if __name__=="__main__":unittest.main()
