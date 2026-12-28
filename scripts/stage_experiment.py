"""R297. Offline 4-class wrist HR baseline. No personal data or runtime dependencies.
Public input, license and citations in sleep_benchmark.py. Use scikit-learn 1.10.0.
Evaluate participant-held-out folds before fitting final Swift coefficients.
A separate experiment from C-R002 binary sleep detection.
"""
from bisect import bisect_right
from hashlib import sha256
from statistics import median, pstdev
from math import exp

import numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import accuracy_score, balanced_accuracy_score, confusion_matrix, cohen_kappa_score
from sklearn.preprocessing import StandardScaler

from sleep_benchmark import ROOT, pairs, rows

STAGE = {0: 0, 1: 1, 2: 1, 3: 2, 5: 3}  # awake, light, deep, REM


def features(rates):
    valid = [b for b in rates if b is not None]
    if len(valid) < 240 or pstdev(valid) < 1:
        return
    center = median(valid)
    # Compare local cardiac arousal (OpenStrap) and relative flatness (NOOP).
    flatness = [pstdev([v for v in rates[max(0,i-11):i+12] if v is not None] or [0]) for i in range(len(rates))]
    reference = max(1, median(flatness))
    for i, bpm in enumerate(rates):
        if bpm is None:
            continue
        local = median(v for v in rates[max(0,i-90):i+91] if v is not None)
        vector = [bpm - center, min(i / 120, 8), exp(-i / 60), bpm - local,
                  min(5, flatness[i] / reference), abs(bpm - local)]
        for radius in (5, 20):
            window = rates[max(i - radius, 0):i + radius + 1]
            values = [x for x in window if x is not None]
            if len(values) * 5 < len(window) * 4:
                break
            mean = sum(values) / len(values)
            vector.extend([mean - center, pstdev(values), max(values) - mean, mean - min(values)])
        else:
            yield i, vector


def night(hr, psg):
    times, labels = zip(*rows(psg))
    if any(b - a != 30 for a, b in zip(times, times[1:])):
        raise ValueError("Bad epoch spacing")
    bins = [[] for _ in times]
    for t, bpm in rows(hr):
        i = bisect_right(times, t) - 1
        if i >= 0 and t < times[i] + 30 and 30 <= bpm <= 220:
            bins[i].append(bpm)
    rates = [median(b) if len(b) >= 3 else None for b in bins]
    return [(v, STAGE.get(labels[i], -1), i) for i, v in features(rates)]


def fit(x, y, positions):
    counts = np.ones((4, 4))
    for i in np.flatnonzero(np.diff(positions) == 1):
        counts[y[i], y[i+1]] += 1
    transitions = counts / counts.sum(axis=1, keepdims=True)
    transform = StandardScaler().fit(x)
    model = LogisticRegression(alpha=1, class_weight="balanced", max_iter=1000, tol=1e-8)
    model.fit(transform.transform(x), y)
    weights = model.coef_ / transform.scale_
    return weights, model.intercept_ - weights @ transform.mean_, transitions


def classify(x, positions, weights, bias, transitions):
    # Temper overlapping context, normalize in each direction and reset on missing inputs.
    logits = x @ weights.T + bias
    emissions = np.exp((logits - logits.max(axis=1, keepdims=True)) / 4)
    p = emissions.copy()
    for i in range(1, len(x)):
        if positions[i] == positions[i-1] + 1:
            p[i] *= p[i-1] @ transitions
        p[i] /= p[i].sum()
    future = np.ones(4)
    for i in reversed(range(len(x))):
        if i + 1 == len(x) or positions[i+1] != positions[i] + 1:
            future = np.ones(4)
        p[i] *= future
        p[i] /= p[i].sum()
        future = transitions @ (emissions[i] * future)
        future /= future.sum()
    top = np.sort(p, axis=1)
    return p.argmax(axis=1), top[:, -1] - top[:, -2] >= 0.40


def main():
    keys = sorted(p.stem.split('_')[0] for p in (ROOT / 'labels').glob('*_labeled_sleep.txt'))
    if len(keys) != 31:
        raise ValueError("Expected exactly the public cohort")
    order = sorted(keys, key=lambda k: sha256(('C-R002' + k).encode()).digest())
    samples = [(v, s, order.index(k) % 5, 100000 * order.index(k) + i) for k, data in zip(keys, pairs(), strict=True)
               for v, s, i in night(*data)]
    x, y, groups, positions = map(np.asarray, zip(*samples))
    predictions, keep = np.zeros_like(y), np.zeros(len(y), dtype=bool)
    for fold in range(5):
        test = groups == fold
        train = ~test & (y >= 0)
        predictions[test], keep[test] = classify(x[test], positions[test], *fit(x[train], y[train], positions[train]))
    for selected in [np.ones_like(keep), keep]:
        selected = selected & (y >= 0)
        truth, estimate = y[selected], predictions[selected]
        print(len(truth), 'accuracy, balanced accuracy, kappa, majority accuracy',
              accuracy_score(truth, estimate), balanced_accuracy_score(truth, estimate),
              cohen_kappa_score(truth, estimate), (truth == 1).mean())
        print(confusion_matrix(truth, estimate))
    train = y >= 0
    weights, bias, transitions = fit(x[train], y[train], positions[train])
    for row in [*np.column_stack([bias, weights]), *transitions]:
        print('[' + ', '.join(f'{value:.12g}' for value in row) + '],')
    # Deterministic synthetic cross-language check for the withheld and estimated epochs.
    demo = [58 + (i // 30) % 5 * 2 + (i * 7) % 5 for i in range(300)]
    predictions, keep = classify(np.asarray([v for _, v in features(demo)]), np.arange(len(demo)), weights, bias, transitions)
    print('Synthetic', np.bincount(predictions[keep], minlength=4), (~keep).sum())


if __name__ == '__main__':
    main()
