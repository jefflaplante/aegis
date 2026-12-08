#!/usr/bin/env python3
"""Prints the identifier of the first connected iPhone or iPad.

Reads the file `xcrun devicectl list devices --json-output FILE` wrote.
Prints nothing when there is none, so the caller can say what to do.
"""
import json
import sys


def main() -> int:
    try:
        with open(sys.argv[1], encoding="utf-8") as handle:
            devices = json.load(handle).get("result", {}).get("devices", [])
    except (IndexError, OSError, ValueError):
        return 0

    def usable(device: dict) -> bool:
        hardware = device.get("hardwareProperties", {})
        connection = device.get("connectionProperties", {})
        if hardware.get("platform") != "iOS":
            return False
        # A phone that is paired but not reachable right now cannot take an install.
        return connection.get("tunnelState") != "unavailable"

    # A cabled device before one seen over the network.
    def order(device: dict) -> int:
        transport = device.get("connectionProperties", {}).get("transportType", "")
        return 0 if transport == "wired" else 1

    for device in sorted(filter(usable, devices), key=order):
        identifier = device.get("identifier")
        if identifier:
            print(identifier)
            return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
