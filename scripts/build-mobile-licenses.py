#!/usr/bin/env python3
"""Build the offline mobile Rust license inventory from the locked Cargo graph.

Run inside the viewer container: scripts/cloud-run python3 scripts/build-mobile-licenses.py
Use --check to verify the checked-in asset is reproducible. Cargo runs offline.
"""
import argparse
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
ASSET = ROOT / 'assets' / 'rust-licenses.json.gz'


def build():
    spec = importlib.util.spec_from_file_location('collector', ROOT / 'scripts/collect-native-licenses.py')
    collector = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(collector)
    command = ['cargo', 'metadata', '--locked', '--offline', '--format-version', '1',
               '--manifest-path', str(ROOT / 'native/c2pa/Cargo.toml')]
    metadata = json.loads(subprocess.run(command, check=True, stdout=subprocess.PIPE).stdout)
    with tempfile.TemporaryDirectory() as temp:
        output = Path(temp) / 'inventory'
        collector.collect(metadata, output)
        index = (output / 'INDEX.md').read_text(encoding='utf-8')
        if not index.endswith('## Missing files requiring review\n\nNone reported.\n'):
            raise SystemExit('License inventory has missing files; review before packaging.')
        entries, texts = {}, {}
        for path in sorted(p for p in output.rglob('*') if p.is_file()):
            content = path.read_bytes()
            # All included license and notice files must be displayable without data loss.
            value = content.decode('utf-8')
            digest = hashlib.sha256(content).hexdigest()
            texts[digest] = value
            entries[path.relative_to(output).as_posix()] = digest
        payload = json.dumps({'entries': entries, 'texts': texts}, ensure_ascii=False,
                             sort_keys=True, separators=(',', ':')).encode('utf-8')
        return gzip.compress(payload, compresslevel=9, mtime=0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    data = build()
    if args.check:
        if not ASSET.exists() or ASSET.read_bytes() != data:
            raise SystemExit('Mobile Rust license asset differs; regenerate it.')
        print(f'Asset verified: {len(data)} bytes')
    else:
        ASSET.parent.mkdir(parents=True, exist_ok=True)
        ASSET.write_bytes(data)
        print(f'Wrote {ASSET}: {len(data)} bytes')


if __name__ == '__main__':
    main()
