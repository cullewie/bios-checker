#!/usr/bin/env python3
"""Release steps for IWR.ps1's pins.

  python3 tools/release.py manifest        writes src/manifest.json (every file under src: path, size, SHA-256)
  python3 tools/release.py pin <commit>    sets IWR.ps1's $PayloadCommit to <commit> and $ManifestSha256 to the
                                           SHA-256 of src/manifest.json

A release is two commits: the files with their manifest, then the pin of that commit in IWR.ps1.
"""
import hashlib
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / 'src'
MANIFEST = SRC / 'manifest.json'


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def manifest():
    files = []
    for p in sorted(SRC.rglob('*')):
        if p.is_file() and p != MANIFEST:
            files.append({'path': p.relative_to(SRC).as_posix(), 'size': p.stat().st_size, 'sha256': sha(p)})
    MANIFEST.write_text(json.dumps({'schemaVersion': 1, 'files': files}, indent=1) + '\n', encoding='utf-8', newline='\n')
    print(f'{MANIFEST.relative_to(ROOT)}: {len(files)} files, sha256 {sha(MANIFEST)}')


def pin(commit):
    if not re.fullmatch(r'[0-9a-f]{40}', commit):
        sys.exit('commit: 40 hex characters')
    iwr = ROOT / 'IWR.ps1'
    t = iwr.read_text(encoding='utf-8')
    for key, value in (('PayloadCommit', commit), ('ManifestSha256', sha(MANIFEST))):
        t, n = re.subn(r"(\$%s = ')[0-9a-f]+(')" % key, r'\g<1>%s\g<2>' % value, t)
        if n != 1:
            sys.exit(f'{key} not found in IWR.ps1')
    iwr.write_text(t, encoding='utf-8', newline='\n')
    print(f'IWR.ps1: {commit[:12]}, manifest {sha(MANIFEST)[:12]}')


if __name__ == '__main__':
    if len(sys.argv) >= 2 and sys.argv[1] == 'manifest':
        manifest()
    elif len(sys.argv) == 3 and sys.argv[1] == 'pin':
        pin(sys.argv[2])
    else:
        sys.exit(__doc__)
