#!/usr/bin/env python3
"""Offline regression checks for trust-list snapshot validation."""
import importlib.util
import json
import pathlib
import shutil
import tempfile
import unittest

path = pathlib.Path(__file__).with_name('trust-list.py')
spec = importlib.util.spec_from_file_location('trust_list', path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class SnapshotTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.directory = pathlib.Path(self.tmp.name)
        for stem, _ in module.KINDS.values():
            for ext in ('.json', '.pem'):
                shutil.copyfile(module.DEST / (stem + ext), self.directory / (stem + ext))

    def test_matches_snapshot(self):
        expected = json.loads((module.DEST / 'snapshot.json').read_text())
        self.assertEqual(module.inspect(self.directory, expected['source_commit']), expected)

    def test_rejects_unknown_status_and_future_status(self):
        path = self.directory / 'C2PA-TRUST-LIST.json'
        original = json.loads(path.read_text())
        for field, value in [('ServiceStatus', 'unexpected'), ('StatusStartingTime', '2100-01-01T00:00:00Z')]:
            data = json.loads(json.dumps(original))
            data['LoTE']['TrustedEntitiesList'][0]['TrustedEntityServices'][0]['ServiceInformation'][field] = value
            path.write_text(json.dumps(data))
            with self.assertRaises(ValueError):
                module.inspect(self.directory, module.COMMIT)

    def test_rejects_mismatched_or_duplicate_pem(self):
        path = self.directory / 'C2PA-TRUST-LIST.pem'
        original = path.read_bytes()
        path.write_bytes(original + original)
        with self.assertRaises(ValueError):
            module.inspect(self.directory, module.COMMIT)
        path.write_bytes(b'')
        with self.assertRaises(ValueError):
            module.inspect(self.directory, module.COMMIT)

if __name__ == '__main__':
    unittest.main()
