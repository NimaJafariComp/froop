from dataclasses import replace
import math
import unittest

from scripts.interval_reference import Endpoint, Interval, compare_endpoints, evaluate


def fixture(durations=(900, 1100), ticks=(900, 1100)):
    """Two alternating intervals per two seconds on a synthetic clock."""
    pulse, ecg = [], []
    t = 0
    for i in range(300):
        end = t + durations[i % 2]
        row = Interval("synthetic_ecg", 1, i, t, end, "clean_nn")
        ecg.append(row)
        pulse.append(replace(row, source="synthetic_mg", ticks=ticks[i % 2]))
        t = end
    return dict(condition="rest", timing="synthetic_aligned_ms", expected=300,
                candidate=pulse, reference=ecg)


class IntervalReferenceTests(unittest.TestCase):
    def test_same_duration_different_successive_differences(self):
        alternating = evaluate(**fixture())
        constant = evaluate(**fixture((1000, 1000), (1000, 1000)))
        self.assertEqual(alternating["adjacent_pairs"], 299)
        self.assertEqual(alternating["coverage"], 1)
        self.assertEqual(set(alternating["scales"]), {1000, 1024})
        self.assertEqual(constant["scales"][1000]["window"]["rmssd_ms"], 0)
        self.assertEqual(alternating["scales"][1000]["window"],
                         dict(rmssd_ms=200, ecg_rmssd_ms=200, rmssd_error_ms=0, elapsed_error_ms=0))
        other = alternating["scales"][1024]
        self.assertEqual(other["bias_ms"], -23.4375)
        self.assertEqual(other["mae_ms"], 23.4375)
        self.assertEqual(other["window"],
                         dict(rmssd_ms=195.3125, ecg_rmssd_ms=200,
                              rmssd_error_ms=-4.6875, elapsed_error_ms=-7031.25))

    def test_alternate_clock_and_cancelling_interval_errors(self):
        trial = fixture((875, 1125), (896, 1152))
        trial["condition"] = "movement"
        result = evaluate(**trial)
        self.assertEqual(result["condition"], "movement")
        self.assertEqual(result["scales"][1024]["mae_ms"], 0)
        self.assertEqual(result["scales"][1000]["window"]["elapsed_error_ms"], 7200)
        shifted = evaluate(**fixture(ticks=(910, 1090)))["scales"][1000]
        self.assertEqual(shifted["bias_ms"], 0)
        self.assertEqual(shifted["mae_ms"], 10)
        self.assertEqual(shifted["max_segment_clock_error_ms"], 10)
        self.assertEqual(shifted["window"]["rmssd_error_ms"], -20)

    def test_missing_rows_on_both_sides_never_shift_or_bridge(self):
        trial = fixture(ticks=(901, 1101))
        # Retain only two runs of two paired intervals and one isolated interval.
        trial["candidate"] = [trial["candidate"][i] for i in (1, 2, 4, 5, 6, 8)]
        trial["reference"] = [trial["reference"][i] for i in (1, 2, 3, 4, 5, 8)]
        report = evaluate(**trial)
        self.assertEqual(report["candidate_missing"], 294)
        self.assertEqual(report["reference_missing"], 294)
        self.assertEqual(report["paired"], 5)
        self.assertEqual(report["adjacent_pairs"], 2)
        self.assertEqual(report["coverage"], 4900 / 300000)
        self.assertAlmostEqual(report["rejected_fraction"], 295 / 300)
        self.assertEqual(report["scales"][1000]["max_segment_clock_error_ms"], 2)
        self.assertEqual(report["scales"][1000]["mae_ms"], 1)
        for errors in report["scales"].values():
            self.assertIsNone(errors["window"])

    def test_quality_exclusions_and_empty_series(self):
        trial = fixture()
        for i, status in enumerate(("artifact", "off_body", "unknown", "corrected", "interrupted")):
            rows = trial["candidate" if i % 2 else "reference"]
            rows[2 * i + 1] = replace(rows[2 * i + 1], quality=status)
        report = evaluate(**trial)
        self.assertEqual(report["paired"], 295)
        self.assertEqual(report["adjacent_pairs"], 289)
        self.assertEqual(report["candidate_excluded"], 2)
        self.assertEqual(report["reference_excluded"], 3)
        self.assertIsNone(report["scales"][1000]["window"])
        trial["candidate"] = []
        empty = evaluate(**trial)
        self.assertEqual(empty["coverage"], 0)
        for metrics in empty["scales"].values():
            self.assertTrue(all(value is None for value in metrics.values()))

    def test_reject_duplicate_reordered_wrong_trial_or_false_timing(self):
        trial = fixture()
        for side in ("candidate", "reference"):
            rows = trial[side]
            for broken in (rows[::-1], rows + rows[-1:], rows[1:4] + rows[:1]):
                with self.assertRaises(ValueError):
                    evaluate(**(trial | {side: broken}))
            for field in (dict(trial=2), dict(source="phone"), dict(index=True),
                          dict(index=-1), dict(index=300), dict(start_ms=1),
                          dict(end_ms=901), dict(start_ms=math.nan),
                          dict(end_ms=math.inf), dict(quality=True)):
                with self.subTest(field=field, side=side), self.assertRaises(ValueError):
                    evaluate(**(trial | {side: [replace(rows[0], **field)]}))
        for change in (dict(timing=None), dict(timing="receipt_ms"), dict(timing="drift"),
                       dict(condition=None), dict(expected=True), dict(expected=301)):
            with self.assertRaises(ValueError):
                evaluate(**(trial | change))

    def test_invalid_tick_or_reference_payload(self):
        trial = fixture()
        for bad in (0, -1, True, None, 65536, 1000.0, math.nan, math.inf, "900"):
            with self.subTest(ticks=bad), self.assertRaises(ValueError):
                evaluate(**(trial | dict(candidate=[replace(trial["candidate"][0], ticks=bad)])))
        with self.assertRaises(ValueError):
            evaluate(**(trial | dict(reference=[replace(trial["reference"][0], ticks=900)])))

    def test_matching_annotations_do_not_excuse_a_broken_clock(self):
        for index, change in ((0, dict(start_ms=1)), (1, dict(start_ms=899)),
                              (1, dict(start_ms=901)), (-1, dict(end_ms=299999)),
                              (2, dict(trial=2))):
            trial = fixture()
            for side in ("candidate", "reference"):
                rows = trial[side]
                rows[index] = replace(rows[index], **change)
            with self.subTest(index=index, change=change), self.assertRaises(ValueError):
                evaluate(**trial)


