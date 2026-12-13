#!/bin/bash
# Checks scripts/pick-ios-device.py against a made-up device list. Needs
# only python3, so it runs anywhere (CI included); no device is touched.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pick() { /usr/bin/env python3 scripts/pick-ios-device.py "$@"; }
fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "$tmp/list.json" <<'JSON'
{"result": {"devices": [
  {"identifier": "AAAAAAAA-0000-0000-0000-000000000001",
   "deviceProperties": {"name": "Sam’s iPad"},
   "hardwareProperties": {"platform": "iOS", "deviceType": "iPad", "udid": "00008000-00000000000000A1", "marketingName": "iPad Air"},
   "connectionProperties": {"tunnelState": "disconnected", "transportType": "localNetwork"}},
  {"identifier": "AAAAAAAA-0000-0000-0000-000000000002",
   "deviceProperties": {"name": "Sam’s iPhone"},
   "hardwareProperties": {"platform": "iOS", "deviceType": "iPhone", "udid": "00008000-00000000000000B2", "marketingName": "iPhone 16"},
   "connectionProperties": {"tunnelState": "connected", "transportType": "wired"}},
  {"identifier": "AAAAAAAA-0000-0000-0000-000000000003",
   "deviceProperties": {"name": "Old iPhone"},
   "hardwareProperties": {"platform": "iOS", "deviceType": "iPhone", "udid": "00008000-00000000000000C3"},
   "connectionProperties": {"tunnelState": "unavailable"}},
  {"identifier": "AAAAAAAA-0000-0000-0000-000000000004",
   "deviceProperties": {"name": "Sam’s Apple Watch"},
   "hardwareProperties": {"platform": "watchOS", "deviceType": "appleWatch"},
   "connectionProperties": {"tunnelState": "connected"}},
  {"identifier": "BBBBBBBB-0000-0000-0000-000000000005", "visibilityClass": "simulators",
   "deviceProperties": {"name": "iPhone 16 Pro"},
   "hardwareProperties": {"platform": "iOS", "deviceType": "iPhone", "reality": "simulated", "udid": "BBBBBBBB-0000-0000-0000-000000000005", "marketingName": "iPhone 16 Pro"},
   "connectionProperties": {"tunnelState": "connected", "transportType": "sameMachine", "pairingState": "paired"}},
  {"identifier": "BBBBBBBB-0000-0000-0000-000000000006", "visibilityClass": "simulators",
   "deviceProperties": {"name": "Sim Pad"},
   "hardwareProperties": {"platform": "iOS", "deviceType": "iPad", "udid": "BBBBBBBB-0000-0000-0000-000000000006", "marketingName": "iPad Pro 13-inch"},
   "connectionProperties": {"tunnelState": "connected", "transportType": "sameMachine", "pairingState": "paired"}},
  {"identifier": "BBBBBBBB-0000-0000-0000-000000000007",
   "deviceProperties": {"name": "Sim Phone"},
   "hardwareProperties": {"platform": "iOS", "deviceType": "iPhone", "reality": "simulated", "udid": "BBBBBBBB-0000-0000-0000-000000000007"},
   "connectionProperties": {"tunnelState": "connected", "transportType": "wired"}}
]}}
JSON
ipad="AAAAAAAA-0000-0000-0000-000000000001"; phone="AAAAAAAA-0000-0000-0000-000000000002"
sim="BBBBBBBB-0000-0000-0000-000000000005"
ids() { cut -f1 | tr '\n' ' '; }

# No selector: every reachable iPhone and iPad, the cabled one first; never
# the unreachable phone, the watch or a booted simulator.
[ "$(pick "$tmp/list.json" | ids)" = "$phone $ipad " ] || fail "all reachable, cabled first"
[ "$(pick "$tmp/list.json" "" | ids)" = "$phone $ipad " ] || fail "empty selector means all"

# A name typed with a straight apostrophe, in another case, with a "(1234)"
# suffix, or only in part.
[ "$(pick "$tmp/list.json" "Sam's iPad" | ids)" = "$ipad " ] || fail "straight apostrophe"
[ "$(pick "$tmp/list.json" "sam's ipad (7769)" | ids)" = "$ipad " ] || fail "case and suffix"
[ "$(pick "$tmp/list.json" "ipad" | ids)" = "$ipad " ] || fail "part of a name"

# Identifiers: the CoreDevice one and the hardware UDID, any case.
[ "$(pick "$tmp/list.json" "$ipad" | ids)" = "$ipad " ] || fail "identifier"
[ "$(pick "$tmp/list.json" "00008000-00000000000000b2" | ids)" = "$phone " ] || fail "udid"

# Several, in the order asked for, each once.
[ "$(pick "$tmp/list.json" "ipad, $phone,ipad" | ids)" = "$ipad $phone " ] || fail "several"

# Refusals: nothing printed on stdout, status 2, the reason on stderr.
# A simulator is refused by name and by identifier, whether devicectl marks
# it with "reality" (the first and third) or only as older ones do (the second).
for bad in "Nobody's phone" "sam" "Old iPhone" "apple watch" \
           "iPhone 16 Pro" "$sim" "Sim Pad" "BBBBBBBB-0000-0000-0000-000000000006" "Sim Phone"; do
  set +e; out="$(pick "$tmp/list.json" "$bad" 2>"$tmp/err")"; status=$?; set -e
  [ "$status" = 2 ] && [ -z "$out" ] && grep -q "^error:" "$tmp/err" || fail "refuses \"$bad\""
done
grep -q "Devices this Mac knows" "$tmp/err" || fail "lists the devices to choose from"
grep -q "Sam’s iPad" "$tmp/err" || fail "lists the real devices"
! grep -Eq "BBBBBBBB|Sim Pad|iPhone 16 Pro" "$tmp/err" || fail "leaves simulators out of the list"

# A real device that says so is chosen like one from an older devicectl.
sed 's/"marketingName": "iPad Air"/"marketingName": "iPad Air", "reality": "physical"/' "$tmp/list.json" > "$tmp/real.json"
[ "$(pick "$tmp/real.json" | ids)" = "$phone $ipad " ] || fail "reality physical"

# The name column survives an apostrophe; nothing but id<TAB>name per line.
[ "$(pick "$tmp/list.json" "$ipad")" = "$(printf '%s\tSam\xe2\x80\x99s iPad' "$ipad")" ] || fail "output shape"

# An unreadable or empty list chooses nothing and is not an error.
echo "not json" > "$tmp/bad.json"
[ -z "$(pick "$tmp/bad.json")" ] || fail "bad list"
[ -z "$(pick "$tmp/missing.json")" ] || fail "missing list"

echo "pick-ios-device: ok"
