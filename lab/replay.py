"""Verify SIM1 replay against a frozen synthetic experiment. Never accepts MG data."""

import argparse
from pathlib import Path
from struct import Struct
from typing import NamedTuple
from zlib import crc32

from optical_check import check_response

HEADER = Struct("<4sQQQ9I")
LIGHT = Struct("<QQII")
AXES = Struct("<QH6h")
ORIGIN = 4294960000
# Baseline, five AB/BA blocks, ten sham switches. Each interval is 100 ms.
ORDER = "A" + "ABBA" * 5 + "AA" * 10
SWITCHES = tuple(ORIGIN + i * 100000 for i in range(len(ORDER)))
ANCHORS = ((64911, ORIGIN), (64911 + 409 * 625, ORIGIN + 4090000))


class Recording(NamedTuple):
    source: bytes
    marker: tuple
    channel: int
    tick_hz: int
    profile: int
    faults: tuple
    optical: list
    motion: list


def decode(blob):
    if len(blob) < HEADER.size + 4:
        raise ValueError("truncated header")
    if crc32(blob[:-4]) != int.from_bytes(blob[-4:], "little"):
        raise ValueError("record checksum mismatch")
    magic, build, boot, run, profile, channel, hz, n, m, *faults = HEADER.unpack_from(blob)
    if magic not in (b"SIM1", b"RAW1"):
        raise ValueError("unknown source or format")
    if not profile or (magic == b"SIM1" and (profile not in (1, 2) or (profile == 1 and m))):
        raise ValueError("inconsistent profile")
    if magic == b"SIM1" and channel != 1:
        raise ValueError("unknown channel")
    if not hz or (magic == b"SIM1" and hz != 1000000):
        raise ValueError("unknown event clock")
    end = HEADER.size + n * LIGHT.size
    if end + m * AXES.size + 4 != len(blob):
        raise ValueError("record count mismatch")
    return Recording(magic, (build, boot, run), channel, hz, profile, tuple(faults),
                     list(LIGHT.iter_unpack(blob[HEADER.size:end])),
                     list(AXES.iter_unpack(blob[end:-4])))


def align(ticks, first, last):
    """Map extended IMU ticks to optical microseconds between paired observations."""
    t0, u0 = first
    t1, u1 = last
    if any(type(x) is not int or not 0 <= x < 2**64 for x in (t0, u0, t1, u1)):
        raise ValueError("invalid motion anchors")
    dt, du = t1 - t0, u1 - u0
    if dt <= 0 or du <= 0 or abs(du - 16 * dt) * 1000000 > 100 * 16 * dt:
        raise ValueError("motion clock exceeds synthetic 100 ppm limit")
    result = []
    previous = None
    for t in ticks:
        if type(t) is not int or not t0 <= t <= t1 or (previous is not None and t <= previous):
            raise ValueError("motion timestamp outside anchor interval or out of order")
        result.append(u0 + ((t - t0) * du + dt // 2) // dt)
        previous = t
    return result


def screen(rec, switches=SWITCHES, anchors=ANCHORS):
    if rec.source != b"SIM1":
        raise ValueError("unverified source cannot enter synthetic screening")
    if any(rec.faults):
        raise ValueError(f"recorder faults {rec.faults}")
    expected_motion = len(ORDER) * 10 if rec.profile == 2 else 0
    if len(rec.optical) != len(ORDER) * 5 or len(rec.motion) != expected_motion:
        raise ValueError("incomplete run")
    if (len(switches) != len(ORDER) or any(type(t) is not int for t in switches)
            or (rec.motion and len(anchors) != 2)):
        raise ValueError("missing timing evidence")
    times = align([a[0] for a in rec.motion], *anchors) if rec.motion else []
    for i, (tick, raw, *axes) in enumerate(rec.motion):
        if raw != tick % 65536 or -32768 in axes or (i and tick - rec.motion[i-1][0] != 625):
            raise ValueError(f"motion frame {i} invalid")
        if abs(times[i] - ORIGIN - i * 10000) > 2:
            raise ValueError(f"motion alignment error at {i}")
    windows = [[] for _ in ORDER]
    for i, (sequence, tick, raw, channel) in enumerate(rec.optical):
        if sequence != i:
            raise ValueError(f"sequence error at {i}")
        if channel != 1:
            raise ValueError(f"wrong channel at {i}")
        if not 0 < raw < 0x7ffff:
            raise ValueError(f"clipped or invalid sample at {i}")
        window, j = divmod(i, 5)
        if tick != ORIGIN + 20000 * i or tick != switches[window] + j * 20000:
            raise ValueError(f"optical timing error at {i}")
        if j:  # Discard the first 20 ms from analysis only.
            windows[window].append(raw)
    groups = {"real": [], "sham": []}
    for i in range(1, len(windows), 2):
        pair = windows[i:i+2]
        labels = ORDER[i:i+2]
        groups["sham" if labels == "AA" else "real"].append(
            pair[::-1] if labels == "BA" else pair)
    return groups


def evaluate(build, first, second, profile=2):
    runs = []
    for index, blob in enumerate((first, second), 1):
        rec = decode(blob)
        if any(rec.faults):
            raise ValueError(f"run {index} recorder faults {rec.faults}")
        if not build or rec.marker != (build, 100 + index, index):
            raise ValueError(f"run {index} stale or mismatched marker")
        if rec.profile != profile:
            raise ValueError(f"run {index} unexpected profile")
        windows = screen(rec)
        # Check the full known stimulus separately from the statistical response.
        for i, (_, _, raw, _) in enumerate(rec.optical):
            expected = 100000 + i % 5 + (500 if ORDER[i // 5] == "B" else 0)
            if raw != expected:
                raise ValueError(f"run {index} optical readback mismatch at {i}")
        for i, (tick, _, *axes) in enumerate(rec.motion):
            if tick != 64911 + i * 625 or axes != [-32767, 32767, 4660, -1, 0, -32513]:
                raise ValueError(f"run {index} motion readback mismatch at {i}")
        runs.append(windows)
    return check_response({"direction": 1, "noise_floor": 10, "runs": runs})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build_id", type=Path, help="expected host build_id.h")
    parser.add_argument("first", type=Path)
    parser.add_argument("second", type=Path)
    parser.add_argument("--optical", action="store_true", help="expect optical only")
    args = parser.parse_args()
    try:
        build_id = int(args.build_id.read_text().split()[2][:-3], 16)
        passed = evaluate(build_id, args.first.read_bytes(), args.second.read_bytes(), 1 if args.optical else 2)
    except (IndexError, ValueError, OSError) as error:
        parser.error(str(error))
    print("Synthetic response criterion", "met" if passed else "missed", "(E2 only)")
    raise SystemExit(0 if passed else 1)
