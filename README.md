# Aegis

A native macOS and iOS client for [Conduit](https://github.com/jefflaplante/conduit):
text and voice conversation, a canvas the agent draws on, and pinned widgets,
reached privately over an embedded tailnet.

> **Status: compiles, never run.** CI builds the package for macOS and iOS and
> runs the core unit tests. Nobody has launched the app yet, so nothing visual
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

## Layout

```
Packages/AegisKit/
  Sources/AegisCore/     Foundation only: wire protocol, scene model, surface reducer, path parser
  Sources/AegisKit/
    App/                 AppModel (single source of truth), settings, Keychain
    Net/                 WebSocket connection, tailnet node, voice endpoints
    Voice/               microphone, recognition, speech output
    UI/                  theme, controls, core animation, scene renderer, chat, layout
  Tests/AegisCoreTests/
Apps/macOS, Apps/iOS     app entry points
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

Set your signing team on both targets. The macOS app is sandboxed with
network client, network server (the tailnet node's loopback listener) and
microphone entitlements.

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
| Networking, voice, UI | Compile for macOS and iOS in CI with no warnings; never run |
| App targets (`project.yml`) | Not built by CI |
| TailscaleKit integration | Written against libtailscale `da5e102`; compiled out in CI, never linked |
| WebSocket through the tailnet SOCKS proxy | Unverified; relies on `URLSessionConfiguration.proxyConfigurations` applying to WebSocket tasks |

Known gaps: no wake word (push-to-talk only), no image attachments, no
session picker (one conversation per device), no Markdown rendering in
replies, and the scene `graph` uses a fixed ring layout.
