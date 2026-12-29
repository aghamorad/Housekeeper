#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/bookbind-ownership.XXXXXX")"
python3 "$ROOT/Tests/BookbindOwnership/check_native_gates.py" "$ROOT/Housekeeping/Sources/Bookbind/BookbindEngine.swift"
APP="$WORK/BookbindQATest.app"
RES="$APP/Contents/Resources/Bookbind"
mkdir -p "$RES/bin" "$APP/Contents/MacOS"
: >"$RES/app.py"
cp "$ROOT/Tests/BookbindOwnership/fixture.py" "$RES/bin/BookbindServer"
chmod 700 "$RES/bin/BookbindServer"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>QA</string>
<key>CFBundleIdentifier</key><string>local.synthetic.BookbindOwnershipFixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
xcrun swiftc -parse-as-library -warnings-as-errors -O "$ROOT/Housekeeping/Sources/Bookbind/BookbindEngine.swift" "$ROOT/Tests/BookbindOwnership/OwnershipTests.swift" -o "$APP/Contents/MacOS/QA"
codesign --force --sign - "$APP"
mkdir -p "$WORK/home" "$WORK/tmp"
HOME="$WORK/home" CFFIXED_USER_HOME="$WORK/home" TMPDIR="$WORK/tmp" "$APP/Contents/MacOS/QA" "$RES/bin/BookbindServer"
