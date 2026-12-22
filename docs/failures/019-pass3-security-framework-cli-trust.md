# Failure 019: Plist-Only CLI Validation Allowed Spoofed Bundles and Unexpected In-App Executables

## Summary
Independent security review of Pass-2 `VPNClientLocator.validateOfficialCLIPath` in `RouteProviders.swift` reproduced three fail-open defects:
1. An unsigned fake `.app` bundle with spoofed `CFBundleIdentifier = com.windscribe.client` passed as `.verified`.
2. An arbitrary executable (`Contents/MacOS/unexpected-arbitrary-helper`) inside a bundle passed as `.verified`.
3. Even the GUI binary (`/Applications/Windscribe.app/Contents/MacOS/Windscribe`) inside the real signed app passed as `.verified`.

## Root Cause
- `validateOfficialCLIPath` read unsealed `Info.plist` data without `Security.framework` Developer ID signature/Team ID verification, lacked an exact executable name and bundle-subdirectory allowlist, and allowed fuzzy CLI discovery.

## Detection & Prevention
- Added `VendorSigningPolicy` (grounded solely in local read-only `codesign -dv` of installed official apps: Windscribe Team `GYZJYS7XUG`, ExpressVPN Team `TC292Y5427`) and `AppleSecurityCodeTrustVerifier` (`Security.framework` strict Developer ID validation on BOTH enclosing `.app` bundle and CLI binary, verifying sealed `kSecCodeInfoIdentifier` and `kSecCodeInfoTeamIdentifier`) with zero production bypass.
- Enforced exact executable filename allowlists, allowed bundle subdirs (`Contents/MacOS`, `Contents/Helpers`, `Contents/Resources/bin`), non-world-writable binary/parent/bundle checks, and removed fuzzy discovery.
- Verified in `HK-14` and packaged Pass-3 universal `Housekeeper.app --acceptance-fixture` across all negative spoof/tamper/permission/symlink cases and positive read-only signature checks on real installed Windscribe and ExpressVPN CLIs.
