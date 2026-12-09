# Aegis

A native macOS, iOS and watchOS client for [Conduit](https://github.com/jefflaplante/conduit):
text and voice conversation, a canvas the agent draws on, and pinned widgets,
reached privately over an embedded tailnet.

> **Status: early.** CI builds everything for macOS, iOS and watchOS and runs
> the core unit tests. The Mac app and the iPhone app (simulator) have been
> launched in demo mode only. The embedded tailnet has been seen working
> on one iPhone against a live gateway; CI compiles, links and launch-tests
> it on the Mac. See [Verification](#verification).

- [Home screen](#home-screen) and [Canvas layout](#canvas-layout): what the agent controls
- [Install](#install): get it running on a Mac or an iPhone
- [Build](#build): from source, tests, CI and releases
- [Gateway setup](#gateway-setup), including [the tailnet on both ends](#over-the-tailnet)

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
- **A home screen you shape by asking.** The app opens on the time and a
  board of tiles: weather, calendar, markets, news and system. The system
  tile is filled by the app; the others are filled by the agent. Ask the
  assistant to redesign a tile, add one, reorder them or take one away and
  it does so with the `Widget` tool (see [Home screen](#home-screen)).
- **A canvas that opens when the agent draws.** Conduit's `Canvas` tool
  sends a declarative scene graph (gauges, charts, status lists, topology
  graphs, timelines, logs, tables, vector paths, action buttons). A window
  opens over the home screen to show it and closes when the canvas is
  cleared. Aegis renders each node type natively in its own style.
- **The agent designs the layout.** It nests stacks, grids and panels and
  sizes any node with `span`, `grow`, `width`, `height` and `place`. Aegis
  offers three ready-made templates as shortcuts; they are optional. The
  agent decides what to show, its tone and its arrangement; it cannot send
  code, markup or colors.
- **Hybrid voice.** Speech recognition and speech output each run on-device
  or on the gateway, chosen in Configuration. On-device recognition is
  strict: if the system cannot keep audio on the device for the current
  language, it fails rather than falling back to a recognition service.
- **Embedded tailnet.** The app is its own Tailscale node (userspace
  WireGuard via TailscaleKit). No VPN profile, no system VPN slot, and only
  this app's traffic to the gateway uses it. Paired with Conduit's
  `tailnet.only`, the gateway is not reachable from the internet at all.

## Home screen

Built-in tiles: `weather`, `calendar`, `markets`, `news`, `system`. A tile
the agent has not filled says so. The agent changes the screen with widgets
in the `home` slot:

| The user asks to | The agent sends |
|---|---|
| Fill or redesign a tile | `Widget put`, `slot: "home"`, the tile's id |
| Add a tile | `Widget put`, `slot: "home"`, a new id |
| Reorder | `order` on the widgets, lowest first |
| Make a tile wider | `span` 2, 3 or 4 on the widget (columns of the board) |
| Take a tile away | `Widget put` with `hidden: true` |
| Restore a built-in tile | `Widget remove` |

Widgets in any other slot appear under **Pinned** on the home screen.

**Tile width.** The board shows as many 320-point columns as fit (the
width grows with the text size), so a one-column tile holds a four-column
table of short values or about forty characters a line. A tile is one
column unless the agent gives it a `span`; a `put` without `span` keeps
the width, and a board with fewer columns than the span shows the tile at
full width. Tables size their columns to their content and scroll sideways
when they still do not fit, so values are not cut off.

**The home screen is saved on the gateway**, not in the conversation: it
survives a gateway restart and a new session, and every device signed in
with an owner token shows the same one. Aegis also keeps the last home
screen it saw and shows it at launch until the gateway answers; the
gateway details (below) say whether the tiles are in sync or from last
session.

**Connection details are behind the status badges.** Click the badge next
to the assistant's name (Online, Connecting, ...) for the gateway: status,
address, route, certificate, this client and session, home screen and
canvas state, with Reconnect. Against a Conduit that has `GET /api/status`
it also shows what the gateway reports about itself, refreshed every few
seconds while open: health checks (load, memory, disk, failed AI calls)
judged by the gateway, its version and compiled-in tools, gateway and host
uptime, kernel, load, memory, disk, sessions, turns and AI use over the
last hour. Click the Tailnet badge for this device's
tailnet address, name and control server. Both lie over the window like
Config and close with Escape or a click outside. The System tile no longer
repeats any of this: it is the agent's to fill, for example with the
gateway host's version, uptime, load, memory and disk.

**Tiles can refresh themselves.** Ask for a tile to be kept current
("update the weather every half hour") and the agent sets a schedule on it;
Conduit then re-runs the agent on that schedule to update the tile. A
filled tile shows its age and cadence in its corner (`12m / 30m` = changed
12 minutes ago, refreshed every 30). Each refresh is a full agent turn, so
slower is cheaper. Details: `docs/rich-client.md` in Conduit.

**Fold and arrange tiles yourself.** Click a tile's title to fold it down
to its title bar; click again to open it. Drag a tile by its title onto
another tile to take that tile's place (on the phone, press and hold the
title first). Both are kept on this device only: the Mac and the phone can
differ, and nothing is sent to the gateway. Once you have dragged a tile,
this device shows your order instead of the agent's, with tiles added later
at the end; **Reset tile order** under the tiles goes back to the agent's.
Kiosk mode has neither.

Needs Conduit from `feat/aegis-surface` at or after the durable home
screen change, and Aegis 0.2.1 or later. Aegis 0.2.0 does not ask for the
saved home screen and shows its tiles empty against that gateway.

## The avatar

The ball of neurons is the status display. Its color and motion follow
what the assistant is doing, one state easing into the next, and the line
under it says the same in words ("Using Datadog", "2 sub-agents working").

| State | Looks like |
|---|---|
| Offline | Grey, almost still |
| Connecting | Dim, a dashed ring turning round it |
| Ready | Cyan, slow |
| Listening | Green, swells with your voice |
| Thinking (nothing back from the model yet) | Violet, spinning, cells firing in bursts |
| Working (a tool is running) | Amber, fastest, two arcs sweeping round it |
| Writing (the reply is arriving) | Blue, rings rippling outward |
| Speaking | Pink, beating with the speech |
| Something failed | Red, shuddering, for a few seconds |

Around it: one mote orbits for each sub-agent that is running and each
other thread that is working. A ring runs outward when something happens:
amber when a tool starts, green when a turn or a sub-agent finishes, cyan
when the agent draws on the canvas, red on a failure.

## Links

Anything the agent shows can lead to a web page. A `link` node is a
headline or reference (the news tile is a list of them); any other node,
a timeline event, a status row, a key-value pair or a table row can carry
an address too, marked with a small arrow. Clicking opens the page in the
system browser. Only full `http` and `https` addresses are opened, the
address shows on hover, and links are off in kiosk mode. Ask for it:
"link each headline in the news tile to its story."

## Images

**The agent can show pictures.** An `image` node on the canvas or in a
tile draws a PNG, JPEG, GIF, WebP, TIFF or SVG. The agent names a file in
its workspace or a web address; Conduit stores the bytes and Aegis fetches
them from the gateway over its own connection (same token, same
certificate pin). Aegis is never sent to an address the agent chose.

- PNG, JPEG, TIFF and WebP are decoded with ImageIO.
- SVG and GIF are drawn by WebKit as an `<img>`, with JavaScript off and a
  page policy that allows nothing but that one inline picture. An SVG shown
  this way cannot run scripts or load anything, and a GIF keeps moving.
- A picture is never drawn larger than its own pixels; `height` bounds it
  and `fit: cover` crops instead of letterboxing.

**You can send pictures.** Drag images onto the conversation (from the
Finder, Files, Photos or a browser), paste one, or use the **+** control:
the file panel on the Mac, the photo library or Files on iPhone and iPad.

Pasting: on the Mac, Command-V in the message box attaches an image on the
clipboard (a screenshot, an image copied in a browser, image files copied
in the Finder). If the clipboard also holds text, Command-V pastes the
text, because apps such as spreadsheets copy a picture of the text along
with it; Edit > Paste Image (Shift-Command-V) takes the picture anyway. On
iPhone and iPad, **+** shows a Paste row when the clipboard holds an
image; iOS may ask you to allow the paste. Up to six
per message; they wait above the message box (tap one to remove it) and go
with the next message, with or without text.

Before upload a picture is turned upright, scaled so its long side is at
most 2048 pixels and re-encoded (PNG if it has transparency, otherwise
JPEG), which is also how a TIFF or HEIC becomes something the model can
look at. SVG and GIF go as they are. On the gateway each upload is also
saved under `uploads/` in the workspace, so the agent can open or convert
the file as well as look at it. An SVG reaches the agent as a file only.

Needs Conduit from `feat/aegis-surface` with images (`media: true` in
`/api/voice/capabilities`) and an owner token. Against an older gateway
the message is not sent and Aegis says why.

## Threads

Aegis can keep several conversations going at once, so you do not wait on
one that is working. Each thread has its own session on the gateway, and
turns in different threads run side by side; only messages in the same
thread queue behind each other (or steer the running turn).

- The bar above the conversation lists the threads. **+** opens a new one;
  the **×** on the thread you are in closes it (the main thread stays). A
  pulsing dot means a thread is working, a solid one that it has a reply
  you have not seen.
- A thread that is not on screen keeps receiving: its transcript, canvas,
  model and context meter are current when you come back. Its replies are
  not spoken.
- A new thread is named after the first thing you say in it.
- Threads and their sessions are saved on the device. After a relaunch a
  thread asks the gateway for its recent messages when you open it.
- Closing a thread stops a turn still running in it. The session stays on
  the gateway; Aegis only lets go of it.
- Up to 12 threads.

**Sub-agents.** When the agent in a thread spawns sub-agents (ask it to:
"spawn a sub-agent to survey the logs"), they are listed under the thread
bar with their status, and the list follows them as they start and end.
Tap one to open its own conversation in place of the thread's: what it was
asked and what it answered, with **Stop** (that sub-agent and any it
spawned, nothing else), **Refresh** and **Back**. A sub-agent's answer is
stored when it finishes, so while it runs the transcript shows its task;
it is fetched again by itself when the sub-agent ends. `/stop <label>`
typed in the thread does the same as Stop. `/stop` alone, or the Stop
button in the session bar, stops the thread's turn and all of its
sub-agents. The **x** beside a sub-agent closes it, as the x on a thread
does: it is taken off the list, and stopped first if it is still running.

### When the app goes away

Quitting Aegis, a crash or a lost network does not stop the agent. Conduit
keeps running the turn, its tools and its sub-agents, and stores the reply
in the session. When Aegis is back it opens every thread again and reads
what it missed: a reply that never arrived is added, one that was cut off
midway is completed, and a thread whose turn is still running shows as
working until the gateway says it is done, then shows the reply.

To have it the other way:

- **Quit and Stop Work** (Option-Command-Q, in the Aegis menu) stops the
  work in every thread and then quits.
- **Stop if disconnected**, per thread: the `on disconnect` row at the end
  of the command menu (the `/` button), or View > Stop This Thread's Work
  if Disconnected. The gateway then stops that thread's turn, queued turns
  and sub-agents once no client has had the thread open for 60 seconds.
  The wait is what makes it safe: a change of network or a short sleep
  reconnects well inside it. The gateway enforces it, so it also covers a
  crash. A thread stopped this way says so when you come back. The setting
  is saved with the thread.

Needs Conduit from `feat/aegis-surface` with multi-session connections.

## Commands, model and context

The line above the message box shows the model the conversation runs on
and how full its context is (`42k / 200k`; it turns amber at 70% and red
at 90%). From there:

| To | Do |
|---|---|
| Switch model | Click the model name and pick one, or type `/model <alias>` |
| See the commands | Click `/`, or type `/` and keep typing to narrow the list |
| Clear the conversation | `/reset` (asks for a second tap from the menu) |
| Free context | `/compact`, or View > Compact Context on the Mac |
| Stop a running turn | The **Stop** button, Escape, Command-period, `/stop`, or say "stop" |
| Steer a running turn | Just send another message while it works |

These are Conduit's own slash commands, the same ones Telegram and the TUI
use; Aegis sends them as chat text. A message sent while a turn is running
is offered to that turn at its next step (the gateway answers "Got it",
then "Folded into the current request"), or runs right after it.

The model list, the command list and the context meter need Conduit from
`feat/aegis-surface` with `session.info.v1`. Against an older gateway the
commands still work when typed, the menu shows a built-in list, and the
meter appears after the first reply.

## Canvas layout

The gateway's `Canvas` tool description is the reference for node types.
Layout properties accepted on every node:

| Property | Meaning |
|---|---|
| `span` | Grid columns covered. Grids take `columns` (up to 12) or `min_cell` to fit as many columns as the width allows |
| `grow` | Share of the spare width in a horizontal stack; 0 keeps natural size |
| `width`, `height` | Fixed size in points. Content taller than a fixed `height` scrolls inside it; a panel keeps its title in place |
| `place` | `start`, `center`, `end` or `fill` within the node's cell |

On a narrow screen wide grids fold: a 12-column grid becomes two columns on
a phone and spans scale with it, so the wide item stays the wide one.

Templates (`sidebar`, `dashboard`, `incident`) are advertised to the gateway
in `client_hello`. A scene uses one with
`{"type":"template","name":"incident","children":[...]}`, each child naming
a `slot`. A template this build does not know is drawn as a plain stack, so
a scene never depends on one. The catalog is `SceneTemplate.catalog` in
`AegisCore/SceneLayout.swift`.

### Formatted text

A `markdown` node is typeset natively: headings, paragraphs, bullet and
numbered lists (nested), fenced code, block quotes, rules and pipe tables,
with bold, italic, inline code and links inside them. Replies in the
conversation are typeset the same way. Images are never loaded, and only
`http` and `https` links open. A fixed `height` makes a long report scroll
inside its own frame.

A `text` node takes `size` (`xs` `s` `m` `l` `xl`), `weight` (`regular`
`medium` `bold`), `italic` and `align` (`start` `center` `end`) on top of
its `style`.

The gateway tells the agent each turn, in a `## Display` prompt section,
whether a canvas and the home screen are attached to that conversation.
When the section is absent no display is watching, so a rule such as "put
answers longer than a few sentences on the canvas" can be made conditional
on it.

### HTML

An `html` node shows the agent's own HTML and CSS, for layouts and
interactive screens the other nodes cannot express.

- **Nothing is fetched from the network**, with or without scripts: no
  external stylesheets, scripts, fonts or frames, no fetch or XHR. Forms do
  not submit and the page cannot navigate.
- **Pictures** come from the gateway's media store: the agent lists them on
  the node and shows one with `<img src="media:NAME">`. Aegis answers that
  address itself, with this device's token. Inline SVG and `data:` images
  work too.
- **Scripts** run only when the node sets `scripts`, and only inline ones
  (no library can be loaded). That is enough for tabs, sorting, filtering,
  hover details, animation, or a chart drawn in a `<canvas>`. A script
  cannot reach the app, the agent, the camera or the microphone.
- **Links** open in the browser. From a page with scripts Aegis asks first
  and shows the whole address, because a script can follow a link by
  itself.
- The page starts with the app's text color, font and text size, and can
  use its theme through CSS variables (`--accent`, `--ok`, `--warn`,
  `--crit`, `--line`, ...). It is as tall as its content, or scrolls inside
  the `height` the agent gives it. Not shown on the watch.

### Weather tiles

Three pieces make a weather tile that lines up by itself: a `metric` with
an `icon` for now; a two-column grid of `metric` nodes with `size: "s"` for
the readings (humidity, wind, sunrise, ...), each drawn as one row of
symbol, name and value; and a `forecast` node for the days
ahead, each a column with the day, a symbol, high and low, and one more
line. The gateway's schema notes give the agent that recipe. In a row, a
symbol or a badge keeps its own size, so a label placed next to an icon
sits next to it.

### To-do lists

A `checklist` node is a list with a checkbox per item. On a home tile you
tick items off yourself: the box changes at once, the gateway records it
without involving the agent, and every device showing the home screen
follows. The agent writes the list and reads it back when it next updates
the tile. On the canvas a checklist is shown but cannot be ticked.

### Home devices

An `entity` node is one device from the gateway's home integration: a light,
switch, plug, fan, blind or garage door, thermostat, lock, alarm panel or
sensor. It is drawn as a row: a symbol, the name, the state, and a control.
The agent puts rows on home tiles or the canvas like any other node:

```json
{"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "show": "auto"}
```

`label` replaces the device's own name on screen; when it differs from
Conduit's name for the device, that name is shown under it (and read by
VoiceOver), so a label cannot hide which device a control operates. An
address (`href`) on a device row, or on anything that contains one, is
ignored so a tap on a control never also opens a link. `show` picks the control:
`auto` (the default), `toggle`, `slider`, `value` (a readout only) or
`buttons`. With `auto`:

- Lights, switches and plugs: a switch; a dimmer also gets a brightness
  slider, and a fan a speed slider. A slider sends its value when you let go.
- Covers (blinds, a garage door): Open, Stop (when the device can stop) and
  Close. `show: "slider"` gives a position slider instead.
- Thermostats: the current temperature, the target with − and + (half a
  degree Celsius, one degree Fahrenheit, within the device's limits; quick
  presses add up on screen and go out as one change 0.6 s after the last) and a
  mode chip when the device has modes. Only off, heat, cool, heat/cool and
  auto are ever offered, and of those only the ones the device lists when
  Conduit sends a list. A device in another mode (`dry`, `fan_only`) shows
  it as text; it is never offered as a choice.
- Locks: locked or unlocked, with a Lock or Unlock button.
- Alarm panels: the state, with Arm home / away / night when disarmed, or
  Disarm when armed, sounding, or in its exit delay (`arming`) or entry
  delay (`pending`), when Disarm is needed most. Any state that starts with
  `armed_` counts as armed and is shown with its mode in words ("armed,
  vacation", "armed, custom bypass"). The row says when the panel is
  `arming`, `pending` or `disarming`; only while `disarming` do its buttons
  wait. A device report that contradicts what the app showed after a tap
  (an alarm sounding while "disarming" was shown) replaces it at once. A
  state this app does not know is shown as text with no buttons; it is
  never shown as disarmed.
- Sensors and binary sensors: a readout. A leak, smoke or problem sensor that
  is on turns red.
- Scenes and scripts: one button, Activate for a scene (`scene.movie_night`)
  and Run for a script (`script.goodnight`). See below.

**The gateway decides everything.** Conduit holds the Home Assistant or MQTT
connection and its credentials; this app holds none and talks only to
Conduit. Conduit sends the state of the devices on the scenes this app shows
(`entity_state`) and carries out a tap (`entity_command`) only if its policy
allows it. A switch sends an explicit on or off for what you see, never
"toggle", so a double tap cannot undo itself. A light or switch changes at
once and goes back if Conduit refuses or the device has not reported the
change within three seconds; a few words on the row say why for a moment.
Locks, the alarm and covers never show a change before Conduit accepted it,
and work out Lock/Unlock and Arm/Disarm from what the device last reported.
A device Conduit will not take commands for shows no control, and a small
lock when it is held locked.

How repeated input is handled, per device:

- **Switch and button taps** closer than 300 ms count once; the repeat is
  dropped.
- **Lock, alarm and cover buttons** take one command at a time: they are
  disabled while a command is out or its card is open, and a repeat is
  dropped. Without an answer from Conduit they are released after 10 s.
- **A slider let go again within 300 ms** is not dropped: its latest value
  goes out once the 300 ms are up. A **cover position** let go while the
  cover is still busy with the previous command is kept and sent only after
  Conduit answers that command with OK. If it fails, needs a confirmation,
  or gets no answer in 10 s, the kept position is dropped and the row shows
  why the first command did not go through.
- **Thermostat − and +** add up on screen and go out as one target 0.6 s
  after the last press (later, if the 300 ms gate is still closed).
- A value waiting to go out is dropped when any other command to the same
  device goes out first (your latest action wins), when the device goes
  offline or off the screen, when the connection drops, and when its card
  is cancelled or times out. A thermostat target that cannot be sent says
  so on the row. A confirm-tier thermostat's − and + and mode wait while
  its command or card is open.

**Confirmations and codes.** Some devices answer the first tap with a
question: locks, a garage door, anything Conduit's owner marked. A card
appears over the window with Conduit's own words ("Open Garage door?",
never the label on the tile) and Cancel and the verb. Its buttons wake a
moment after it appears, so a tap meant for the tile underneath does not
answer it. One card at a time: a second device asking while one is open gets
"Another confirmation is open" on its row and nothing is sent; tap it again
later. A card whose device goes offline or off the screen closes. Disarming the alarm
asks for a code in a secure field, and so does arming it when the panel
needs a code to arm; the card then says what Conduit wrote, and its button
says Arm. The code goes to Conduit in that one
message and is not kept, logged or shown by the app. If the answer comes
after the confirmation expired (a minute), the card comes back once. A card
nobody answers closes after a minute with "Confirmation timed out"; nothing
is sent.

**Scenes and scripts.** A scene or script row has one button that asks
Conduit to activate the scene or start the script; nothing is sent with it.
Conduit asks for a confirmation by default ("Activate “Movie night”
(scene.movie_night)?", in Conduit's words, with Activate or Run on the card),
because what a scene or script does is not visible to it: it may move a lock
or a door. The owner can let one run on a tap or lock it. The button is
disabled while the command is out or its card is open, while a script is
running, and when the scene or script is offline or read-only; while the
command is out the row says "sending…". Without an answer from Conduit the
button is released after 10 s with "No answer from the gateway. It may still
have run.": the call may have reached Home Assistant anyway, and a second
tap sends a second run. Nothing is shown before Conduit answers: OK means Home Assistant
accepted the call, not that everything it does has finished, and the row
says "Activated" or "Started" for two seconds. A script's "running" appears
only when Conduit reports it. A running script cannot be stopped from a
tile. A scene shows no state; the line under the name says when it last ran
("ran 5 min ago") when Conduit knows. `show: "value"` gives the readout
without the button; `toggle` and `slider` mean nothing here and read as
`auto`.

**Areas.** When Conduit knows which area a device is in, the row shows it
under the name ("Kitchen"; with a label that hides the device's own name,
"Kitchen ceiling · Kitchen") and VoiceOver reads it. Without an area the
row is unchanged.

**Live values.** A `metric`, `gauge` or `spark` node can show a device's
reading instead of a value the agent wrote, with `source`:

```json
{"type": "metric", "label": "Flow", "source": {"entity": "sensor.water_flow"}}
{"type": "gauge", "label": "Hallway", "min": 10, "max": 30, "source": {"entity": "climate.hallway", "attribute": "temperature"}}
{"type": "spark", "label": "Power", "source": {"entity": "sensor.desk_plug_power"}}
```

`entity` names the device; `attribute` one of its attributes, or the
device's state when left out. The node's own `value` (`values` for a
spark) becomes optional and is shown until the reading arrives and while
the device is offline (then dimmed; a dash when the node has none). A metric
shows the reading as Conduit sent it, and a reading that is not a number as
text, without a unit. The device's unit belongs to its state: a node bound
to the state shows it with a number unless the node sets its own `unit`; a
node bound to an attribute shows no unit unless it sets its own. A gauge or
spark only takes numbers and otherwise keeps its own value; a gauge with
neither shows a dash and no unit.
VoiceOver reads the value with its unit. These nodes redraw with the device
rows when a reading changes, and nothing else does. A `source` is for
display only: it never gives a control or sends a command, and a bound
metric keeps its `href` like any other node. A `source` that is not usable
(no `entity`, or not a device id) is ignored and the node is drawn as
before.

**Spark history.** For a spark bound to a device's state, Conduit sends up
to 120 earlier values of the state; they replace the line. A spark bound to
an attribute gets no history: it starts from the current reading. After
that each change of the reading adds one point (the line keeps the newest
120). A re-sent identical value adds nothing: the line is a
series of changes, not of time. Without that history the line starts from
the current reading. A device that goes offline keeps its line for when it
returns. Lines are kept for sparks on the home screen and on every open
thread, not only the one on screen. If Conduit's state arrives before the
scene that binds a spark, the spark still starts from that state's history.
A spark added for a device already on screen gets its history only
with Conduit's next full state; until then it starts from the current reading.

**Offline.** A device that is offline is dimmed and says "unavailable". When
the connection to Conduit drops, every row dims with its last values until
the gateway sends a fresh state after reconnecting.

**Kiosk mode.** Device controls stay live on a wall display (links do not).
A confirmation needs only a touch. A code needs a keyboard: the on-screen one
on iPad and iPhone; on a Mac wall display, attach a keyboard, or leave
code-protected devices off that screen.

**Demo.** `--demo` adds a Home tile and a Garage panel on the canvas with
invented devices that answer a tap after 150 ms, without a gateway. The lock
and the garage door ask for a confirmation and the alarm asks for a code to
disarm and to arm away (any code works); arming goes through a five-second
exit delay during which Disarm works. Some devices carry an area. A
Readings tile shows a metric bound to the outdoor temperature sensor, a
gauge bound to the thermostat's temperature, and a spark bound to an
invented plug whose power reading changes every three seconds.

Needs Conduit with home entities (the `entities` capability in
`client_hello`); live values, spark history and areas need contract v1.3. An
older gateway never sends device state and the app works as before; a
device row shows as unavailable, and a bound node its own value, dimmed.
An older Aegis skips `entity` nodes and draws a bound node as if it had no
`source`.

### Weather icons

An `icon` node draws a weather symbol by name (`clear-day`, `rain`,
`thunderstorm`, `snow`, ... 28 in all, day and night forms where they
differ) in its natural colors, or in one color when the agent sets a tone.
A `metric` and the pairs of a `kv` take `icon` too. The agent picks the
name; the artwork is the system's symbols.

### Notifications from the assistant

The assistant can get your attention. When it calls the `notify` tool this
app offers, every connected device shows a system notification (the first
one asks your permission) and a banner across the top of the Aegis window
that stays until you dismiss it. `info` banners clear themselves after a
minute; `critical` ones also bounce the Dock icon. The assistant is told,
per device, whether it was shown, so it can use another channel when it was
not.

The card floats in the middle of the window, the newest three at a time, and
the rest of the window stays usable around it.

**A device that is not connected gets its notifications when it next
connects.** The Mac app keeps running in the menu bar with its window closed,
so it is reachable at once. An iPhone whose app is not open is not connected
(iOS suspends it): Conduit keeps the notification, up to 20 for a week, and
the phone shows it, marked with how long ago it was sent, the next time you
open Aegis. The assistant is told it was queued and not yet seen. Reaching a
locked phone at once would need Apple's push service, which this does not
use.

**Coming back to the app.** A suspended iPhone app loses its connection, and
with the embedded tailnet also the tailnet node's local sockets. Returning
after more than 20 seconds away, Aegis starts a fresh node (as the same
device) and reconnects; three failed attempts in a row through the tailnet do
the same on any device, which covers a Mac back from sleep. Reconnect in the
gateway details does it on demand.

Needs Conduit with the `Device` tool (in `enabled_tools`).

### When a reply arrives

A finished reply is marked three ways, each a switch in Configuration:

- **A sound**, made by the app (it ships no sound files): one soft note for a
  reply, two rising notes for a reply that ends by asking you something. Not
  played while you are speaking or when the reply is read aloud.
- **The edge of the window lights up**: once in blue for a reply, twice in
  amber for a question.
- **Mac: the menu bar conversation opens** when the window is not in view
  (closed, minimized, hidden, on another Space or fully covered). Off by
  default. It does not take the keyboard from what you are doing. With it
  off, the menu bar icon still changes to a speech bubble, or a question
  mark, until you come back or answer.

Whether a reply "asks something" comes from the gateway when it says so:
Conduit asks the assistant to mark a reply that waits on you, and reports it
with the reply (`stream_end.awaiting_user`). With an older gateway Aegis reads
the text instead: the last line ends with a question, or asks one and adds a
short remark, which an odd phrasing can fool.

### Menu bar (Mac)

Aegis sits in the menu bar and keeps running when its window is closed.

- **Click** for a small conversation: the current thread, the message box
  and the microphone, without bringing the main window forward.
- **Right-click** (or Control-click) for a menu that fits the moment:
  notifications waiting, Stop while the assistant is working, Show or Hide
  Canvas when there is one, New Thread, Reconnect when offline, Gateway
  Details, Settings, Quit.
- The icon is a bell while something is waiting for you, dots while the
  assistant is working, and a struck-through shield when not connected.
- **Open Aegis** brings the window back, opening a new one if it was closed.

### Tools this app offers the assistant

Like node types, the things the assistant can do through this app are
declared by the app (`ClientTool.catalog`, `AegisCore/ClientTools.swift`) and
sent in `client_hello`. Conduit lists them for the agent and passes calls
here; it has no code for any of them. To add one: declare it in the catalog
and carry it out in `AppModel.runClientTool` (`App/AppModel+Device.swift`).
`notify` is the first.

### Node types this app adds

Most node types are built into Conduit. A purely presentational one can live
in Aegis alone, so adding it does not need a gateway release:

1. Draw it: add a `case` to the switch in `SceneNodeView` (`UI/SceneView.swift`).
2. Declare it: add an entry to `ClientNode.catalog` (`AegisCore/ClientNodes.swift`)
   with its type, a one-line summary, usage notes and its properties.

The catalog goes out in `client_hello`. Conduit then validates scenes against
the declaration, lists the node for the agent and answers the Canvas tool's
`describe` action for it. `badge` (a status word in a pill) is declared this
way.

Limits, enforced by the gateway: leaf nodes only, properties of plain data
(`string`, `text`, `number`, `bool`, `enum`, `strings`, `numbers`, one level
of `objects`), no reuse of a built-in type name. Anything the gateway has to
check or act on (links, html, images, actions, checklists) stays built in.
`id`, `tone`, `href` and the layout properties work on every node without
being declared. A test checks the catalog against those rules.

Needs Conduit with client-declared nodes (PR 27). An older gateway ignores
the list, and rejects a scene that uses the node. A node type this build does
not know is skipped when drawing.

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
  Sources/AegisCore/     Foundation only: wire protocol, scene model, layout arithmetic, templates, home board, surface reducer, path parser, watch link
  Sources/AegisDesign/   palette and the avatar, shared by every app
  Sources/AegisWatchKit/ the watch app's model and view
  Sources/AegisKit/
    App/                 AppModel (single source of truth), settings, Keychain, watch relay
    Net/                 WebSocket connection, tailnet node, voice endpoints
    Voice/               microphone, recognition, speech output
    UI/                  theme, controls, home screen, canvas window, scene renderer and layouts, chat
  Tests/AegisCoreTests/
Apps/macOS, Apps/iOS, Apps/watchOS   app entry points
project.yml              XcodeGen spec (the .xcodeproj is generated, not committed)
scripts/build-tailscalekit.sh
```

## Install

### Mac: download a release

1. Download `Aegis-<version>-macos.zip` from
   [Releases](https://github.com/jefflaplante/aegis/releases) and unzip it.
   It is a universal build (Apple silicon and Intel), macOS 14 or later.
2. The build is ad hoc signed and not notarized, so macOS blocks the first
   launch and the warning offers no Open button. Clear the quarantine flag:

   ```bash
   xattr -dr com.apple.quarantine ~/Downloads/Aegis.app
   open ~/Downloads/Aegis.app
   ```

   Or, without Terminal: dismiss the warning, then System Settings >
   Privacy & Security > Security > **Open Anyway**.
3. To look around with no gateway, launch with invented content:
   `open ~/Downloads/Aegis.app --args --demo` (add `--demo-home` to see the
   home screen without the canvas window)
4. For real use, open **Config** (the gear in the upper right corner, or Command-comma) and enter the gateway address and a token
   (see [Gateway setup](#gateway-setup)).

Release builds include the embedded tailnet by default, which makes them
Apple silicon only and macOS 15.6 or later (TailscaleKit's own minimum). The
release workflow can also build without it: universal, macOS 14, tailnet
switch off. Each release has a `.sha256` file to check the download against.

### iPhone and Apple Watch: build and install with Xcode

iOS only runs apps signed for your Apple account, so there is no download
for the phone. A free Apple ID is enough. You need a Mac with Xcode 16.1+
and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

1. Xcode > Settings > Accounts: add your Apple ID (once).
2. Generate the project with a bundle prefix that is yours alone; iOS
   refuses an identifier another account has registered:

   ```bash
   make ios-project IOS_BUNDLE_PREFIX=com.yourname.aegis
   ```

   This writes `project.local.yml` (not tracked), leaves the Mac app's
   identifier alone, and opens Xcode. Later, plain `make ios-project`
   reuses it.
3. In Xcode, select the **AegisIOS** target > Signing & Capabilities and
   pick your team; do the same for **AegisWatch**. That is needed once:
   after the first Run your Mac has a development certificate, and
   `make ios-project` reads the team from it and writes it into the
   project from then on.
4. Connect the phone by cable and unlock it. On it: Settings > Privacy &
   Security > Developer Mode, on (the switch appears after the phone has
   been connected to Xcode once, and turning it on restarts the phone).
5. Choose the **AegisIOS** scheme with the phone as the destination, and Run.
6. First launch: Settings > General > VPN & Device Management, trust your
   developer profile.

After that first install, Xcode's window is not needed:

```bash
make ios-install        # build, sign and install on the connected phone
make install            # the same for the Mac app, into Applications
```

`make ios-install` picks the first connected iPhone; name one with
`DEVICE="Your iPhone's name"`.

`make build` and `make run` keep those settings. A plain
`xcodegen generate` drops them; run `make ios-project` again.

The watch app is embedded in the iPhone app and installs with it. If signing
the watch target fails, remove the `- target: AegisWatch` line under
`AegisIOS` in `project.yml`, regenerate, and install the phone app alone.

With a free Apple ID the install stops opening after 7 days (Run again to
renew) and at most three such apps can be installed at once. A paid
membership lifts both limits and allows TestFlight.

`make ios-build` and `make ios-install` build the phone app **with the
embedded tailnet**: they build the framework's iPhone slices first when they
are missing (several minutes, once), and the app then needs iOS 18.1. The
phone joins the tailnet as its own device and reaches the gateway with the
Tailscale app disconnected; that has been seen working on one iPhone. A
build from Xcode's window links the tailnet only when those slices are
already there, and `TAILNET=0 make ios-install` does not build them.

## Build

Requirements: Xcode 16.1+, [XcodeGen](https://github.com/yonaskolb/XcodeGen),
and Go (only for the tailnet framework).

```bash
# 1. Optional: build the embedded tailnet framework (~5 min). Without it the
#    app builds and runs, and reports "tailnet not in this build".
./scripts/build-tailscalekit.sh

# 2. Generate the project and open it. The .xcodeproj is not committed;
#    run this again after any change to project.yml.
xcodegen generate
open Aegis.xcodeproj
```

### Building with make

The Makefile wraps all of this. Day to day, two commands put a new build
where you use it:

```bash
git pull
make install        # Mac: build, sign, copy to Applications
make ios-install    # iPhone: build, sign, install on the connected phone
```

**One-time setup on a new Mac**

| Step | Command | What it does |
|---|---|---|
| 1 | `make deps` | Installs XcodeGen and Go with Homebrew. Xcode itself (16.1+) must already be installed and selected (`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`). |
| 2 | `make tailnet-ios` | Optional: builds the tailnet framework for Mac and iPhone now (several minutes). `make`, `make install` and `make ios-install` do it by themselves when it is missing. |
| 3 | `make ios-project IOS_BUNDLE_PREFIX=com.yourname.aegis` | Writes your bundle prefix to `project.local.yml` (not tracked), generates the project and opens Xcode. Pick your team for **AegisIOS** and **AegisWatch** under Signing & Capabilities and Run once on the phone. See [iPhone and Apple Watch](#iphone-and-apple-watch-build-and-install-with-xcode). |

After that first Run, Xcode's window is not needed again: the team is read
from your Apple Development certificate on every build.

**Every target**

| Command | What it does |
|---|---|
| `make` / `make build` | Builds the Mac app in Release into `build/` with the embedded tailnet, signs it, clears the download flag. |
| `make help` | Lists the targets. |
| `make run` | `build`, then opens the app from `build/`. |
| `make install` | `build`, then copies the app to `/Applications`, or `~/Applications` when this account may not write there. Refuses while Aegis is running. |
| `make update` | `git pull`, then `run`. |
| `make ios-build` | Builds the iPhone app (with the watch app inside and the embedded tailnet), signed for your team, into `build-ios/`. |
| `make ios-install` | `ios-build`, then installs on the first connected iPhone, a cabled one first. |
| `make ios-project` | Regenerates the project with your phone settings and opens Xcode. Needed for the first install, and for anything Xcode's window is for (the watch, the debugger). |
| `make project` | Regenerates `Aegis.xcodeproj` without opening it. Keeps your phone settings when `project.local.yml` exists. |
| `make tailnet` / `make tailnet-ios` | Builds the tailnet framework: Mac only, or Mac and iPhone. The builds above run these when needed, and again when the build script changes; once the iPhone slices exist a rebuild keeps them. |
| `make signing-identity` | Creates a self-signed "Aegis Local Signing" certificate in your login keychain. Only useful without an Apple Development certificate. |
| `make unquarantine` | Clears the download flag on a release downloaded from GitHub. |
| `make test` | Runs the package tests. |
| `make clean` | Removes `build/`, `build-ios/` and the generated project. Keeps the tailnet framework. |
| `make clean-all` | `clean`, and removes the tailnet framework too. |

**Options** (put them after the command, or before it as environment)

| Option | Default | Effect |
|---|---|---|
| `TAILNET=0` | `1` | Mac build without the embedded tailnet: universal, macOS 14. Needs `make clean-all` first if the framework is present. For the phone it only skips building the iPhone slices. |
| `VERSION=1.2.3` | newest `v*` tag | The version shown in About Aegis. |
| `INSTALL_DIR=/path` | `/Applications`, else `~/Applications` | Where `make install` copies the Mac app. |
| `DEVICE="Phone name"` | first connected iPhone | Which phone `make ios-install` uses. |
| `IOS_BUNDLE_PREFIX=com.you.aegis` | kept from last time | The iPhone and watch bundle identifier prefix. The Mac app's is not touched. |
| `TEAM=ABCDE12345` | from your Apple Development certificate | The signing team for the iPhone and watch apps. |
| `SIGN_IDENTITY="Name"` | Apple Development, else Aegis Local Signing, else none | Who signs the Mac app. `SIGN_IDENTITY=-` signs to run locally. |
| `XCODE_APP=/path/Xcode.app` | `/Applications/Xcode.app` | Which Xcode to use when the Command Line Tools are the active developer directory. |
| `DOWNLOADED=/path/Aegis.app` | `~/Downloads/Aegis.app` | The app `make unquarantine` works on. |

**Things that will otherwise surprise you**

- **Why signing matters.** A build signed "to run locally" is a different
  app to macOS every time, so it asks for the microphone again after each
  rebuild. Signed with one certificate, every build is the same app. An
  Apple Development certificate (created by Xcode on the first device Run)
  is used when present; `make signing-identity` is the fallback.
- **One copy at a time.** `make run` opens the copy in `build/`;
  `make install` puts another in Applications. Two copies running at once
  can make the microphone prompt repeat. Quit one.
- **With the tailnet the Mac build is Apple silicon only and needs
  macOS 15.6; the iPhone build needs iOS 18.1.** That is the Tailscale
  library's own minimum.
- **A free Apple ID's phone install stops opening after 7 days.** Run
  `make ios-install` again to renew it.
- **A `go.work` above the checkout, or the Command Line Tools as the
  active developer directory,** are both handled by the scripts; neither
  needs a system change.
- **Plain `xcodegen generate` drops the phone settings.** Use
  `make project` or `make ios-project` instead.

Schemes: **AegisMac** (runs on this Mac with no signing team) and
**AegisIOS** (iPhone and iPad, with the watch app embedded).

From the command line:

```bash
# Package build and core tests (no Xcode project needed)
swift build --package-path Packages/AegisKit
swift test  --package-path Packages/AegisKit

# Mac app
xcodebuild build -project Aegis.xcodeproj -scheme AegisMac \
  -destination 'generic/platform=macOS'

# Avatar renders as PNG files
AEGIS_SNAPSHOT_DIR=out swift test --package-path Packages/AegisKit \
  --filter AvatarSnapshotTests
```

### Wake word

Config > Wake word. With it on, say the phrase and then your request; the
request is sent after about a second and a half of silence, and the words
appear in the conversation as they are recognized. The phrase is "Hey" plus
the assistant's name as the gateway reports it, so it follows the name set
in Conduit; you can set your own, and add alternates separated by commas if
the name is often misheard ("Hey Nova, Hey Novo").

- The microphone stays open while the app is in front. Recognition runs on
  the device and is required to: if the system cannot recognize on-device
  for the current language, wake listening does not start and says why.
- Nothing is sent to the gateway until the phrase is heard.
- Listening pauses while the assistant is speaking, so you cannot interrupt
  it by voice yet.
- Matching forgives "hay"/"hi" for "hey" and one wrong letter in a name of
  four letters or more.

### Kiosk mode

For a wall display with no keyboard or mouse. Turn it on in Config, launch
with `--kiosk`, or on the Mac press Control-Command-K (View menu).

- Mac: full screen with no window frame, menu bar or Dock; the pointer
  hides until moved; the display is kept awake.
- iPad and iPhone: status bar and home indicator hidden; the screen stays
  on. The same app runs on iPad in any orientation.
- No buttons and no message box. Use the wake word to talk to it. Home
  device controls on tiles and the canvas stay usable.
- The canvas window closes by itself five minutes after the agent last drew
  on it.
- To leave: hold the avatar for two seconds (touch or mouse), which opens
  Config, or use the Mac shortcut.

Kiosk mode hides controls; it does not lock the device. On iPad use Guided
Access (Settings > Accessibility) to pin the app. To start it at login on a
Mac, add Aegis to Login Items with kiosk mode already switched on.

Activity pane: the chips under the conversation name the tools in use. For
the detail, open the Activity pane (the bolt in the upper right corner, a tap on the chips,
or Shift-Command-A on the Mac). It lists each request, every tool call with
its arguments, result and duration, and how each turn ended: model, tokens
in and out, share of the context window, and cost. Long entries are folded;
click one to unfold it. On the Mac and iPad it is a third column and the home
screen and canvas make room; on a phone it is a third tab. It shows what the
gateway reports: the model's private reasoning is not sent, so it is not
there. It is hidden in kiosk mode. The log is kept in memory only.

Conversation width: on a wide window (Mac, iPad in landscape) drag the line
between the conversation and the home screen; double-click it to reset. The
home screen and an open canvas re-lay themselves out as it moves. The width
is saved on the device.

### Mac shortcuts

| Keys | Does |
|---|---|
| Tab | Show or hide the canvas (when the agent has drawn one; not while Config is open) |
| Command-T | New thread |
| Shift-Command-] and Shift-Command-[ | Next and previous thread |
| Command-1 to Command-9 | Go to a thread by position |
| Shift-Command-W | Close the thread |
| Command-R | Refresh Display: rebuild the home screen and canvas, fetch images again and ask the gateway for fresh copies. For a bad render or something an animation left behind |
| Command-comma | Config (the gear in the upper right corner) |
| Shift-Command-A | Show or hide the Activity pane (the bolt in the upper right corner) |
| Command-period, Escape | Stop the running turn |
| Escape | With Config or the Gateway or Tailnet sheet open: close it (Config closes without saving) |
| Option-Command-Q | Quit and stop the work in every thread (plain Command-Q leaves it running on the gateway) |
| Command-V, Shift-Command-V | Paste an image into the message |
| Command-plus, Command-minus, Command-0 | Text size |
| Control-Command-K | Kiosk mode |

All of them are in the View and Edit menus.

Text size: Command-plus and Command-minus step through six sizes (85% to
175%) and Command-0 returns to the designed size; on the Mac they are also in
the View menu. The choice is saved on the device. Changing it rebuilds the
interface, so scroll positions reset and unsaved edits in Config are lost;
text being typed in the composer is kept.

Launch arguments: `--demo` fills the app with invented content and makes no
network connection. Add `--demo-home` for the home screen alone,
`--demo-canvas` to open the canvas window, or `--demo-chat` for the
conversation on a narrow layout.

The macOS app is sandboxed with network client, network server (the tailnet
node's loopback listener) and microphone entitlements.

### Version and icon

The version comes from `MARKETING_VERSION` (the Release workflow sets it from
its input) and the build number from `CURRENT_PROJECT_VERSION`. Both show in
the Mac's About Aegis panel and at the bottom of Config on every platform,
and the version is reported to the gateway.

The app icons are the avatar itself. `scripts/make-app-icons.py` builds them
from `design/avatar-source.png`, a render from the app's own avatar code
(`AvatarSnapshotTests`), into each app's `Assets.xcassets`. To change the
icon, replace the source render and run the script (needs Pillow).

### CI and releases

GitHub Actions, all on a macOS runner:

| Workflow | Trigger | What it does |
|---|---|---|
| CI | push, pull request | Builds the package, runs the tests, builds for iOS and watchOS |
| CI, app targets job | manual | Generates the project and builds the Mac, iPhone and watch apps, unsigned |
| Screenshots | manual | Launches the Mac and iPhone (simulator) apps in demo mode; captures go to the `ci-screenshots` branch |
| Generate project | manual | Publishes a generated `Aegis.xcodeproj` to the `ci-project` branch |
| Release | manual, input `version` | Universal Mac build, launch check, zip, pre-release `v<version>` |

To cut a Mac release: Actions > Release > Run workflow, and enter the
version (for example `0.2.0`).

## Gateway setup

Aegis needs the `feat/aegis-surface` branch of Conduit (see
`docs/rich-client.md` there).

1. In Conduit's config, add:

   ```json
   "surface": { "enabled": true },
   "tools":   { "enabled_tools": ["Canvas", "Widget"] },
   "tls":     { "enabled": true }
   ```

   Add `Canvas` and `Widget` to your existing `enabled_tools` list rather
   than replacing it. Run `conduit config accept` and start the gateway.
2. Create a token for the device. It is printed once:

   ```bash
   conduit token create --client-name aegis-mac --role owner
   ```

   An `owner` token sees the home screen and can approve gated actions; an
   `automation` token is confined to its own sessions.
3. Print the gateway's certificate fingerprint: `conduit tls show`.
4. In Aegis, open **Config**, turn the tailnet switch off unless you built
   with it, and enter the address and token:

   | Where Conduit runs | Address |
   |---|---|
   | This Mac | `http://localhost:18789` (no TLS needed) |
   | Another machine | `https://<its name or address>:18790` |

5. On the first `https` connection Aegis shows the certificate's fingerprint.
   Compare it with step 3 and choose **Trust this certificate**. After that
   only that certificate is accepted from this gateway. To trust it ahead of
   time (a kiosk with no keyboard), paste the fingerprint into Config.

Ports: 18789 is Conduit's plain listener, which TLS confines to the gateway
machine itself; 18790 is the TLS listener. Both are configurable in Conduit.

### Over the tailnet

Both ends join your tailnet as their own devices, with the Tailscale client
built in. Nothing is exposed to the internet, and neither machine needs the
Tailscale app. You need a Tailscale account; the free plan is enough.

Needs Aegis 0.11.0 or later on an Apple silicon Mac with macOS 15.6, and a
Conduit binary built with the tailnet.

#### 1. Tailscale admin console (once)

1. Under **DNS**, turn on **MagicDNS** and **HTTPS Certificates**. Conduit
   serves HTTPS with a certificate Tailscale issues for its device name,
   which needs both.
2. Note the tailnet name shown there, of the form `tail1a2b3.ts.net`. The
   gateway's address will be `https://conduit.tail1a2b3.ts.net`.
3. Optional, under **Settings > Keys**: generate an auth key for the
   gateway, so it joins without a login step. One-time use is enough; the
   key is only read on the first start. Leave it untagged unless you plan
   to use `allowed_tags` (see step 2).

#### 2. Conduit

1. Build with the tailnet and deploy as usual:

   ```bash
   make build-full                      # every optional tool plus the tailnet
   # or: make build-custom TOOLS="tailnet"
   ./install.sh
   ```

   The `full` container image already includes it. A binary built without
   it refuses to start when `tailnet.enabled` is set.
2. Add to the gateway's config:

   ```json
   "tailnet": {
     "enabled": true,
     "hostname": "conduit",
     "auth_key": "${TS_AUTHKEY}",
     "allowed_logins": ["owner@example.com"]
   }
   ```

   - `hostname` is the device name on the tailnet, and the first part of
     the address.
   - `auth_key` is expanded from the environment the service starts with.
     Leave the line out to log in by link instead (next step).
   - `allowed_logins` lists the Tailscale accounts whose devices may
     connect. A device that joined with a *tagged* auth key has no account,
     so list its tag under `allowed_tags` instead (`["tag:aegis"]`). With
     both empty, any device your tailnet's access rules allow can reach
     the token check.
   - Add `"only": true` to stop other machines reaching the gateway any
     other way. Tools on the gateway machine itself keep working.
3. Approve the edit and restart:

   ```bash
   conduit config accept
   conduit restart
   ```

4. Without an auth key, the log prints a Tailscale login link on the first
   start. Open it and approve the device. The device's key is then kept
   under `<data_dir>/tailnet`, so later starts need neither key nor link.
5. Check it: the admin console's **Machines** page lists `conduit`, and
   from any other device on the tailnet
   `curl https://conduit.tail1a2b3.ts.net/health` answers. The first
   request can take several seconds while the certificate is issued.

#### 3. Aegis on the Mac

1. Install 0.11.0 or later (see [Install](#install)).
2. Create a token on the gateway if you have none:
   `conduit token create --client-name aegis-mac --role owner`.
3. Open **Config** and set:
   - **Address**: `https://conduit.tail1a2b3.ts.net` (no port).
   - **Token**: the gateway token.
   - **Reach the gateway through the embedded tailnet**: on.
   - **Device name**: what this Mac is called on the tailnet (`aegis` by
     default).
   - **Auth key**: optional. Leave empty to approve in the browser.
4. Connect. With no auth key, the Tailnet panel shows **Approve this
   device**; it opens the Tailscale login page, and the connection carries
   on by itself once you approve. That happens once per device.
5. The tailnet certificate is publicly trusted, so there is no fingerprint
   to compare on this path.

#### If it does not connect

| What you see | Cause |
|---|---|
| Tailnet panel shows a failure reason | The node could not start or join. An expired or used auth key is the usual cause: clear it and approve in the browser. |
| "Approve this device" keeps coming back | The device was removed from the tailnet. Use **Forget this device's tailnet identity**, then connect again. |
| HTTP 403 | The gateway's `allowed_logins`/`allowed_tags` do not cover this device. The Machines page shows which account or tag owns it. |
| HTTP 401 or "unauthorized" | The tailnet part works; the Conduit token is wrong. |
| Times out | The gateway's node is not up (check its log and the Machines page), or your tailnet's access rules do not let this device reach `conduit` on port 443. |
| Certificate error | **HTTPS Certificates** is off for the tailnet, or the address is not the gateway's full tailnet name. |

Changing the device name or control server restarts Aegis's node. If the
Tailscale app already runs on the Mac, the switch can stay off: the same
address works through the system's tailnet, on any Mac Aegis supports.

## Security model

- **Two gates.** A device must be an allowed tailnet peer (WhoIs against
  `allowed_logins`/`allowed_tags`) *and* present a valid Conduit token. Either
  alone is not enough.
- **Secrets** (gateway token, tailnet auth key) are stored in the Keychain,
  this device only, never synced, and are write-only in the UI. The tailnet
  node key is in Application Support, excluded from backups.
- **Certificate pinning.** A gateway's self-signed certificate is trusted by
  its exact fingerprint, shown for comparison before first use. If the
  gateway later presents a different certificate, Aegis stops and says so
  rather than connecting.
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
| Wake word | Phrase matching is unit-tested. Microphone, recognition and end-of-request timing have never been run (CI has no microphone) |
| Kiosk mode, iPad | Seen in captures: Mac full screen, iPad simulator. Display-sleep prevention and the long-press exit not exercised |
| Networking, voice, UI | Compile in CI; UI seen in demo mode only (Mac app, iPhone simulator); networking and voice never run |
| Watch module and iPhone relay | Compile for watchOS and iOS in CI; never run on a watch |
| App targets (`project.yml`) | Build in CI unsigned; the Mac release binary launches in CI. Signing and install on a real iPhone or watch untested |
| TailscaleKit integration | Written against libtailscale `da5e102`; compiled out in CI, never linked |
| WebSocket through the tailnet SOCKS proxy | Unverified; relies on `URLSessionConfiguration.proxyConfigurations` applying to WebSocket tasks |

Unverified on the watch in particular: microphone capture, the file hand-off
to the iPhone, how long iOS lets the relay run in the background, and speech
output.

Gateway speech is requested a sentence or two at a time and played in
order, the next piece being fetched while one plays, so a long reply
starts speaking as soon as its first sentence is synthesized. It is not
byte-level streaming of one audio response: this way it also works with a
speech server that only answers when a whole utterance is done, and it
makes no assumption about the audio format.

The avatar's states are rendered in CI (`avatar-phases.png`); the easing
between them and the event rings are animation and have not been watched.
Reconnect catch-up, stop-if-disconnected and Quit and Stop Work are
unit-tested on both sides and have not been run against a live gateway.

Known gaps: no voice interruption while the assistant speaks, Markdown images are not
loaded, the scene `graph` uses a fixed ring layout, vertical `grow` is ignored (the canvas scrolls, so there is no spare height
to share), and charts have a height ceiling a larger `height` will not
exceed.
