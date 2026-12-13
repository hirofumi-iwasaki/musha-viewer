#!/usr/bin/env python3
"""Validate a pinned C2PA snapshot offline, or prepare a reviewed update.

Update: python3 scripts/trust-list.py update --commit FULL_COMMIT --source DIR
DIR must contain the four files from that same reviewed upstream commit. Use
--fetch instead of --source to download those files at the explicit commit.
Review the printed diff and source commit before adopting the changed files.
"""
import argparse
import base64
import datetime as dt
import difflib
import hashlib
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
DEST = ROOT / 'native/c2pa/trust'
COMMIT = '4932607d0fb7355f33ed8521abaeb50d9a3b66e1'
BASE = 'https://raw.githubusercontent.com/c2pa-org/conformance-public/{}/trust-list/{}'
TRUSTED = 'http://c2pa.org/conformance/trust-list/trusted'
UNTRUSTED = 'http://c2pa.org/conformance/trust-list/untrusted'
KINDS = {'manifest': ('C2PA-TRUST-LIST', 'http://c2pa.org/conformance/trust-list'),
         'tsa': ('C2PA-TSA-TRUST-LIST', 'http://c2pa.org/conformance/tsa-trust-list')}

def digest(data):
    return hashlib.sha256(data).hexdigest()

def instant(s):
    if not isinstance(s, str) or not s.endswith('Z'):
        raise ValueError('timestamp must be UTC: ' + str(s))
    return dt.datetime.fromisoformat(s[:-1] + '+00:00')

def certificate(data):
    # openssl rejects invalid X.509 certificates, not merely malformed base64.
    result = subprocess.run(['openssl', 'x509', '-inform', 'DER', '-outform', 'DER'],
                            input=data, capture_output=True, check=True)
    if result.stdout != data:
        raise ValueError('non-canonical certificate DER')
    return digest(data)

def inspect(directory, commit):
    result = {'source_commit': commit, 'manifest': {}, 'tsa': {}}
    for kind, (stem, uri) in KINDS.items():
        jb = (directory / (stem + '.json')).read_bytes()
        pb = (directory / (stem + '.pem')).read_bytes()
        lote = json.loads(jb)['LoTE']
        info = lote['ListAndSchemeInformation']
        issued, next_update = instant(info['ListIssueDateTime']), instant(info['NextUpdate'])
        if next_update <= issued or not isinstance(info['LoTESequenceNumber'], int) or info['LoTESequenceNumber'] < 1:
            raise ValueError('invalid issue, update or sequence')
        trusted, all_certs = [], set()
        for entity in lote['TrustedEntitiesList']:
            for service in entity['TrustedEntityServices']:
                item = service['ServiceInformation']
                status = item['ServiceStatus']
                if status not in (TRUSTED, UNTRUSTED):
                    raise ValueError('unknown status: ' + status)
                if instant(item['StatusStartingTime']) > issued:
                    raise ValueError('status starts after issue')
                for cert in item['ServiceDigitalIdentity']['X509Certificates']:
                    fp = certificate(base64.b64decode(cert['val'], validate=True))
                    if fp in all_certs:
                        raise ValueError('duplicate JSON certificate')
                    all_certs.add(fp)
                    if status == TRUSTED:
                        trusted.append(fp)
        blocks = re.findall(rb'-----BEGIN CERTIFICATE-----\s*(.*?)\s*-----END CERTIFICATE-----', pb, re.S)
        residue = re.sub(rb'-----BEGIN CERTIFICATE-----\s*.*?\s*-----END CERTIFICATE-----', b'', pb, flags=re.S)
        if any(not line.startswith(b'Subject\t') for line in residue.splitlines() if line.strip()):
            raise ValueError('unexpected PEM data')
        pem = [certificate(base64.b64decode(re.sub(rb'\s+', b'', b), validate=True)) for b in blocks]
        if not trusted or len(pem) != len(set(pem)) or sorted(trusted) != sorted(pem):
            raise ValueError('empty, duplicate, or mismatched trusted certificates')
        result[kind] = {'uri': uri, 'sequence': info['LoTESequenceNumber'],
                        'issued_at': info['ListIssueDateTime'], 'next_update': info['NextUpdate'],
                        'json_url': BASE.format(commit, stem + '.json'),
                        'pem_url': BASE.format(commit, stem + '.pem'),
                        'json_sha256': digest(jb), 'pem_sha256': digest(pb),
                        'certificate_sha256': sorted(trusted)}
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['validate', 'update'])
    parser.add_argument('--commit')
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--source', type=pathlib.Path)
    group.add_argument('--fetch', action='store_true')
    args = parser.parse_args()
    old = json.loads((DEST / 'snapshot.json').read_text()) if (DEST / 'snapshot.json').exists() else None
    if args.action == 'validate':
        if args.commit or args.source or args.fetch or old is None:
            parser.error('validate uses the pinned files only')
        if inspect(DEST, old['source_commit']) != old:
            raise ValueError('snapshot metadata does not match files')
        print('Snapshot validated offline')
        return
    if not args.commit or not re.fullmatch('[0-9a-f]{40}', args.commit) or not (args.source or args.fetch):
        parser.error('update requires a full lowercase commit and --source or --fetch')
    with tempfile.TemporaryDirectory() as tmp:
        staging = pathlib.Path(tmp)
        for stem, _ in KINDS.values():
            for ext in ('.json', '.pem'):
                name = stem + ext
                data = urllib.request.urlopen(BASE.format(args.commit, name), timeout=30).read() if args.fetch else (args.source / name).read_bytes()
                (staging / name).write_bytes(data)
        new = inspect(staging, args.commit)
        if old:
            for kind in KINDS:
                if new[kind]['sequence'] < old[kind]['sequence']:
                    raise ValueError('sequence rollback: ' + kind)
                if new[kind]['sequence'] == old[kind]['sequence'] and new[kind]['json_sha256'] != old[kind]['json_sha256']:
                    raise ValueError('changed list with unchanged sequence: ' + kind)
        before = json.dumps(old, indent=2, ensure_ascii=False).splitlines() if old else []
        after = json.dumps(new, indent=2, ensure_ascii=False).splitlines()
        print('\n'.join(difflib.unified_diff(before, after, fromfile='old', tofile='new', lineterm='')))
        # Prepare only. Human review precedes adoption.
        out = ROOT / 'trust-list-update'
        if out.exists():
            raise ValueError('trust-list-update already exists; review or remove it first')
        out.mkdir()
        for f in staging.iterdir():
            (out / f.name).write_bytes(f.read_bytes())
        (out / 'snapshot.json').write_text(json.dumps(new, indent=2, ensure_ascii=False) + '\n')
        print('Prepared trust-list-update; review source and diff before copying into native/c2pa/trust.')

if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        print('trust-list: ' + str(exc), file=sys.stderr)
        sys.exit(1)
