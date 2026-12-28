"""E2 learning pipeline check. Both SIM1 runs repeat the same generated stimulus.
This tests wiring only and provides no physiological, personal or accuracy evidence.
"""

from statistics import fmean

from replay import ORDER, decode, evaluate


def _features(blob):
    rows = decode(blob).optical
    # Keep the four settled native counts per 100 ms window, as in replay.screen.
    return [fmean(row[2] for row in rows[i+1:i+5]) for i in range(0, len(rows), 5)]


def _classify(training, held_out):
    centers = {label: fmean(x for x, y in zip(training, ORDER) if y == label)
               for label in "AB"}
    predictions = "".join(min(centers, key=lambda label: abs(x - centers[label]))
                          for x in held_out)
    return centers, predictions


def learn(build, first, second):
    """Check two restored combined SIM1 records before fitting on run 1 only."""
    if not evaluate(build, first, second):
        raise ValueError("synthetic response check failed")
    centers, predictions = _classify(_features(first), _features(second))
    if predictions != ORDER:
        raise ValueError("synthetic stimulus predictions differ from fixture")
    return {"centroids": centers, "matches": len(predictions), "windows": len(ORDER)}
