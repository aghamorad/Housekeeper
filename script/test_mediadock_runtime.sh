#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
base=Housekeeping/Sources/MediaDock
test=HousekeepingTests/MediaDockRuntime
core=Housekeeping/Sources/Core
src=("$base"/{CommandRuntime,MediaDockDiagnostics,MediaDockModels,GamdlTempDirectory,DownloadDirectory}.swift "$core/HardwareProfile.swift")
# No real accounts, media source URL commands, dependency scans, browser data or external traffic.
# The build itself uses local source files; fixture executables run with network
# and common private browser/profile stores denied as a second line of defense.
python3 - "$d/run.sb" <<'PY'
from pathlib import Path
import json, sys
home = Path.home()
stores = ["Library/Safari", "Library/Cookies", "Library/Application Support/Google",
          "Library/Application Support/Chromium", "Library/Application Support/Firefox",
          "Library/Application Support/BraveSoftware", "Library/Application Support/Microsoft Edge",
          "Library/Application Support/Vivaldi", "Library/Keychains", "Library/Caches/MediaDock9"]
predicates = " ".join("(subpath "+json.dumps(str(home / s))+")" for s in stores)
Path(sys.argv[1]).write_text("(version 1) (allow default) (deny network*) (deny file-read* file-write* "+predicates+")")
PY
run() { sandbox-exec -f "$d/run.sb" "$@"; }
build() {
    /usr/bin/swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$d/cache" "$@"
}
for fixture in RuntimeChecks ProbeChecks TimeoutChecks; do
    build "${src[@]}" "$test/$fixture.swift" -o "$d/$fixture"
    run "$d/$fixture"
done
build "${src[@]}" "$base/AppModel.swift" "$test/PrivateModelChecks.swift" -o "$d/model"
run "$d/model"
# Render the real embedded banner, including the actual production palette +
# UIStyle declarations. Only AppState.Theme is stubbed since whole-app state
# is unrelated to the render; the two concrete MediaDockSkin values are chosen
# directly, and no whole-app launch or preferences changes are needed.
python3 - "$d/FixtureTheme.swift" <<'PY'
from pathlib import Path
import sys
src=Path("Housekeeping/Sources/UI/RetroStyles.swift").read_text()
Path(sys.argv[1]).write_text("import AppKit\nimport SwiftUI\nimport Foundation\nenum AppState { enum Theme: String { case liquidGlass = \"Liquid Glass\" } }\n"+src[src.index("struct HousekeepingInk {"):src.index("// MARK: - Retro Typography")]+src[src.index("struct UIStyle {"):src.index("// MARK: - Theme-aware chrome")])
PY
build "${src[@]}" "$base"/{AppModel,MainViews,RetroTheme,RootView}.swift "$core/TextZoom.swift" "$d/FixtureTheme.swift" "$test/RecoveryLayout.swift" -o "$d/layout"
run "$d/layout"
