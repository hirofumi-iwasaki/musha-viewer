# Official C2PA trust list snapshot

The official manifest and TSA JSON and PEM files are unchanged from
[c2pa-org/conformance-public commit 4932607d0fb7355f33ed8521abaeb50d9a3b66e1](https://github.com/c2pa-org/conformance-public/tree/4932607d0fb7355f33ed8521abaeb50d9a3b66e1/trust-list).
They are distributed under CC BY 4.0; see `THIRD_PARTY_NOTICES.md`.
`snapshot.json` records the pinned source, separate identifiers and download URLs,
sequence, timestamps, hashes and DER certificate fingerprints. The identifiers
are locally assigned policy URIs, distinct from the download URLs.

Run `python3 scripts/trust-list.py validate` and
`python3 scripts/test-trust-list.py` to validate without network access. Python 3
and OpenSSL are required. For an update, use `python3 scripts/trust-list.py update
--commit <40-character-commit> --fetch`, or replace `--fetch` with `--source
<directory>` containing all four files from that commit. The command rejects
rollback and inconsistent inputs and writes a separate `trust-list-update/`
directory. Inspect the upstream commit and its license, the displayed metadata
and certificate fingerprint diff, and update freshness before manually adopting
its files. Source URLs and hashes establish reproducibility, not upstream
identity or independent authenticity; verify the commit through a trusted channel.
The application never fetches these lists at runtime.
