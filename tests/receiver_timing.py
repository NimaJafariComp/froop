"""Compile the iOS receiver callbacks on macOS with an inert radio and disposable storage."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def replace_once(source, old, new):
    if source.count(old) != 1:
        raise ValueError("Review the isolation of the receiver timing test")
    return source.replace(old, new)


with TemporaryDirectory() as directory:
    tmp = Path(directory)
    session = Path("Pulse/LiveSession.swift").read_text()
    session = replace_once(session, 'Bundle.main.object(forInfoDictionaryKey: "MGNameDigest") as? String',
                           'digest("MG-TEST")')
    session = replace_once(session, "URL.applicationSupportDirectory", "URL(filePath: CommandLine.arguments[1])")
    (tmp / "Session.swift").write_text(session)
    receiver = ""
    for name in ("Receiver", "SensorLink"):
        source = replace_once(Path(f"Pulse/{name}.swift").read_text(), "import CoreBluetooth", "import Foundation")
        if name == "SensorLink":
            source = source.replace(".now", "SensorClock.now")
            source = replace_once(source, "trial?.released()", "trial?.released(at: SensorClock.now)")
        else:
            source = replace_once(source, "let received = ContinuousClock.now", "let received = SensorClock.now")
        receiver += replace_once(source, "import UIKit", "").replace("@preconcurrency ", "") + "\n"
    if "import CoreBluetooth" in receiver or "import UIKit" in receiver:
        raise ValueError("Unexpected platform dependency in the timing test")
    # Place the exercise in the same file for private callback state. No test switches in the app.
    (tmp / "Timing.swift").write_text(receiver + "\n" + Path("tests/ReceiverTimingCheck.swift").read_text())
    for flags, store in [([], "hold"), (["-D", "PULSE_SENSOR_WINDOW"], "window")]:
        program = tmp / f"{store}-check"
        subprocess.run([*sys.argv[1:], *flags, tmp / "Session.swift", tmp / "Timing.swift", "-o", program], check=True)
        subprocess.run([program, tmp / store], check=True, timeout=15)
    subprocess.run([tmp / "hold-check", tmp / "window", "--archive-readback"], check=True, timeout=15)
    for build, mode in [("window", "--interrupt"), ("hold", "--partial-readback"),
                        ("window", "--retry"), ("hold", "--archive-readback")]:
        subprocess.run([tmp / f"{build}-check", tmp / "restart", mode], check=True, timeout=15)
