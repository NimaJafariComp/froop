"""Local short-run archive and independent trace comparison. No device access."""

import argparse
from contextlib import closing
from hashlib import sha256
import json
import os
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
import zlib

from replay import decode

# In-memory bench segments only. Never truncate a larger recording to fit.
LIMIT = 16 * 1024 * 1024
APP_ID = 0x4D474231  # MGB1


def inspect(blob):
    if len(blob) > LIMIT:
        raise ValueError("bench segment too large")
    rec = decode(blob)
    if not all(rec.marker):
        raise ValueError("missing marker")
    return rec


def load(path, digest):
    """Reopen independently, including after commit. Verify the entire original."""
    with closing(sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)) as db:
        if db.execute("PRAGMA application_id").fetchone()[0] != APP_ID:
            raise ValueError("unrelated database")
        row = db.execute("SELECT identity, payload FROM captures WHERE digest=?", (digest,)).fetchone()
    if row is None:
        raise ValueError("unknown recording")
    if not isinstance(row[1], bytes):
        raise ValueError("damaged stored recording")
    inflater = zlib.decompressobj()
    try:
        blob = inflater.decompress(row[1], LIMIT + 1)
    except zlib.error as exc:
        raise ValueError("damaged stored recording") from exc
    if (not inflater.eof or inflater.unused_data or len(blob) > LIMIT or
            sha256(blob).hexdigest() != digest or row[0] != blob[:28]):
        raise ValueError("damaged stored recording")
    inspect(blob)
    return blob


def save(path, blob):
    rec = inspect(blob)
    identity = blob[:28]  # Source plus full unsigned build, boot and run IDs.
    digest = sha256(blob).hexdigest()
    payload = zlib.compress(blob)
    try:
        os.close(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
    except FileExistsError:
        if path.is_symlink() or not path.is_file() or path.stat().st_mode & 0o077:
            raise ValueError("expected a private bench database")
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("PRAGMA synchronous = FULL")
        db.execute("BEGIN IMMEDIATE")
        app_id = db.execute("PRAGMA application_id").fetchone()[0]
        if app_id != APP_ID:
            if app_id or path.stat().st_size:
                raise ValueError("unrelated database")
            db.execute(f"PRAGMA application_id = {APP_ID}")
            db.execute("CREATE TABLE captures(digest TEXT PRIMARY KEY, identity BLOB NOT NULL,"
                       "payload BLOB NOT NULL)")
            db.execute("CREATE INDEX by_run ON captures(identity)")
        added = db.execute("INSERT INTO captures VALUES(?,?,?) ON CONFLICT(digest) DO NOTHING",
                           (digest, identity, payload)).rowcount
        conflict = db.execute("SELECT 1 FROM captures WHERE identity=? AND digest<>? LIMIT 1",
                              (identity, digest)).fetchone()
    if load(path, digest) != blob:
        raise ValueError("readback mismatch")
    state = "conflict" if conflict else ("stored" if added else "duplicate")
    return dict(state=state, digest=digest, source=rec.source.decode(), faults=rec.faults,
                optical=len(rec.optical), motion=len(rec.motion), stored_bytes=len(payload))


def restore(path, digest, destination):
    blob = load(path, digest)
    with TemporaryDirectory(dir=destination.parent) as tmp:
        staged = Path(tmp) / "record"
        with os.fdopen(os.open(staged, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as out:
            out.write(blob)
            out.flush()
            os.fsync(out.fileno())
        if staged.read_bytes() != blob:
            raise ValueError("restored file mismatch")
        os.link(staged, destination)  # Publish only a complete copy, never replace.


def compare(blob, trace):
    """Compare supplied native rows and independently mapped optical event ticks."""
    rec = inspect(blob)
    if any(rec.faults) or not rec.optical:
        raise ValueError("faulted or empty run")
    meta = dict(source=rec.source.decode(), marker=list(rec.marker), profile=rec.profile,
                channel=rec.channel, tick_hz=rec.tick_hz)
    if not isinstance(trace, dict) or set(trace) != set(meta) | {
            "optical", "motion", "events", "period_ticks", "tolerance_ticks"}:
        raise ValueError("invalid trace fields")
    for key, value in meta.items():
        if type(trace[key]) is not type(value) or trace[key] != value:
            raise ValueError(f"mismatched {key}")
    if any(type(v) is not int for v in trace["marker"]):
        raise ValueError("invalid marker")
    for name, rows in (("optical", rec.optical), ("motion", rec.motion)):
        reference = trace[name]
        if not isinstance(reference, list) or len(reference) != len(rows):
            raise ValueError(f"{name} count mismatch")
        for i, (row, ref) in enumerate(zip(rows, reference)):
            if (not isinstance(ref, list) or any(type(v) is not int for v in ref)
                    or tuple(ref) != row):
                raise ValueError(f"{name} readback mismatch at {i}")
    for i, (tick, native, *axes) in enumerate(rec.motion):
        if (native != tick % 65536 or -32768 in axes or
                (i and not 0 < tick - rec.motion[i-1][0] < 32768)):
            raise ValueError(f"invalid motion at {i}")
    period, tolerance, events = trace["period_ticks"], trace["tolerance_ticks"], trace["events"]
    if (type(period) is not int or type(tolerance) is not int
            or not 0 <= 2 * tolerance < period < 2**64
            or not isinstance(events, list) or len(events) != len(rec.optical)):
        raise ValueError("invalid event timing or count")
    worst = 0
    for i, (sequence, tick, _, channel) in enumerate(rec.optical):
        event = events[i]
        if type(event) is not int or not 0 <= event < 2**64 or abs(tick - event) > tolerance:
            raise ValueError(f"event mismatch at {i}")
        if sequence != rec.optical[0][0] + i or channel != rec.channel:
            raise ValueError(f"invalid sequence or channel at {i}")
        if i and (abs(tick - rec.optical[i-1][1] - period) > tolerance or
                  abs(event - events[i-1] - period) > tolerance):
            raise ValueError(f"event cadence mismatch at {i}")
        worst = max(worst, abs(tick - event))
    return dict(source=meta["source"], optical=len(events), motion=len(rec.motion),
                max_error_ticks=worst, result="supplied traces agree only")


def unique_keys(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate trace field")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="op", required=True)
    store = sub.add_parser("store")
    store.add_argument("database", type=Path)
    store.add_argument("capture", type=Path)
    export = sub.add_parser("restore")
    export.add_argument("database", type=Path)
    export.add_argument("digest")
    export.add_argument("destination", type=Path)
    check = sub.add_parser("compare")
    check.add_argument("capture", type=Path)
    check.add_argument("trace", type=Path)
    args = parser.parse_args()
    try:
        if args.op == "restore":
            restore(args.database, args.digest, args.destination)
            print("Exact local copy restored")
            return 0
        with args.capture.open("rb") as source:
            blob = source.read(LIMIT + 1)
        if args.op == "store":
            result = save(args.database, blob)
            print(json.dumps(result))
            return int(result["state"] == "conflict" or any(result["faults"]))
        with args.trace.open(encoding="utf-8") as source:
            print(json.dumps(compare(blob, json.load(source, object_pairs_hook=unique_keys))))
        return 0
    except (ValueError, OSError, sqlite3.Error) as error:
        parser.error(str(error))


if __name__ == "__main__":
    raise SystemExit(main())
