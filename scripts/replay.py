"""EXP-05. One clock and sequence domain per normalized JSONL input."""
import argparse
import json
import sys


def simulate():
    for seq, time_ms, hr in [(0, 0, 70), (3, 3000, 71), (1, 1000, 70),
                             (3, 3000, 71), (4, 500, 72)]:
        yield json.dumps(dict(seq=seq, device_ms=time_ms, bpm=hr)).encode()
    yield b'{"seq":5'
    yield b'{"seq":6,"device_ms":2000,"bpm":-1}'


def unique_fields(pairs):
    row = dict(pairs)
    if len(pairs) != len(row):
        raise ValueError("duplicate key")
    return row


def replay(lines):
    # shortcut: bounded single-session fixtures at 1 Hz, replace with measured cadence before field use.
    samples = {}
    conflicts = set()
    rejected = []
    for line, raw in enumerate(lines, 1):
        try:
            row = json.loads(raw.decode("utf-8"), object_pairs_hook=unique_fields)
            if not isinstance(row, dict) or row.keys() != {"seq", "device_ms", "bpm"}:
                raise ValueError("schema")
            if any(type(v) is not int or not 0 <= v < 2**63 for v in row.values()):
                raise ValueError("invalid unsigned value")
            if not 1 <= row["bpm"] <= 300:
                raise ValueError("outside fixture range")
        except (ValueError, RecursionError):
            rejected.append(line)
            continue
        seq = row["seq"]
        value = (row["device_ms"], row["bpm"])
        if samples.setdefault(seq, value) != value:
            conflicts.add(seq)

    ordered = [(k, *samples[k]) for k in sorted(samples.keys() - conflicts)]
    gaps, breaks = [], []
    for (i, t, _), (j, u, _) in zip(ordered, ordered[1:]):
        if j > i + 1:
            gaps.append((i + 1, j - 1))
        if u - t != (j - i) * 1000:
            breaks.append(j)
    return dict(samples=ordered, conflicts=sorted(conflicts), rejected_lines=rejected,
                gaps=gaps, clock_breaks=breaks)


def count_slots(retrieved, baseline, start, end, uncertainty, cadence):
    """EXP-03 candidate coverage only. Inputs are aligned integer milliseconds."""
    retrieved, baseline = list(retrieved), list(baseline)
    for group in ((start, end, uncertainty, cadence), retrieved, baseline):
        if any(type(t) is not int for t in group):
            raise ValueError("integer milliseconds required")
    if uncertainty < 0 or end - start <= 2 * uncertainty or cadence <= 0:
        raise ValueError("invalid window, uncertainty or cadence")
    fresh = set(retrieved) - set(baseline)
    slots = {(t - start) // cadence for t in fresh if start + uncertainty < t < end - uncertainty}
    return len(slots), (end - start + cadence - 1) // cadence


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", nargs="?", help="private normalized JSONL, default synthetic")
    parser.add_argument("--generate", action="store_true", help="emit synthetic JSONL")
    args = parser.parse_args()
    if args.generate:
        if args.path:
            parser.error("choose either generation or replay")
        for line in simulate():
            sys.stdout.buffer.write(line + b"\n")
    elif args.path:
        with open(args.path, "rb") as stream:
            result = replay(stream)
        # Avoid echoing private samples, timestamps or line contents to a terminal.
        print(json.dumps({k: len(v) for k, v in result.items()}, sort_keys=True))
        sys.exit(int(bool(result["rejected_lines"] or result["conflicts"] or not result["samples"])))
    else:
        print(json.dumps(replay(simulate()), sort_keys=True))
