"""Bind this private build to one advertised MG name. No Bluetooth or account access."""
from getpass import getpass
from hashlib import sha256
from pathlib import Path
import os
import re


def main():
    code = re.sub("[^A-Z0-9]", "", getpass("Enter MG code (hidden): ").upper()).removeprefix("WHOOP")
    if not re.fullmatch("MG[A-Z0-9]+", code):
        raise SystemExit("Enter the complete code from the MG label.")
    path = Path(__file__).resolve().parents[1] / "private/Owner.xcconfig"
    os.umask(0o077)
    path.parent.mkdir(exist_ok=True)
    if path.exists():
        raise SystemExit("This build already has an owner configuration.")
    with path.open("x") as f:
        f.write("MG_NAME_DIGEST = " + sha256(code.encode("ascii")).hexdigest() + "\n")
    print("Local MG filter configured.")


if __name__ == "__main__":
    main()
