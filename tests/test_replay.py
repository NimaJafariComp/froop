import json
import unittest

from scripts.replay import replay, simulate, count_slots


def record(seq, time_ms, bpm=72):
    return json.dumps({"seq": seq, "device_ms": time_ms, "bpm": bpm}).encode()


class ReplayTests(unittest.TestCase):
    def test_resume(self):
        rows = list(simulate())
        # Stop mid-transfer, resume with overlapping pages.
        result = replay(rows)
        self.assertEqual(result, replay(rows))
        self.assertEqual(replay(rows[:3] + rows[1:]), dict(result, rejected_lines=[8, 9]))
        self.assertEqual(result["samples"], [(0, 0, 70), (1, 1000, 70),
                                             (3, 3000, 71), (4, 500, 72)])
        self.assertEqual(result["gaps"], [(2, 2)])
        self.assertEqual(result["clock_breaks"], [4])
        self.assertEqual(result["rejected_lines"], [6, 7])
        self.assertNotIn("score", result)

    def test_conflicting_id(self):
        rows = [record(1, 5), record(1, 5, 75), record(1, 5)]
        self.assertEqual(replay(rows), replay(reversed(rows)))
        self.assertEqual(replay(rows)["conflicts"], [1])
        self.assertFalse(replay(rows)["samples"])

    def test_reject(self):
        bad = [b"{}", b"[]", b"null", b"{", b"\\xff", record(True, 3),
               record(-1, 0), record(1, -1), record(1, 2, 0), record(1, 2, 71.5),
               b'{"seq":0,"seq":1,"device_ms":0,"bpm":60}', b'{"bpm":NaN}']
        self.assertEqual(replay(bad)["rejected_lines"], list(range(1, len(bad)+1)))

    def test_clock_gap_without_missing_id(self):
        self.assertEqual(replay([record(1, 10), record(2, 5010)])["clock_breaks"], [2])

    def test_live_success_empty_history(self):
        # C02: receipts on either side of a disconnected window cannot fill it.
        live = replay([record(0, 0), record(601, 601000)])
        self.assertEqual(live["gaps"], [(1, 600)])
        self.assertEqual(count_slots([], [], 500, 600500, 50, 1000), (0, 600))
        cached = list(range(1000, 601000, 1000))
        self.assertEqual(count_slots(cached, cached, 500, 600500, 50, 1000), (0, 600))
        self.assertEqual(count_slots(cached * 2, [], 500, 600500, 50, 1000), (600, 600))

    def test_strict_window(self):
        # Two observations in one slot, one cached and two at uncertain boundaries.
        result = count_slots([100, 300, 400, 1100, 1980], {1100}, 0, 2000, 100, 1000)
        self.assertEqual(result, (1, 2))
        self.assertEqual(count_slots([1, 1001], set(), 0, 2000, 0, 1000), (2, 2))
        with self.assertRaises(ValueError):
            count_slots([True], [], 0, 1000, 0, 1000)
        for args in [(0, 1000, 500, 10), (0, 0, 0, 1), (0, 10, 0, 0), (0, 1000, 0, 0.1)]:
            with self.assertRaises(ValueError):
                count_slots([], set(), *args)
