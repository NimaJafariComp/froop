"""Synthetic checks of the decision rule only."""

import unittest

from optical_check import check_response


def fixture():
    return {
        "direction": 1,
        "noise_floor": 2,
        "runs": [
            {
                "real": [[[10, 99, 10], [14, 0, 14]] for _ in range(10)],
                "sham": [[[10], [11]] for _ in range(10)],
            }
            for _ in range(2)
        ],
    }


class OpticalCheckTests(unittest.TestCase):
    def test_nine_of_ten_in_each_run(self):
        data = fixture()
        for run in data["runs"]:
            run["real"][0] = [[10], [10]]
        self.assertTrue(check_response(data))
        data["runs"][1]["real"][1] = [[10], [9]]
        self.assertFalse(check_response(data))

    def test_predicted_decrease(self):
        data = fixture()
        data["direction"] = -1
        self.assertFalse(check_response(data))
        for run in data["runs"]:
            for pair in run["real"]:
                pair.reverse()
        self.assertTrue(check_response(data))

    def test_effect_must_exceed_both_controls(self):
        data = fixture()
        data["noise_floor"] = 4
        self.assertFalse(check_response(data))
        data["noise_floor"] = 2
        data["runs"][0]["sham"][3] = [[10], [6]]
        self.assertFalse(check_response(data))

    def test_malformed_input(self):
        data = fixture()
        for change in ({"runs": []}, {"runs": data["runs"][:1]}, {"direction": True},
                       {"direction": 0}, {"noise_floor": -1}, {"noise_floor": float("nan")}):
            with self.assertRaises(ValueError):
                check_response({**data, **change})
        for group in ("real", "sham"):
            for pairs in ([], [None] * 10, [[[], [1]]] * 10, [[[True], [1]]] * 10,
                          [[[1], [float("inf")]]] * 10):
                data = fixture()
                data["runs"][1][group] = pairs
                with self.assertRaises(ValueError):
                    check_response(data)
