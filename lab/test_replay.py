import os
from pathlib import Path
import struct
import subprocess
import unittest
from zlib import crc32

from optical_check import check_response
from replay import decode, align, evaluate, screen, ORIGIN, ORDER, SWITCHES, ANCHORS


def alter(blob, offset, fmt, value):
    changed = bytearray(blob)
    struct.pack_into("<" + fmt, changed, offset, value)
    struct.pack_into("<I", changed, len(changed) - 4, crc32(changed[:-4]))
    return bytes(changed)


class ReplayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        out = Path(os.environ.get("MG_BUILD", "build"))
        cls.build = int((out / "host/build_id.h").read_text().split()[2][:-3], 16)
        cls.exe = out / "simulate"
        cls.first, cls.second, cls.failed = (
            subprocess.check_output([cls.exe, str(i)]) for i in (1, 2, 3))

    def test_exact_driver_export(self):
        self.assertEqual(self.first, subprocess.check_output([self.exe, "1"]))
        for n, blob in enumerate((self.first, self.second), 1):
            recording = decode(blob)
            self.assertEqual(recording.marker, (self.build, 100 + n, n))
            self.assertEqual(len(recording.optical), 205)
            self.assertEqual(len(recording.motion), 410)
            for i, sample in enumerate(recording.optical):
                raw = 100000 + i % 5 + (500 if ORDER[i // 5] == 'B' else 0)
                self.assertEqual(sample, (i, ORIGIN + i * 20000, raw, 1))
            for i, sample in enumerate(recording.motion):
                tick = 64911 + i * 625
                self.assertEqual(sample, (tick, tick % 65536, -32767, 32767, 4660, -1, 0, -32513))
        self.assertTrue(evaluate(self.build, self.first, self.second))

    def test_retained_prefix_cannot_score(self):
        prefix = decode(self.failed)
        good = decode(self.first)
        self.assertEqual(prefix.optical, good.optical[:7])
        self.assertEqual(prefix.motion, good.motion[:12])
        self.assertEqual(prefix.faults, (3, 0, 3, 5))
        with self.assertRaisesRegex(ValueError, "fault"):
            evaluate(self.build, self.first, self.failed)

    def test_optical_without_motion(self):
        one, two, stopped = (subprocess.check_output([self.exe, str(i), "optical"])
                             for i in (1, 2, 3))
        self.assertEqual(decode(one).motion, [])
        self.assertEqual(decode(two).optical, decode(self.second).optical)
        self.assertTrue(evaluate(self.build, one, two, profile=1))
        with self.assertRaisesRegex(ValueError, "profile"):
            evaluate(self.build, one, self.second, profile=1)
        self.assertEqual(decode(stopped).optical, decode(one).optical[:6])
        with self.assertRaisesRegex(ValueError, "fault"):
            evaluate(self.build, one, stopped, profile=1)

    def test_missing_or_shifted_clock_evidence(self):
        rec = decode(self.first)
        for times, anchors in ((SWITCHES[:-1], ANCHORS), (SWITCHES, ()),
                               (SWITCHES[::-1], ANCHORS),
                               (SWITCHES, (ANCHORS[0], (ANCHORS[1][0], float("nan")))),
                               (SWITCHES, [(t, u+3) for t, u in ANCHORS])):
            with self.assertRaises(ValueError):
                screen(rec, times, anchors)

    def test_unverified_can_be_inspected_but_never_scored(self):
        raw = alter(self.first, 0, "4s", b"RAW1")
        with self.assertRaisesRegex(ValueError, "unverified"):
            evaluate(self.build, raw, self.second)
        record = decode(alter(alter(raw, 36, "I", 32768), 28, "I", 77))
        self.assertEqual((record.source, record.profile, record.tick_hz), (b"RAW1", 77, 32768))
        self.assertEqual(record.optical, decode(self.first).optical)

    def test_damage(self):
        for blob in (b"", self.first[:66], self.first[:-1], self.first + b"x",
                     self.first[:-5] + b"x" + self.first[-4:],
                     alter(self.first, 40, "I", 2**32 - 1)):
            with self.assertRaises(ValueError):
                decode(blob)

    def test_stale(self):
        for pair in ((self.first, self.first), (self.second, self.first),
                     (self.first, alter(self.second, 12, "Q", 101)),
                     (self.first, alter(self.second, 4, "Q", self.build ^ 1))):
            with self.assertRaisesRegex(ValueError, "marker"):
                evaluate(self.build, *pair)

    def test_screen_before_medians(self):
        row, axes = 64 + 7 * 24, 64 + 205 * 24
        for offset, fmt, value, reason in (
            (0, '4s', b'REAL', 'source'), (28, 'I', 1, 'profile'),
            (32, 'I', 2, 'channel'), (36, 'I', 0, 'clock'),
            (48, 'I', 1, 'fault'), (row, 'Q', 8, 'sequence'), (row, 'Q', 6, 'sequence'),
            (row + 8, 'Q', ORIGIN + 120000, 'timing'), (row + 8, 'Q', 0, 'timing'),
            (row + 16, 'I', 0, 'clipped'), (row + 16, 'I', 524287, 'clipped'),
            (row + 16, 'I', 100001, 'readback'), (axes + 10, 'h', 100, 'readback'),
            (row + 20, 'I', 2, 'channel'), (axes + 8, 'H', 0, 'motion'),
            (axes + 10, 'h', -32768, 'motion'), (axes + 22, 'Q', 65537, 'motion')):
            with self.subTest(offset=offset, value=value), self.assertRaisesRegex(ValueError, reason):
                evaluate(self.build, self.first, alter(self.second, offset, fmt, value))

    def test_response_miss_after_screening(self):
        flat = self.second
        for i in range(205):
            flat = alter(flat, 64 + 24*i + 16, "I", 100000)
        self.assertFalse(check_response({"direction": 1, "noise_floor": 10, "runs":
                                         [screen(decode(self.first)), screen(decode(flat))]}))
        with self.assertRaisesRegex(ValueError, "readback"):
            evaluate(self.build, self.first, flat)

    def test_alignment(self):
        self.assertEqual(align([0, 5000, 10000], (0, 10), (10000, 160012)), [10, 80011, 160012])
        for a, b in (((0, 0), (10000, 160100)), ((1, 2), (10000, 160000)),
                     ((0, 1), (9999, 159985)), ((0, 1), (0, 3)), ((0, 4), (1, 3))):
            with self.assertRaises(ValueError):
                align([0, 10000], a, b)
