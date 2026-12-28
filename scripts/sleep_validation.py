"""T14/T30. Score independent synthetic sleep/wake labels, never raw signals.

Miller et al. (2020), https://pubmed.ncbi.nlm.nih.gov/32713257/, used paired
30-second epochs and separate sleep and wake evaluation. Our fixture conventions
below are explicit choices. This module has no sensor, file or network input.

One known opportunity [lights_out, lights_on) on an aligned integer seconds
clock. Reference rows are (start, label). Candidate rows are (start, label,
evidence). Labels are "S", "W" or None for an abstention. Evidence flags
assert synthetic MG signal availability only. They cannot verify a real source,
establish independence of labels, or qualify an estimator.
"""

EPOCH = 30


def _usable(evidence):
    return (type(evidence) is dict and evidence.get("source") == "synthetic_mg"
            and all(evidence.get(key) is True for key in ("aligned", "motion", "pulse", "worn")))


def _grid(rows, start, stop, candidate):
    slots = [None] * ((stop - start) // EPOCH)
    previous = start - 1
    abstained = 0
    for row in rows:
        if not isinstance(row, (tuple, list)) or len(row) != (3 if candidate else 2):
            raise ValueError("Expected a labeled epoch")
        stamp, label = row[:2]
        if (type(stamp) is not int or not previous < stamp < stop
                or (stamp - start) % EPOCH or label not in ("W", "S", None)):
            raise ValueError("Invalid, overlapping or unaligned epoch")
        previous = stamp
        if label is None or (candidate and not _usable(row[2])):
            abstained += 1
        else:
            slots[(stamp - start) // EPOCH] = label
    return slots, abstained


def _night(slots, start):
    # Window runs from first sleep through last sleep. WASO excludes terminal wake.
    asleep = [i for i, label in enumerate(slots) if label == "S"]
    if not asleep:
        return dict(onset_s=None, end_s=None, window_s=None, latency_s=None, waso_s=None, total_sleep_s=0)
    latency = asleep[0] * EPOCH
    window = (asleep[-1] + 1 - asleep[0]) * EPOCH
    total = len(asleep) * EPOCH
    return dict(onset_s=start + latency, end_s=start + latency + window, window_s=window,
                latency_s=latency, waso_s=window - total, total_sleep_s=total)


def evaluate(lights_out, lights_on, *, candidate, reference):
    """No night comparisons with any missing or withheld epoch. No imputation.

    Sensitivity uses only paired labels. Yield includes candidate dropouts in
    the reference denominator, exposing selective abstention during quiet wake.
    """
    if (type(lights_out) is not int or type(lights_on) is not int
            or not 0 < lights_on - lights_out <= 86400 or (lights_on - lights_out) % EPOCH):
        raise ValueError("Expected a positive whole-epoch window of at most 24 hours")
    predicted, abstained = _grid(candidate, lights_out, lights_on, True)
    truth, _ = _grid(reference, lights_out, lights_on, False)
    expected = len(truth)
    pairs = [(p, t) for p, t in zip(predicted, truth) if p is not None and t is not None]
    report = dict(expected=expected, paired=len(pairs), paired_dropout=1 - len(pairs) / expected,
                  candidate_missing=predicted.count(None) - abstained, candidate_abstained=abstained,
                  reference_missing=truth.count(None), night=None)
    for state, name in [("W", "wake"), ("S", "sleep")]:
        count = truth.count(state)
        scored = sum(t == state for _, t in pairs)
        correct = sum(p == t == state for p, t in pairs)
        report[name] = dict(reference=count, paired=scored, correct=correct,
                            sensitivity=correct / scored if scored else None,
                            yield_fraction=correct / count if count else None)
    if len(pairs) == expected:
        estimate = _night(predicted, lights_out)
        target = _night(truth, lights_out)
        error = {key: value - target[key] if value is not None and target[key] is not None else None
                 for key, value in estimate.items()}
        report["night"] = dict(candidate=estimate, reference=target, signed_error=error)
    return report
