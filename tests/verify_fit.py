"""Decode only the synthetic files created by FITWorkoutCheck with Garmin's optional reference SDK."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from garmin_fit_sdk import Decoder, Profile, Stream

SPORTS = {
    "run": ("running", "generic"), "cycling": ("cycling", "generic"),
    "walk": ("walking", "generic"), "hike": ("hiking", "generic"),
    "strength": ("training", "strength_training"), "swim": ("swimming", "generic"),
    "rowing": ("rowing", "generic"), "yoga": ("training", "yoga"),
}


def verify(path, expected):
    assert Decoder(Stream.from_file(str(path))).check_integrity()
    messages, errors = Decoder(Stream.from_file(str(path))).read()
    assert not errors
    assert set(messages) == {kind + "_mesgs" for kind in ("file_id", "event", "record", "lap", "session", "activity")}
    file_id, = messages["file_id_mesgs"]
    assert file_id["type"] == "activity" and file_id["manufacturer"] == "development" and "serial_number" not in file_id
    session, = messages["session_mesgs"]
    lap, = messages["lap_mesgs"]
    activity, = messages["activity_mesgs"]
    assert activity["num_sessions"] == session["num_laps"] == 1
    assert (session["sport"], session["sub_sport"]) == expected
    assert activity["timestamp"].timestamp() == 1_700_000_008
    for part in (session, lap):
        assert part["total_elapsed_time"] == part["total_timer_time"] == 8
        assert part["start_time"].timestamp() == 1_700_000_000
        assert part["timestamp"] == activity["timestamp"]
        assert "total_distance" not in part and "total_calories" not in part
    start, stop = messages["event_mesgs"]
    assert start["event_type"] == "start" and stop["event_type"] == "stop_all"
    assert start["timestamp"] == session["start_time"] and stop["timestamp"] == session["timestamp"]
    records = messages["record_mesgs"]
    assert all(set(r) == {"timestamp", "heart_rate"} for r in records)
    assert [(r["timestamp"].timestamp() - 1_700_000_000, r["heart_rate"]) for r in records] == [
        (0, 100), (1, 105), (5, 120), (6, 125)]


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run with assertions enabled")
    with TemporaryDirectory() as directory:
        subprocess.run([".build/fit-check", directory], check=True)
        for name, expected in SPORTS.items():
            verify(Path(directory, name + ".fit"), expected)
    print("All eight synthetic activity files matched Garmin FIT profile", Profile["version"])
