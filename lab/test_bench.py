import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from bench import compare, load, save, restore
from replay import decode
from test_replay import alter


class BenchTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        exe = Path(os.environ.get("MG_BUILD", "build")) / "simulate"
        cls.blob = subprocess.check_output([exe, "1"])
        cls.failed = subprocess.check_output([exe, "3"])

    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.db = Path(tmp.name) / "bench.sqlite"

    def test_cli_replay_and_exit_codes(self):
        def cli(code, *args):
            process = subprocess.run([sys.executable, "-B", "bench.py", *args],
                                     text=True, capture_output=True)
            self.assertEqual(process.returncode, code, process.stderr)
            return process.stdout
        source = self.db.with_suffix(".sim")
        source.write_bytes(self.blob)
        trace = self.db.with_suffix(".json")
        trace.write_text(json.dumps(self.reference()))
        self.assertEqual(json.loads(cli(0, "compare", source, trace))["max_error_ticks"], 0)
        trace.write_text('{"events": [], "events": []}')
        cli(2, "compare", source, trace)
        result = json.loads(cli(0, "store", self.db, source))
        dest = self.db.with_suffix(".out")
        cli(0, "restore", self.db, result["digest"], dest)
        self.assertEqual(dest.read_bytes(), self.blob)
        cli(2, "restore", self.db, result["digest"], dest)
        source.write_bytes(self.failed)
        self.assertEqual(json.loads(cli(1, "store", self.db, source))["faults"], [3, 0, 3, 5])

    def test_lossless_reopen_and_duplicate(self):
        first = save(self.db, self.blob)
        self.assertEqual(first["state"], "stored")
        self.assertEqual(load(self.db, first["digest"]), self.blob)
        second = save(self.db, self.blob)
        self.assertEqual(second["state"], "duplicate")
        self.assertEqual(first["digest"], second["digest"])
        self.assertEqual((first["source"], first["optical"], first["motion"]), ("SIM1", 205, 410))
        self.assertLess(first["stored_bytes"], len(self.blob))
        self.assertEqual(self.db.stat().st_mode & 0o077, 0)

    def test_restore_no_partial_output_or_overwrite(self):
        digest = save(self.db, self.blob)["digest"]
        output = self.db.with_suffix(".out")
        with patch("bench.os.fsync", side_effect=OSError("interrupted")), self.assertRaises(OSError):
            restore(self.db, digest, output)
        self.assertFalse(output.exists())
        restore(self.db, digest, output)
        self.assertEqual(output.read_bytes(), self.blob)
        self.assertEqual(output.stat().st_mode & 0o077, 0)
        output.write_bytes(b"keep")
        with self.assertRaises(FileExistsError):
            restore(self.db, digest, output)
        self.assertEqual(output.read_bytes(), b"keep")

    def test_foreign_database_left_intact(self):
        db = sqlite3.connect(self.db)
        db.execute("PRAGMA application_id = 123")
        db.close()
        self.db.chmod(0o600)
        before = self.db.read_bytes()
        with self.assertRaisesRegex(ValueError, "unrelated"):
            save(self.db, self.blob)
        self.assertEqual(before, self.db.read_bytes())

    def test_collision_never_overwrites(self):
        first = save(self.db, self.blob)
        other = alter(self.blob, 80, "I", 888)
        conflict = save(self.db, other)
        self.assertEqual(conflict["state"], "conflict")
        self.assertEqual(save(self.db, self.blob)["state"], "conflict")
        self.assertEqual(load(self.db, first["digest"]), self.blob)
        self.assertEqual(load(self.db, conflict["digest"]), other)
        unverified = alter(self.blob, 0, "4s", b"RAW1")
        self.assertEqual(save(self.db, unverified)["state"], "stored")

    def test_refuse_corruption_and_preserve_prefix(self):
        with self.assertRaises(ValueError):
            save(self.db, self.blob[:-1])
        self.assertFalse(self.db.exists())
        failed = save(self.db, self.failed)
        self.assertEqual(failed["faults"], (3, 0, 3, 5))
        self.assertEqual(load(self.db, failed["digest"]), self.failed)
        with self.assertRaisesRegex(ValueError, "fault"):
            compare(self.failed, {})
        with self.assertRaisesRegex(ValueError, "marker"):
            save(self.db, alter(self.blob, 4, "Q", 0))

    def test_stored_damage_never_confirms_duplicate(self):
        first = save(self.db, self.blob)
        db = sqlite3.connect(self.db)
        with db:
            db.execute("UPDATE captures SET payload = x'00'")
        db.close()
        with self.assertRaisesRegex(ValueError, "damaged"):
            load(self.db, first["digest"])
        with self.assertRaisesRegex(ValueError, "damaged"):
            save(self.db, self.blob)

    def reference(self):
        rec = decode(self.blob)
        return dict(source="SIM1", marker=list(rec.marker), profile=2, tick_hz=1000000,
                    channel=1, optical=[list(row) for row in rec.optical],
                    motion=[list(row) for row in rec.motion],
                    events=[4294960000 + 20000*i for i in range(205)],
                    period_ticks=20000, tolerance_ticks=3)

    def test_reference_requires_every_event_and_native_field(self):
        trace = self.reference()
        trace["events"][4] += 3
        self.assertEqual(compare(self.blob, trace)["max_error_ticks"], 3)
        self.assertEqual(compare(self.blob, trace)["source"], "SIM1")
        for key, value in (("events", trace["events"][:-1]), ("events", trace["events"][::-1]),
                           ("optical", []), ("motion", []), ("channel", True), ("profile", 3),
                           ("marker", [1, 2, 3]), ("tick_hz", 1), ("source", "RAW1"),
                           ("tolerance_ticks", -1), ("tolerance_ticks", 10000),
                           ("period_ticks", 0)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                compare(self.blob, {**trace, key: value})
        for key, pos in (("optical", 2), ("motion", 3)):
            bad = self.reference()
            bad[key][4][pos] += 1
            with self.assertRaises(ValueError):
                compare(self.blob, bad)
        trace["events"][4] += 1
        with self.assertRaisesRegex(ValueError, "event"):
            compare(self.blob, trace)

    def test_raw_input_stays_unverified(self):
        raw = alter(self.blob, 0, "4s", b"RAW1")
        trace = dict(self.reference(), source="RAW1")
        self.assertEqual(compare(raw, trace)["source"], "RAW1")
        for offset, fmt, value in ((64+24, "Q", 2), (64+24+8, "Q", 4294960000),
                                   (64+24+20, "I", 99), (64+24*205+8, "H", 6)):
            bad = alter(raw, offset, fmt, value)
            with self.assertRaises(ValueError):
                compare(bad, dict(trace, optical=[list(r) for r in decode(bad).optical],
                                  motion=[list(r) for r in decode(bad).motion]))
