"""Offline aggregate benchmark, separate from Pulse and from MG evidence.

Olivia Walch (2019), Motion and heart rate from a wrist-worn wearable and
labeled sleep from polysomnography v1.0.0, PhysioNet, ODC-By.
https://doi.org/10.13026/hmhs-py35
Walch, Huang, Forger and Goldstein, Sleep, https://doi.org/10.1093/sleep/zsz180
Pollard et al., Nature Health, https://doi.org/10.1038/s44360-026-00096-z

The recording window is given by PSG timing. No onset detection is tested.
Each timestamp starts a half-open 30-second interval. Use the within-night
nearest-rank 80th percentile of all scorable HR medians, ignoring PSG stage.
Strictly lower means sleep. Abstain for fewer than three HR samples.
Compare with predicting sleep for every identical eligible epoch.
"""
from bisect import bisect_right
from collections import Counter
from hashlib import sha256
import json
from math import isfinite
from pathlib import Path
import re
from statistics import median
import sys


ROOT = Path(__file__).resolve().parents[1] / ".build" / "psg-bench"
MANIFEST = "a227a4b611b044fe1d2a3498fdff560f4071ce5895d744d5b1f60a3ad784fa71"
TYPES = {"heart_rate": "heartrate", "labels": "labeled_sleep"}
STAGES = {0: "wake", 1: "sleep", 2: "sleep", 3: "sleep", 5: "sleep"}


def checked(path, digest):
    data = path.read_bytes()
    if sha256(data).hexdigest() != digest:
        raise ValueError("file checksum mismatch")
    return data


def pairs():
    manifest = checked(ROOT / "SHA256SUMS.txt", MANIFEST).decode("ascii")
    files = {key: {} for key in TYPES}
    for line in manifest.splitlines():
        digest, name = line.split()
        for folder, suffix in TYPES.items():
            match = re.fullmatch(rf"{folder}/([0-9]+)_{suffix}\.txt", name)
            if match:
                files[folder][match[1]] = (ROOT / name, digest)
    if len(files["labels"]) != 31 or files["labels"].keys() != files["heart_rate"].keys():
        raise ValueError("incomplete manifest")
    for key in sorted(files["labels"]):
        yield (checked(*files["heart_rate"][key]), checked(*files["labels"][key]))


def rows(data):
    for line in data.decode("ascii").splitlines():
        if not line.strip():
            continue
        t, value = map(float, line.replace(",", " ").split())
        if not isfinite(t) or not isfinite(value):
            raise ValueError("nonfinite data")
        yield t, value


def score(hr, psg, totals):
    starts, stages = zip(*rows(psg))
    if any(b - a != 30 for a, b in zip(starts, starts[1:])):
        raise ValueError("PSG timestamps not 30 seconds apart")
    epochs = [[] for _ in starts]
    for t, bpm in rows(hr):
        totals["hr_rows"] += 1
        i = bisect_right(starts, t) - 1
        if i >= 0 and t < starts[i] + 30:
            if bpm <= 0:
                raise ValueError("nonpositive BPM")
            epochs[i].append(bpm)
            totals["hr_rows_in_window"] += 1
    medians = [median(e) if len(e) >= 3 else None for e in epochs]
    values = sorted(m for m in medians if m is not None)
    totals["nights"] += 1
    totals["psg_epochs"] += len(starts)
    if values:
        totals["nights_with_eligible_hr"] += 1
        threshold = values[(4 * len(values) + 4) // 5 - 1]
    for stage, m in zip(stages, medians):
        truth = STAGES.get(stage)
        if not truth:
            totals["excluded_other_psg_labels"] += 1
            continue
        totals[truth] += 1
        if m is None:
            totals[truth + "_dropout"] += 1
            continue
        prediction = "sleep" if m < threshold else "wake"
        totals["ties"] += m == threshold
        totals[truth, prediction] += 1


def ratio(a, b):
    return round(a / b, 7) if b else None


def report(totals):
    wake, sleep = totals["wake"], totals["sleep"]
    w = wake - totals["wake_dropout"]
    s = sleep - totals["sleep_dropout"]
    n = w + s

    def metrics(correct_wake, correct_sleep):
        pw = correct_wake + s - correct_sleep
        ps = correct_sleep + w - correct_wake
        return {
            "wake_called_wake": correct_wake, "wake_called_sleep": w - correct_wake,
            "sleep_called_sleep": correct_sleep, "sleep_called_wake": s - correct_sleep,
            "predicted_wake": pw, "predicted_sleep": ps,
            "wake_precision": ratio(correct_wake, pw), "sleep_precision": ratio(correct_sleep, ps),
            "eligible_wake_recall": ratio(correct_wake, w), "eligible_sleep_recall": ratio(correct_sleep, s),
            "eligible_accuracy": ratio(correct_wake + correct_sleep, n),
            "eligible_balanced_accuracy": round((correct_wake/w + correct_sleep/s)/2, 7) if w and s else None,
            "all_labeled_wake_yield": ratio(correct_wake, wake),
            "all_labeled_sleep_yield": ratio(correct_sleep, sleep),
        }
    return {
        "files_verified": 2 * totals["nights"],
        "nights": totals["nights"], "nights_with_eligible_hr": totals["nights_with_eligible_hr"],
        "hr_rows": totals["hr_rows"], "hr_rows_in_window": totals["hr_rows_in_window"],
        "psg_epochs": totals["psg_epochs"], "excluded_other_psg_labels": totals["excluded_other_psg_labels"],
        "reference_wake": wake, "reference_sleep": sleep,
        "eligible": n, "eligible_wake": w, "eligible_sleep": s,
        "wake_dropped": wake-w, "sleep_dropped": sleep-s, "total_dropped": wake+sleep-n,
        "wake_coverage": ratio(w, wake), "sleep_coverage": ratio(s, sleep),
        "dropout_rate": ratio(wake+sleep-n, wake+sleep), "ties_called_wake": totals["ties"],
        "night_percentile": metrics(totals["wake", "wake"], totals["sleep", "sleep"]),
        "all_sleep": metrics(0, s),
    }


if __name__ == "__main__":
    aggregate = Counter()
    try:
        for hr, labels in pairs():
            score(hr, labels, aggregate)
        print(json.dumps(report(aggregate), indent=2))
    except Exception as error:
        # Do not surface source filenames or row contents in output.
        print("Stopped after", aggregate["nights"], "nights.", type(error).__name__, file=sys.stderr)
        sys.exit(1)
