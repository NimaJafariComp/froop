import unittest

from scripts.sleep_validation import evaluate


def predictions(labels, **changes):
    evidence = dict(source="synthetic_mg", aligned=True, motion=True, pulse=True, worn=True) | changes
    return [(30 * i, label, evidence) for i, label in enumerate(labels)]


def reference(labels):
    return [(30 * i, label) for i, label in enumerate(labels)]


class SleepValidationTests(unittest.TestCase):
    def test_cross_midnight_quiet_wake_and_signed_errors(self):
        start = 86400 - 90
        scored = evaluate(start, start + 300,
                          candidate=[(t + start, s, e) for t, s, e in predictions("WSSSSSSSWW")],
                          reference=[(t + start, s) for t, s in reference("WWSSWSSWWW")])
        self.assertEqual(scored["wake"], dict(reference=6, paired=6, correct=3,
                                              sensitivity=0.5, yield_fraction=0.5))
        self.assertEqual(scored["sleep"]["sensitivity"], 1)
        self.assertEqual(scored["paired_dropout"], 0)
        self.assertEqual(scored["night"]["reference"],
                         dict(onset_s=start + 60, end_s=start + 210, window_s=150, latency_s=60,
                              waso_s=30, total_sleep_s=120))
        self.assertEqual(scored["night"]["signed_error"],
                         dict(onset_s=-30, end_s=30, window_s=60, latency_s=-30,
                              waso_s=-30, total_sleep_s=90))

    def test_no_sleep_or_no_wake(self):
        result = evaluate(0, 90, candidate=predictions("WWW"), reference=reference("WSW"))
        self.assertEqual(result["night"]["candidate"]["total_sleep_s"], 0)
        self.assertEqual(result["night"]["signed_error"]["total_sleep_s"], -30)
        for key in ("onset_s", "end_s", "latency_s", "waso_s", "window_s"):
            self.assertIsNone(result["night"]["candidate"][key])
            self.assertIsNone(result["night"]["signed_error"][key])
        asleep = evaluate(0, 90, candidate=predictions("SSS"), reference=reference("SSS"))
        self.assertEqual(asleep["night"]["candidate"]["latency_s"], 0)
        self.assertEqual(asleep["night"]["candidate"]["waso_s"], 0)
        self.assertIsNone(asleep["wake"]["sensitivity"])
        self.assertIsNone(asleep["wake"]["yield_fraction"])

    def test_abstaining_on_wake_cannot_hide_dropout(self):
        rows = predictions(["W", "S", None, "S", "W"])
        result = evaluate(0, 150, candidate=rows[:-1], reference=reference("WSWSW"))
        self.assertEqual((result["expected"], result["paired"]), (5, 3))
        self.assertEqual((result["candidate_missing"], result["candidate_abstained"]), (1, 1))
        self.assertAlmostEqual(result["paired_dropout"], 0.4)
        self.assertEqual(result["wake"]["sensitivity"], 1)
        self.assertEqual(result["wake"]["yield_fraction"], 1 / 3)
        self.assertIsNone(result["night"])

    def test_no_motion_no_contact_or_no_source(self):
        for changes in [dict(motion=False), dict(pulse=False), dict(worn=False), dict(motion=1),
                        dict(aligned=False), dict(source="phone"), dict(source=None)]:
            with self.subTest(changes=changes):
                score = evaluate(0, 60, candidate=predictions("SS", **changes), reference=reference("WS"))
                self.assertEqual(score["candidate_abstained"], 2)
                self.assertIsNone(score["night"])
                self.assertIsNone(score["wake"]["sensitivity"])
                self.assertEqual(score["wake"]["yield_fraction"], 0)

    def test_missing_epochs_are_never_shifted_or_filled(self):
        truth = reference("WSSW")
        for rows in ([], predictions("WSSW")[1:], predictions("WSSW")[:1] + predictions("WSSW")[2:]):
            result = evaluate(0, 120, candidate=rows, reference=truth)
            self.assertEqual(result["candidate_missing"], 4 - len(rows))
            self.assertEqual(result["paired"], len(rows))
            self.assertEqual(result["sleep"]["correct"], sum(s == "S" for _, s, _ in rows))
            self.assertIsNone(result["night"])
        result = evaluate(0, 120, candidate=predictions("SSSS"), reference=truth[1:3])
        self.assertEqual(result["reference_missing"], 2)
        self.assertIsNone(result["night"])
        self.assertIsNone(result["wake"]["sensitivity"])

    def test_reject_overlap_off_grid_clock_reset_and_unknown_labels(self):
        truth = reference("WS")
        for rows in (truth * 2, truth[::-1], [(1, "W")], [(-30, "W")], [(60, "S")],
                     [(False, "S")], [(0, "REM")], predictions("SS")):
            with self.assertRaises(ValueError):
                evaluate(0, 60, candidate=predictions("SS"), reference=rows)
        for stop in (0, 31, 86430, 60.0):
            with self.assertRaises(ValueError):
                evaluate(0, stop, candidate=predictions("SS"), reference=truth)
        with self.assertRaises(ValueError):
            evaluate(0, 60, candidate=truth, reference=truth)
