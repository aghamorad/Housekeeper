"""Static drift guards for ownership boundaries; paired with real Swift/WebKit checks."""
from pathlib import Path
import sys
import re
s = Path(sys.argv[1]).read_text()
cases = {
    "no PID signaling from responses": re.search(r'\bkill\(', s) is None,
    "no externally adopted engine": ".external(" not in s,
    "no cross-install engine discovery": "/Applications/Bookbind.app" not in s and "C3PO/Bookbind" not in s,
    "no unauthenticated home health shortcut": 'contains("\\"home\\"")' not in s,
    "nonpersistent web data": "config.websiteDataStore = .nonPersistent()" in s,
    "exact owned main-frame bridge": "message.webView === web, ownedPage, message.frameInfo.isMainFrame" in s,
    "immediate stale-session retirement": "process.terminationHandler =" in s and "removeScriptMessageHandler" in s,
    "no unverified queue preservation claim": "Nothing you had queued has been lost" not in s,
}
for name, valid in cases.items():
    print(("PASS" if valid else "FAIL"), name)
raise SystemExit(0 if all(cases.values()) else 1)
