"""Check off-body optical response only, using two independently initialized runs.

JSON keys: direction (+1 or -1), noise_floor (native units), runs (two objects).
Each run has real and sham arrays of ten [A, B] pairs. Each window is a
nonempty array of settled samples already screened for gaps and clipping.
"""

import argparse
import json
import math
from statistics import median


def _number(value):
    try:
        if type(value) in (int, float) and math.isfinite(value):
            return value
    except OverflowError:
        pass
    raise ValueError("expected a finite number")


def _window(values):
    if not isinstance(values, list) or not values:
        raise ValueError("expected a nonempty sample array")
    return _number(median(_number(value) for value in values))


def _shifts(pairs):
    if not isinstance(pairs, list) or len(pairs) != 10:
        raise ValueError("expected ten pairs per group")
    for pair in pairs:
        if not isinstance(pair, list) or len(pair) != 2:
            raise ValueError("expected two windows per pair")
        yield _number(_window(pair[1]) - _window(pair[0]))


def check_response(data):
    if not isinstance(data, dict):
        raise ValueError("expected an input object")
    direction = _number(data.get("direction"))
    floor = _number(data.get("noise_floor"))
    runs = data.get("runs")
    if direction not in (-1, 1) or floor < 0:
        raise ValueError("expected direction +1 or -1 and a nonnegative noise floor")
    if not isinstance(runs, list) or len(runs) != 2:
        raise ValueError("expected two runs")

    results = []
    for run in runs:
        if not isinstance(run, dict):
            raise ValueError("expected a run object")
        signed = [direction * shift for shift in _shifts(run.get("real"))]
        threshold = max(floor, max(map(abs, _shifts(run.get("sham")))))
        effect = _number(median(signed))
        results.append(sum(shift > 0 for shift in signed) >= 9 and effect > threshold)
    return all(results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path")
    args = parser.parse_args()
    try:
        with open(args.path, encoding="utf-8") as source:
            passed = check_response(json.load(source))
    except (OSError, ValueError, OverflowError) as error:
        parser.error(str(error))
    print("Optical response criterion", "met" if passed else "missed")
    raise SystemExit(0 if passed else 1)
