#!/usr/bin/python3
"""Positive synthetic native caller fixture. No user media, network lookup, or UI dialogs."""
import hashlib
import json
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

SECRET = os.environ["BOOKBIND_SESSION"]
assert os.getppid() == int(os.environ["BOOKBIND_PARENT"])
PROOF = hashlib.sha256(("Bookbind readiness:" + SECRET).encode()).hexdigest()
HTML = b"""<!doctype html><title>starting</title><script>
history.replaceState(null, '', '/');
window.__bookbindReply = (_, data) => document.title = data.error || 'unexpected';
window.webkit.messageHandlers.bookbind.postMessage({id: 1, cmd:'fixtureOnly'});
</script>"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/ready":
            body = json.dumps({"pid": os.getpid(), "proof": PROOF}).encode()
            mime = "application/json"
        elif self.path == "/":
            body, mime = HTML, "text/html"
            # End only this fixture child, after WebKit has used its page.
            threading.Timer(3.0, lambda: os._exit(0)).start()
        else:
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def exit_with_parent():
    parent = int(os.environ["BOOKBIND_PARENT"])
    while os.getppid() == parent:
        time.sleep(0.1)
    os._exit(0)


threading.Thread(target=exit_with_parent, daemon=True).start()
HTTPServer(("127.0.0.1", int(os.environ["BOOKBIND_PORT"])), Handler).serve_forever()
