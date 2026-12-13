#!/usr/bin/env python3
"""Chooses the iPhones and iPads `make ios-install` installs on.

Usage: pick-ios-device.py LIST.json [SELECTOR]

LIST.json is what `xcrun devicectl list devices --json-output FILE` wrote.

Only real devices count. devicectl also lists the simulators that are
booted, and they are left out: they are never chosen, by default or by
SELECTOR, and never shown in the list of devices to choose from.

With no SELECTOR, every iPhone and iPad that can take an install right now
is chosen, cabled ones first. SELECTOR names devices, separated by commas:
each term is an identifier (the CoreDevice identifier or the hardware UDID)
or a name. Names are compared loosely, because a device's name is awkward
to type: letter case, straight and curly apostrophes and quotes, repeated
spaces and a trailing "(1234)" are ignored, and a part of the name is
enough when only one device has it.

Prints one line per chosen device: identifier, a tab, then the name. That
is all stdout ever carries, so the caller can read it line by line.

Exit status: 0 with at least one device chosen (or none connected and no
SELECTOR: the caller says what to do), 2 when a term matched nothing, more
than one device, or a device that is not reachable. The reason and the
devices to choose from go to stderr.
"""
import json
import re
import sys
import unicodedata

QUOTES = str.maketrans({
    "‘": "'", "’": "'", "ʼ": "'", "′": "'", "`": "'",
    "“": '"', "”": '"',
})


def fold(text: str) -> str:
    """A name as it is compared: quotes straightened, case and spacing ignored."""
    text = unicodedata.normalize("NFKC", text).translate(QUOTES)
    return " ".join(text.casefold().split())


def without_suffix(text: str) -> str:
    """Drops a trailing "(1234)", which some tools add to a device's name."""
    return re.sub(r"\s*\([^()]*\)\s*$", "", text).strip()


class Device:
    def __init__(self, raw: dict):
        hardware = raw.get("hardwareProperties") or {}
        connection = raw.get("connectionProperties") or {}
        properties = raw.get("deviceProperties") or {}
        self.identifier = str(raw.get("identifier") or "")
        self.udid = str(hardware.get("udid") or "")
        self.name = str(properties.get("name") or "")
        self.model = str(hardware.get("marketingName") or hardware.get("deviceType") or "")
        self.platform = str(hardware.get("platform") or "")
        self.kind = str(hardware.get("deviceType") or "")
        self.wired = connection.get("transportType") == "wired"
        # A device that is paired but not reachable cannot take an install.
        self.reachable = connection.get("tunnelState") != "unavailable"
        # A booted simulator is listed like a device, with the platform and
        # type of the iPhone or iPad it imitates. devicectl says which it is
        # in "reality"; older ones that lack it still mark a simulator by
        # its visibility class and by a transport on this same machine.
        self.physical = (
            str(hardware.get("reality") or "physical") == "physical"
            and raw.get("visibilityClass") != "simulators"
            and connection.get("transportType") != "sameMachine"
        )

    @property
    def is_phone_or_pad(self) -> bool:
        if not self.identifier or not self.physical:
            return False
        if self.platform in ("iOS", "iPadOS"):
            return True
        return self.kind in ("iPhone", "iPad")

    def describe(self) -> str:
        state = "" if self.reachable else "  (not reachable: unlock it, or connect the cable)"
        model = f"  {self.model}" if self.model else ""
        return f"  {self.identifier}  {self.name}{model}{state}"


def load(path: str) -> list:
    try:
        with open(path, encoding="utf-8") as handle:
            raw = json.load(handle).get("result", {}).get("devices", [])
    except (OSError, ValueError, AttributeError):
        return []
    devices = [Device(item) for item in raw if isinstance(item, dict)]
    devices = [device for device in devices if device.is_phone_or_pad]
    # A cabled device before one seen over the network; then by name, so the
    # order is the same from one run to the next.
    return sorted(devices, key=lambda d: (0 if d.wired else 1, fold(d.name), d.identifier))


def match(term: str, devices: list) -> list:
    """The devices one term names. Exact matches win over partial ones."""
    wanted = fold(term)
    if not wanted:
        return []
    by_id = [d for d in devices if wanted in (d.identifier.casefold(), d.udid.casefold())]
    if by_id:
        return by_id
    exact = [d for d in devices if fold(d.name) == wanted]
    if exact:
        return exact
    bare = fold(without_suffix(term))
    loose = [d for d in devices if bare and fold(without_suffix(d.name)) == bare]
    if loose:
        return loose
    return [d for d in devices if bare and bare in fold(d.name)]


def choose(devices: list, selector: str):
    """Returns (chosen, problems). Problems are messages for stderr."""
    terms = [term.strip() for term in selector.split(",") if term.strip()]
    if not terms:
        return [d for d in devices if d.reachable], []
    chosen, problems = [], []
    for term in terms:
        found = match(term, devices)
        if not found:
            problems.append(f'no iPhone or iPad matches "{term}"')
        elif len(found) > 1:
            names = ", ".join(d.name or d.identifier for d in found)
            problems.append(f'"{term}" matches more than one device ({names}): use an identifier')
        elif not found[0].reachable:
            problems.append(f'"{found[0].name}" is not reachable: unlock it, or connect the cable')
        elif found[0] not in chosen:
            chosen.append(found[0])
    return chosen, problems


def main(argv: list) -> int:
    if len(argv) < 2:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    devices = load(argv[1])
    selector = argv[2] if len(argv) > 2 else ""
    chosen, problems = choose(devices, selector)
    if problems:
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        if devices:
            print("Devices this Mac knows:", file=sys.stderr)
            for device in devices:
                print(device.describe(), file=sys.stderr)
        return 2
    for device in chosen:
        # A tab or newline in a name would break the caller's line reading.
        name = " ".join(device.name.split()) or device.identifier
        print(f"{device.identifier}\t{name}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