class EndpointComparisonTests(unittest.TestCase):
    @staticmethod
    def trial(pulse=(450_000, 950_000, 1_450_000, 2_450_000),
              ecg=(250_000, 750_000, 1_250_000, 2_250_000), ticks=(None, 500, 500, 1000)):
        return dict(condition="rest", timing="independent_endpoints_us",
                    offset_us=-200_000, uncertainty_us=10_000,
                    candidate=[Endpoint("mg_endpoint", 1, 10+i, t, "clean_nn", i == 0, ticks[i])
                               for i, t in enumerate(pulse)],
                    reference=[Endpoint("ecg_peak", 1, 30+i, t, "clean_nn", i == 0)
                               for i, t in enumerate(ecg)])

    def test_offset_partial_edges_and_repeated_codes(self):
        result = compare_endpoints(**self.trial())
        self.assertEqual((result["matched"], result["paired"], result["paired_500"]), (4, 3, 2))
        self.assertEqual(result["scales"][1000]["mae_ms"], 0)
        self.assertEqual(result["scales"][1024]["mae_ms"], 15.625)
        self.assertIsNone(result["scales"][1000]["window"])
        other = compare_endpoints(**self.trial(ticks=(None, 512, 512, 1024)))
        self.assertEqual(other["scales"][1024]["mae_ms"], 0)
        # The magnitudes must never change which endpoints match.
        substitutions = compare_endpoints(**self.trial(ticks=(None, 1000, 500, 500)))
        self.assertEqual(substitutions["scales"][1000]["bias_ms"], 0)
        self.assertGreater(substitutions["scales"][1000]["mae_ms"], 300)

    def test_matching_ticks_can_hide_endpoint_spacing_error(self):
        ecg = [250_000 + i * 1_000_000 for i in range(7)]
        for jitter in (0, 100_000):
            pulse = [t + 200_000 + (jitter if i % 2 else -jitter) for i, t in enumerate(ecg)]
            trial = self.trial(pulse, ecg, [None] + [1000] * 6)
            trial["uncertainty_us"] = 100_000
            result = compare_endpoints(**trial)
            self.assertEqual((result["matched"], result["paired"]), (7, 6))
            self.assertEqual(result["scales"][1000]["mae_ms"], 0)
            self.assertIsNone(result["scales"][1000]["window"])
            self.assertEqual(result["endpoint_spacing_mae_ms"], 2 * jitter / 1000)

    def test_same_tick_errors_can_have_different_successive_differences(self):
        peaks = [250_000 + i * 1_000_000 for i in range(9)]
        pulse = [t + 200_000 for t in peaks]
        for errors, total in (([10, -10] * 4, 140), ([10, -10, -10, 10] * 2, 80)):
            trial = self.trial(pulse, peaks, [None] + [1000 + x for x in errors])
            result = compare_endpoints(**trial)
            self.assertEqual(result["endpoint_spacing_mae_ms"], 0)
            scale = result["scales"][1000]
            self.assertEqual((scale["bias_ms"], scale["mae_ms"], scale["max_segment_clock_error_ms"]), (0, 10, 10))
            self.assertEqual(result["adjacent_pairs"], 7)
            self.assertAlmostEqual(scale["successive_difference_mae_ms"], total / 7)
            self.assertAlmostEqual(result["scales"][1024]["successive_difference_mae_ms"], total / 7 * 1000 / 1024)
            self.assertIsNone(scale["window"])

    def test_split_and_merge_cancel_in_count_total_and_rmssd(self):
        # [500, 500, 1000] versus [1000, 500, 500]. No two matches
        # are adjacent on both clocks, despite identical summary statistics.
        result = compare_endpoints(**self.trial(ecg=(250_000, 1_250_000, 1_750_000, 2_250_000)))
        self.assertEqual((result["matched"], result["paired"]), (3, 0))
        self.assertIsNone(result["endpoint_spacing_mae_ms"])
        self.assertEqual((result["candidate_only"], result["reference_only"]), (1, 1))
        self.assertIsNone(result["scales"][1000]["mae_ms"])

    def test_fixed_alignment_boundary_no_refitting_or_bridging(self):
        trial = self.trial(pulse=(440_000, 960_000, 1_460_001, 2_450_000))
        result = compare_endpoints(**trial)
        # The first two are at opposite inclusive limits. The third is 1 us late.
        self.assertEqual((result["matched"], result["paired"]), (3, 1))
        self.assertEqual(result["endpoint_spacing_mae_ms"], 20)
        self.assertEqual((result["candidate_only"], result["reference_only"]), (1, 1))
        self.assertEqual(result["scales"][1000]["mae_ms"], 0)
        trial["offset_us"] = 0
        self.assertEqual(compare_endpoints(**trial)["matched"], 0)

    def test_never_bridge_a_gap_exclusion_or_missing_word(self):
        for side in ("candidate", "reference"):
            for changes, expected in ((dict(starts_segment=True), 2), (dict(quality="unknown"), 1)):
                trial = self.trial()
                rows = trial[side]
                rows[1] = replace(rows[1], **changes)
                self.assertEqual(compare_endpoints(**trial)["paired"], expected)
        trial = self.trial()
        for side in ("candidate", "reference"):
            del trial[side][1]  # A common omission is visible only through the source ordinals.
        self.assertEqual(compare_endpoints(**trial)["paired"], 1)
        trial = self.trial(ticks=(None, 500, None, 1000))
        result = compare_endpoints(**trial)
        self.assertEqual(result["paired"], 2)
        self.assertEqual(result["adjacent_pairs"], 0)
        self.assertIsNone(result["scales"][1000]["successive_difference_mae_ms"])

    def test_withhold_unaligned_ambiguous_or_untrusted(self):
        trial = self.trial()
        for change in (dict(timing="receipt_us"), dict(timing="synthetic_aligned_ms"),
                       dict(offset_us=None), dict(offset_us=1_000_001), dict(uncertainty_us=True),
                       dict(uncertainty_us=150_001), dict(uncertainty_us=-1)):
            with self.assertRaises(ValueError):
                compare_endpoints(**(trial | change))
        for side in ("candidate", "reference"):
            rows = trial[side]
            for change in (dict(source="hrs_receipt"), dict(trial=2), dict(index=rows[0].index),
                           dict(time_us=rows[0].time_us), dict(time_us=rows[0].time_us + 9_000),
                           dict(time_us=300_999_999), dict(ticks=0), dict(starts_segment=1)):
                with self.subTest(side=side, change=change), self.assertRaises(ValueError):
                    compare_endpoints(**(trial | {side: [rows[0], replace(rows[1], **change)]}))
        self.assertEqual(compare_endpoints(**(trial | {"candidate": []}))["reference_only"], 4)
