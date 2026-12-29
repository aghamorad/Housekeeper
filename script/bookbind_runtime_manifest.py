#!/usr/bin/env python3
"""Bind the frozen engine to the exact versioned Python/static source."""
import hashlib
import json
from pathlib import Path
import sys


def source_files(root):
    return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(root.rglob('*')) if p.is_file() and p.name != '.DS_Store'
            and '__pycache__' not in p.parts}


if __name__ == '__main__':
    action, source, manifest = sys.argv[1:]
    expected = source_files(Path(source))
    path = Path(manifest)
    current = {'python': '3.15.3', 'engine': '1.5.5',
               'architectures': ['arm64', 'x86_64'], 'source_files': expected}
    if action == 'write':
        path.write_text(json.dumps(current, indent=2) + '\n')
    elif action == 'verify':
        # Reject the prior vulnerable frozen Python input even when book source
        # is byte-identical; exact runtime artifact hashes are checked separately.
        if json.loads(path.read_text()) != current:
            raise SystemExit('Bookbind source or patched runtime manifest differs: use the exact fresh universal runtime.')
    else:
        raise SystemExit('Expected write or verify')
