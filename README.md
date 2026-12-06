# Aegis

A native macOS, iOS and watchOS client for [Conduit](https://github.com/jefflaplante/conduit):
text and voice conversation, a canvas the agent draws on, and pinned widgets,
reached privately over an embedded tailnet.

> **Status: compiles, never run.** CI builds the package for macOS, iOS and
> watchOS, runs the core unit tests, and can build the three app targets. Nobody has launched the app yet, so nothing visual
> or behavioural has been observed. See [Verification](#verification).

## What it is

- **One codebase, two apps.** Everything lives in the `AegisKit` Swift package;
  the macOS and iOS targets are a dozen lines each.
- **A drawn interface.** No stock buttons, toggles, pickers, lists, sheets or
  navigation chrome. Controls are drawn and gesture-driven
  (`UI/Controls.swift`), with accessibility traits added back by hand. Two
  platform primitives remain on purpose: the text-editing engine
  (`TextField`/`SecureField` in plain style, so IME, dictation, paste and
  VoiceOver work) and `ScrollView` with hidden indicators. Everything visible
  around them is custom.
- **Canvas and widgets the agent controls.** Conduit's `Canvas` and `Widget`
  tools send a declarative scene graph (gauges, charts, status lists,
  topology graphs, timelines, logs, tables, vector paths, action buttons).
  Aegis renders each node type natively in its own style. The agent decides
  what to show and its tone; it cannot send code, markup or colors.
- **Hybrid voice.** Speech recognition and speech output each run on-device
  or on the gateway, chosen in Configuration. On-device recognition is
  strict: if the system cannot keep audio on the device for the current
  language, it fails rather than falling back to a recognition service.
- **Embedded tailnet.** The app is its own Tailscale node (userspace
  WireGuard via TailscaleKit). No VPN profile, no system VPN slot, and only
  this app's traffic to the gateway uses it. Paired with Conduit's
  `tailnet.only`, the gateway is not reachable from the internet at all.

## The watch app

Tap the avatar, speak, tap again. The watch shows the reply and speaks it.

The watch is a remote for the iPhone app, not a client of its own. It records
your question and hands the recording to the iPhone, which transcribes it (on
device or on the gateway, as set in Configuration), asks Conduit over its
existing connection and tailnet, and streams the reply back.

It works this way because watchOS does not allow WebSockets for ordinary
apps, has no speech-recognition framework, and cannot run the embedded
tailnet node. A standalone watch client would need the gateway exposed to the
internet.

What that means in use:

- The iPhone must be nearby with Aegis installed and configured. A cellular
  watch away from its phone cannot reach the assistant.
- The watch can wake the iPhone app in the background, but iOS only allows a
  short run there. Long agent turns are most reliable when Aegis on the
  iPhone is open or was used recently.
- Allow speech recognition in Aegis on the iPhone once before using the
  watch; the permission prompt cannot appear in the background.
- Voice only for now: no typing, no canvas, no widgets on the watch.

## Layout

```
Packages/AegisKit/
  Sources/AegisCore/     Foundation only: wire protocol, scene model, surface reducer, path parser, watch link
  Sources/AegisDesign/   palette and the avatar, shared by every app
  Sources/AegisWatchKit/ the watch app's model and view
  Sources/AegisKit/
    App/                 AppModel (single source of truth), settings, Keychain, watch relay
    Net/                 WebSocket connection, tailnet node, voice endpoints
    Voice/               microphone, recognition, speech output
    UI/                  theme, controls, core animation, scene renderer, chat, layout
  Tests/AegisCoreTests/
Apps/macOS, Apps/iOS, Apps/watchOS   app entry points
project.yml              XcodeGen spec (the .xcodeproj is generated, not committed)
scripts/build-tailscalekit.sh
```

## Build

Requirements: Xcode 16.1+, [XcodeGen](https://github.com/yonaskolb/XcodeGen),
and Go (only for the tailnet framework).

```bash
# 1. Optional but recommended: build the embedded tailnet framework (~5 min).
#    Without it the app builds and runs, and reports "tailnet not in this build".
./scripts/build-tailscalekit.sh

# 2. Generate the project and open it.
xcodegen generate
open Aegis.xcodeproj

# Core logic tests (no Xcode project needed):
swift test --package-path Packages/AegisKit
```

The macOS app is sandboxed with network client, network server (the tailnet
node's loopback listener) and microphone entitlements, and is signed to run
locally with no team.

### Install on your own iPhone (free Apple ID is enough)

1. In `project.yml`, change `AEGIS_BUNDLE_PREFIX` from `dev.aegis` to
   something unique to you (for example `com.yourname.aegis`). Every bundle
   identifier, including the watch app's, is derived from it.
2. `xcodegen generate && open Aegis.xcodeproj`
3. Xcode > Settings > Accounts: add your Apple ID. Then pick that team under
   Signing & Capabilities for **AegisIOS** and **AegisWatch**.
4. On the phone: Settings > Privacy & Security > Developer Mode, on (the
   switch appears after the phone has been connected to Xcode once).
5. Connect the phone, choose the **AegisIOS** scheme with the phone as the
   destination, and Run.
6. First launch: Settings > General > VPN & Device Management, trust your
   developer profile.

With a free Apple ID the install stops opening after 7 days (Run again to
renew) and at most three such apps can be installed at once. A paid
membership lifts both limits and allows TestFlight.

## Gateway setup

Aegis needs the `feat/aegis-surface` branch of Conduit (see
`docs/rich-client.md` there). Minimum config:

```json
"surface": { "enabled": true },
"tools":   { "enabled_tools": ["Canvas", "Widget"] },
"tailnet": { "enabled": true, "hostname": "conduit", "only": true,
             "allowed_tags": ["tag:aegis"] }
```

Add `Canvas` and `Widget` to your existing `enabled_tools` list rather than
replacing it. Build Conduit with `-tags with_tailnet`.

Create a token for each device (`conduit token create`). A token with the
`automation` role is confined to its own sessions and cannot approve gated
actions; use an `owner` token on devices you approve from.

Then in Aegis, open **Config** and enter the gateway address
(`https://conduit.<your-tailnet>.ts.net`) and the token.

## Security model

- **Two gates.** A device must be an allowed tailnet peer (WhoIs against
  `allowed_logins`/`allowed_tags`) *and* present a valid Conduit token. Either
  alone is not enough.
- **Secrets** (gateway token, tailnet auth key) are stored in the Keychain,
  this device only, never synced, and are write-only in the UI. The tailnet
  node key is in Application Support, excluded from backups.
- **No cleartext tokens.** The app refuses to connect over plain `http://`
  unless the host is loopback or the hop is inside the tailnet.
- **The canvas is data, not code.** Scene nodes are validated on the gateway
  and rendered by fixed native views. Text is rendered as text. There is no
  web view and no remote image loading.
- **Agent-placed buttons are user turns.** Activating an `action` node sends
  its id to the gateway, which accepts it only if that action is currently on
  screen and then runs it as a normal user message, so approvals and the
  transcript apply. Actions with a `confirm` text need a second tap.

## Verification

| Area | State |
|---|---|
| `AegisCore` (protocol, reducer, parser) | Unit tests pass in CI |
| Networking, voice, UI | Compile for macOS and iOS in CI; never run |
| Watch module and iPhone relay | Compile for watchOS and iOS in CI; never run on a watch |
| App targets (`project.yml`) | Mac app and iPhone app with embedded watch app build in CI's manual job, unsigned |
| TailscaleKit integration | Written against libtailscale `da5e102`; compiled out in CI, never linked |
| WebSocket through the tailnet SOCKS proxy | Unverified; relies on `URLSessionConfiguration.proxyConfigurations` applying to WebSocket tasks |

Unverified on the watch in particular: microphone capture, the file hand-off
to the iPhone, how long iOS lets the relay run in the background, and speech
output.

Known gaps: no wake word (push-to-talk only), no image attachments, no
session picker (one conversation per device), no Markdown rendering in
replies, and the scene `graph` uses a fixed ring layout.
