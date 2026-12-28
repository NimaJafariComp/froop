"""EXP-04 offline timing comparisons. No acquisition or unit choice.

evaluate uses synthetic, exactly aligned intervals. compare_endpoints requires
independently timed events. HRS receipts alone cannot supply these annotations.
Each run evaluates one trial and one condition.

See docs/research/science.md (S02/S25 matched windows, S03 RMSSD and S06
coverage) and docs/experiments/protocol.md (T03 nominal scale, C12 alternate).
Errors in ms are candidate minus ECG. No threshold here qualifies a device.
"""
from dataclasses import dataclass
from math import sqrt
from typing import Optional


WINDOW_MS = 300_000
QUALITY = ("clean_nn", "artifact", "off_body", "unknown", "corrected", "interrupted")


@dataclass(frozen=True)
class Interval:
    """One independently labeled beat interval on the shared synthetic clock.

    Trial and zero-based index identify the same pair of endpoints on each
    side. Omit a lost row without renumbering. Only clean_nn affirms contact,
    normal endpoints, no edits, no interruption and no artifact. ECG duration
    comes from its endpoints. Only the pulse candidate carries raw ticks.
    """
    source: str
    trial: int
    index: int
    start_ms: int
    end_ms: int
    quality: str
    ticks: Optional[int] = None


def _index(rows, source, expected):
    indexed = {}
    previous = -1
    for row in rows:
        if (not isinstance(row, Interval) or row.source != source
                or any(type(n) is not int for n in (row.trial, row.index, row.start_ms, row.end_ms))
                or row.trial < 0 or not previous < row.index < expected
                or not 0 <= row.start_ms < row.end_ms <= WINDOW_MS
                or row.quality not in QUALITY):
            raise ValueError("Expected ordered synthetic intervals with explicit quality and timing")
        if source == "synthetic_mg":
            if type(row.ticks) is not int or not 1 <= row.ticks <= 65535:
                raise ValueError("Expected positive uint16 ticks")
        elif row.ticks is not None:
            raise ValueError("ECG reference cannot contain pulse ticks")
        indexed[row.index] = row
        previous = row.index
    return indexed


def _rmssd(values):
    return sqrt(sum((b - a) ** 2 for a, b in zip(values, values[1:])) / (len(values) - 1))


def _compare(pairs, divisor, complete):
    metrics = dict(bias_ms=None, mae_ms=None, max_segment_clock_error_ms=None,
                   successive_difference_mae_ms=None, window=None)
    if not pairs:
        return metrics
    pulse = [ticks * 1000 / divisor for _, ticks, _ in pairs]
    ecg = [duration for _, _, duration in pairs]
    errors = [p - e for p, e in zip(pulse, ecg)]
    drift = peak = adjacent = change_error = 0
    for i, error in enumerate(errors):
        if i and pairs[i][0] != pairs[i - 1][0] + 1:
            drift = 0
        elif i:
            # Difference of errors equals the error in the successive difference.
            change_error += abs(error - errors[i - 1])
            adjacent += 1
        drift += error
        peak = max(peak, abs(drift))
    metrics.update(bias_ms=sum(errors) / len(errors), mae_ms=sum(map(abs, errors)) / len(errors),
                   max_segment_clock_error_ms=peak,
                   successive_difference_mae_ms=change_error / adjacent if adjacent else None)
    if complete:
        estimate, target = _rmssd(pulse), _rmssd(ecg)
        metrics["window"] = dict(rmssd_ms=estimate, ecg_rmssd_ms=target,
                                 rmssd_error_ms=estimate - target, elapsed_error_ms=drift)
    return metrics


def evaluate(*, condition, timing, expected, candidate, reference):
    """Compare both mappings. Supply the full planned interval count before any losses.

    Coverage is clean paired ECG time divided by five minutes. Rejected fraction
    counts unusable or missing interval identities once, even if lost on both sides.
    Withhold whole-window RMSSD and elapsed error after any exclusion.
    """
    if (condition not in ("rest", "movement") or timing != "synthetic_aligned_ms"
            or type(expected) is not int or not 2 <= expected <= WINDOW_MS):
        raise ValueError("Expected a known condition, aligned clock and planned interval count")
    pulse = _index(candidate, "synthetic_mg", expected)
    ecg = _index(reference, "synthetic_ecg", expected)
    pairs = []
    trial = None
    end = holes = adjacent = 0
    for index in range(expected):
        p, e = pulse.get(index), ecg.get(index)
        row = p or e
        if row is None:
            holes += 1
            continue
        if trial is None:
            trial = row.trial
        if row.trial != trial or (p and e and (p.trial, p.start_ms, p.end_ms)
                                  != (e.trial, e.start_ms, e.end_ms)):
            raise ValueError("Mismatched synthetic trial or beat boundaries")
        # Each omitted identity must occupy at least one integer millisecond.
        gap = row.start_ms - end
        if gap < holes or (not holes and gap):
            raise ValueError("Clock reset, overlap or unmarked interruption")
        end, holes = row.end_ms, 0
        if p and e and p.quality == e.quality == "clean_nn":
            if pairs and pairs[-1][0] == index - 1:
                adjacent += 1
            pairs.append((index, p.ticks, e.end_ms - e.start_ms))
    if WINDOW_MS - end < holes or (not holes and end != WINDOW_MS):
        raise ValueError("Interval identities inconsistent with the five-minute window")

    return dict(condition=condition, expected=expected, paired=len(pairs), adjacent_pairs=adjacent,
                candidate_missing=expected - len(pulse), reference_missing=expected - len(ecg),
                candidate_excluded=sum(r.quality != "clean_nn" for r in pulse.values()),
                reference_excluded=sum(r.quality != "clean_nn" for r in ecg.values()),
                coverage=sum(ms for _, _, ms in pairs) / WINDOW_MS,
                rejected_fraction=(expected - len(pairs)) / expected,
                scales={d: _compare(pairs, d, len(pairs) == expected) for d in (1000, 1024)})


