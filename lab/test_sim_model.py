import os
from pathlib import Path
import subprocess
import unittest
from zlib import crc32

from replay import ORDER
from sim_model import _classify, learn


class SyntheticModelTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        out = Path(os.environ.get("MG_BUILD", "build"))
        cls.build = int((out / "host/build_id.h").read_text().split()[2][:-3], 16)
        cls.first, cls.second, cls.failed = (
            subprocess.check_output([out / "simulate", str(i)]) for i in (1, 2, 3))

    def test_synthetic_windows(self):
        self.assertEqual(learn(self.build, self.first, self.second),
                         {"centroids": {"A": 100002.5, "B": 100502.5},
                          "matches": 41, "windows": 41})

    def test_only_training_labels_set_centers(self):
        training = [12 if label == "A" else 4 for label in ORDER]
        centers, predictions = _classify(training, [1, 9, 7, 1000])
        self.assertEqual(centers, {"A": 12, "B": 4})
        self.assertEqual(predictions, "BABA")

    def test_reject_unverified_stale_faulted_or_damaged_input(self):
        raw = b"RAW1" + self.first[4:-4]
        raw += crc32(raw).to_bytes(4, "little")
        for first, second in ((raw, self.second), (self.first, self.first),
                              (self.first, self.failed), (self.first[:-1], self.second)):
            with self.assertRaises(ValueError):
                learn(self.build, first, second)