@dataclass(frozen=True)
class Endpoint:
    """Source-timed beat. Index is native to each stream, never a packet number.

    A candidate word describes the interval ending here. None means unavailable.
    Mark first beats and all continuity breaks. Never infer time by summing words.
    """
    source: str
    trial: int
    index: int
    time_us: int
    quality: str
    starts_segment: bool
    ticks: Optional[int] = None


def compare_endpoints(*, condition, timing, offset_us, uncertainty_us, candidate, reference):
    """Match one five-minute trial without choosing an alignment from the results.

    Add the separately calibrated offset to MG timestamps. The uncertainty bound
    must cover clock drift and residual pulse delay for the entire trial. The
    150 ms ceiling (S39) is for detection only. No RMSSD or qualification here.
    Compare spacing on the two native clocks separately from the tick words,
    using the same clean adjacent pairs for both comparisons.
    Counts describe observed events, not proof of which sensor missed a beat.
    """
    if (condition not in ("rest", "movement") or timing != "independent_endpoints_us"
            or type(offset_us) is not int or abs(offset_us) > 1_000_000
            or type(uncertainty_us) is not int or not 0 <= uncertainty_us <= 150_000):
        raise ValueError("Independent bounded clock calibration required")
    trial = None
    for rows, source, shift in ((candidate, "mg_endpoint", offset_us), (reference, "ecg_peak", 0)):
        if not isinstance(rows, (tuple, list)) or len(rows) > 4096:
            raise ValueError("Expected a bounded endpoint sequence")
        last = None
        for row in rows:
            if (not isinstance(row, Endpoint) or row.source != source
                    or type(row.trial) is not int or row.trial < 0 or trial not in (None, row.trial)
                    or type(row.index) is not int or row.index < 0 or type(row.time_us) is not int
                    or not 0 <= row.time_us + shift < WINDOW_MS * 1000
                    or type(row.starts_segment) is not bool or row.quality not in QUALITY
                    or (last is None and not row.starts_segment)
                    or (last and (row.time_us <= last.time_us or row.index <= last.index))
                    or (row.ticks is not None and (source == "ecg_peak" or type(row.ticks) is not int
                                                  or not 1 <= row.ticks <= 65535))):
                raise ValueError("Invalid endpoint, trial or sequence")
            last, trial = row, row.trial

    i = j = matched = adjacent = 0
    spacing_error_us = 0
    prior = None
    pairs = []
    while i < len(candidate) and j < len(reference):
        p, e = candidate[i], reference[j]
        delta = p.time_us + offset_us - e.time_us
        if delta < -uncertainty_us:
            i += 1
            continue
        if delta > uncertainty_us:
            j += 1
            continue
        # Neither endpoint may have a second possible match, even across a break.
        if ((i + 1 < len(candidate) and candidate[i+1].time_us + offset_us <= e.time_us + uncertainty_us)
                or (j + 1 < len(reference) and reference[j+1].time_us <= p.time_us + offset_us + uncertainty_us)):
            raise ValueError("Ambiguous beat matching")
        matched += 1
        if (prior == (i-1, j-1) and p.ticks is not None and not p.starts_segment and not e.starts_segment
                and candidate[i-1].index + 1 == p.index and reference[j-1].index + 1 == e.index
                and candidate[i-1].quality == p.quality == reference[j-1].quality == e.quality == "clean_nn"):
            ecg_us = e.time_us - reference[j-1].time_us
            spacing_error_us += abs((p.time_us - candidate[i-1].time_us) - ecg_us)
            if pairs and pairs[-1][0] == j - 1:
                adjacent += 1
            pairs.append((j, p.ticks, ecg_us / 1000))
        prior = i, j
        i += 1
        j += 1
    return dict(condition=condition, matched=matched, candidate_only=len(candidate) - matched,
                reference_only=len(reference) - matched, paired=len(pairs), adjacent_pairs=adjacent,
                endpoint_spacing_mae_ms=spacing_error_us / (1000 * len(pairs)) if pairs else None,
                paired_500=sum(ticks == 500 for _, ticks, _ in pairs),
                scales={d: _compare(pairs, d, False) for d in (1000, 1024)})
