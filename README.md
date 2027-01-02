# Aegis

A native macOS, iOS and watchOS client for [Conduit](https://github.com/jefflaplante/conduit):
text and voice conversation, a canvas the agent draws on, pinned widgets and
home device controls, reached privately over an embedded tailnet.

> **Status: early.** CI builds the package for macOS, iOS and watchOS, and the Mac app, and runs
> the core unit tests. The Mac app and the iPhone app (simulator) have been
> launched in demo mode only. The embedded tailnet has been seen working
> on one iPhone against a live gateway; CI compiles, links and launch-tests
> it on the Mac. Home pages, saved views, household members and synced
> threads (list, paged history, memos, live mirror, approvals) are
> unit-tested and compiled in CI but have not been run against a gateway or
> seen on a device. See [Verification](#verification) and
> [Not yet verified on a device](#not-yet-verified-on-a-device).

- [Aegis Health](#aegis-health): the separate app that keeps training, food and health on the phone
- [Home screen](#home-screen) and [Canvas layout](#canvas-layout): what the agent controls
- [Home devices](#home-devices): lights, locks, the alarm, thermostats, sensors, scenes and scripts
- [Household](#household): members, shared notes and lists, relayed messages
- [Threads](#threads): several conversations, the same on every device, with history, memos, live turns and approvals
- [Install](#install): get it running on a Mac or an iPhone
- [Build](#build): from source, tests, CI and releases
- [Replies, notifications and the menu bar](#replies-notifications-and-the-menu-bar): reply cues, the assistant's notifications, the Mac menu bar
- [Gateway setup](#gateway-setup), including [the tailnet on both ends](#over-the-tailnet)
  and [what each feature needs from the gateway](#what-each-feature-needs-from-the-gateway)
- [Files on this device](#files-on-this-device): the picture cache and the cached home screen, and how to clear them

## What it is

- **One codebase, three apps.** Everything lives in the `AegisShared` and
  `AegisKit` Swift packages; the iOS and watchOS targets are a dozen lines
  each, and the macOS target adds only its menu commands.
- **A drawn interface.** No stock buttons, toggles, pickers, lists, sheets or
  navigation chrome. Controls are drawn and gesture-driven
  (`UI/Controls.swift`), with accessibility traits added back by hand. Two
  platform primitives remain on purpose: the text-editing engine
  (`TextField`/`SecureField` in plain style, so IME, dictation, paste and
  VoiceOver work) and `ScrollView` with hidden indicators. Everything visible
  around them is custom.
- **A home screen you shape by asking.** The app opens on the time and a
  board of tiles: weather, calendar, markets, news and system. The agent
  fills them; the System tile cannot be closed from the app. Ask the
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
- **Home control.** Lights, switches, fans, covers, thermostats, locks, an alarm
  panel and sensors from Conduit's home integration appear as rows on tiles
  and the canvas, with their live state. A tap goes to the gateway, which
  decides; by default locks, covers, thermostats and the alarm ask first, and disarming
  takes a code (see [Home devices](#home-devices)).
- **Live dashboards.** A `metric`, `gauge` or `spark` can be bound to a
  device's reading and follows it as it changes; a spark keeps a line of the
  last 120 changes ([Live values](#live-values)).
- **Scenes and scripts.** A Home Assistant scene or script is one button,
  confirmed first by default ([Scenes and scripts](#scenes-and-scripts)).
- **Reply cues.** A short tone and a flash of the window's edge when the
  assistant replies, different when it is waiting on you; on the Mac the
  menu bar conversation can open by itself
  ([When a reply arrives](#when-a-reply-arrives)).
- **A focus timer.** Focus and breaks by the pomodoro method, in the header,
  the Dynamic Island and the Mac's menu bar ([Focus timer](#focus-timer)).
- **Hybrid voice.** Speech recognition and speech output each run on-device
  or on the gateway, chosen in Configuration. On-device recognition is
  strict: if the system cannot keep audio on the device for the current
  language, it fails rather than falling back to a recognition service.
- **Embedded tailnet.** The app is its own Tailscale node (userspace
  WireGuard via TailscaleKit). No VPN profile, no system VPN slot, and only
  this app's traffic to the gateway uses it. Paired with Conduit's
  `tailnet.only`, the gateway is not reachable from the internet at all.

## Aegis Health

A second app in this repository, for iPhone, iPad and Apple Watch: the
training, food and health log on its own, with everything kept on the device. It has no
server and no account, does not connect to Conduit, and shares no data
with the client above. The three Conduit plugins behind those pages (reps,
fuel and vitals) run inside the app as a Go library, each with its database
on the phone. An optional coach answers questions about them on the owner's
own Anthropic API key.

- **Shared with the client:** the pages, stores, design and watch workout, in
  `AegisShared`. `HostApp` says which app the code runs in. What both apps
  do with training, food and health goes there, screens and settings
  included, and both use it: the widgets are one source folder in two
  targets. `ParityTests` (AegisHealth) fails when one app lacks a shared part.
- **Its own:** `Packages/AegisHealth` (the app, the plugin library and its Go
  source in `Go/`) and `Apps/Health`.
- **Data:** kept out of iCloud backups. Settings > Backup saves everything as
  one `.aegishealth` file and restores from one. A file is checked and opened
  apart before it replaces anything. It is encrypted (`BackupSeal.swift`,
  `BackupKeys.swift`): each file has a random key, kept in the file twice,
  sealed to a key of the device that made it (Secure Enclave, never leaves
  it) and to a recovery key that the owner's passphrase unlocks. So the
  device opens its own files without asking, another one needs the
  passphrase, and a lost passphrase cannot be recovered. Files from before
  that (format 1, plain) still restore.
- **Coach:** off until the owner has read what is sent and pasted a key
  (Settings > Coach). The loop is in Go (`Go/coach*.go`, the Anthropic Go SDK)
  and reads and writes through the plugins' own tools: health categories
  start closed, a routine change can be undone, and a target, phase or
  check-in needs a tap on its card. The key is in the Keychain, conversations
  are on the phone, and neither is in a backup. A supplement label's photo can
  be sent to it from the food log: scaled down, without its metadata, kept as
  a file beside the conversation, and only when the owner presses Send. In the
  simulator,
  `AEGIS_COACH_URL` points it at a stand-in for Anthropic on this Mac.
- **Trainer tools:** the same as the client's
  ([Training other people](#training-other-people)), and the clients are only
  on this device and in its backup file. On an iPad with them on, the app opens
  on the clients: they are in its sidebar, the owner's own pages are below
  them, and a client's conversation with the coach can stand beside the page.
- **Coach for clients:** a switch of its own (Settings > Trainer tools), off
  at first. Each client has conversations of their own, kept in that client's
  folder and deleted with it. Such a conversation runs on a plugin host that
  is opened on a copy of that one client's training (`Go/coach_client.go`),
  with the reps tools only: it has no route to the owner's records, to food or
  health, or to another client, and the owner's coach has none to a client. It
  is told "the client"; the name is taken out of what the trainer types. A
  change it suggests to the program is a card, and a tap on Use it makes the
  next version, which is sent only when the trainer sends it.
- **Microphone:** only while the food log's box listens, with recognition
  required to stay on the phone (`Dictation.swift`); no sound is kept. Refused,
  the box is typed in.
- **Build:** `make plugins` builds the Go library, `make health-sim` the app
  for the simulator, `make health-unsigned` for a phone without signing.
  `make health-build` signs it, which registers its identifiers with your
  developer account.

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

**Refreshing.** Conduit draws a plugin's tiles again when something
changes and every five minutes. To have the page in view drawn now,
press Command-R on the Mac (View > Refresh Tiles) or pull the page down
and let go on an iPhone or iPad. Shift-Command-R on the Mac does every
page. For one tile, choose Refresh in its own menu (right-click it, or
press and hold its heading): its plugin's tiles are drawn again. The gateway runs the plugins' views, sends the tiles that changed,
and the home screen says what came of it for a few seconds: "Refreshed 4
tiles", "Already up to date" (they were drawn within the last 3 seconds),
or how many tiles show an error. Home devices are sent again too. Tiles
the agent fills are not refreshed this way: filling one is a model turn.
It needs a Conduit that lists `surface.refresh.v1`; with an older one the
key and the pull only ask for a fresh copy of the home screen. Not for a
household member, and no pull on a wall display.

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
screen it saw, in a file (see [Files on this device](#files-on-this-device)),
and shows it at launch until the gateway answers; the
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
last hour. On the local network route a LAN badge stands
where the Tailnet badge would be, "LAN unencrypted" when it is plain http. Click the Tailnet badge for this device's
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
Kiosk mode has neither. With a gateway that has `surface.layout.v1` a drag
is the gateway's instead (see [Tile sizes and page layouts](#tile-sizes-and-page-layouts)).

**Pages.** The home screen can have up to 16 pages, side by side, one
in view; for example Home, Energy and House. Until a second page is made
there is one, and the home screen looks exactly as before. The gateway
owns the list: ask the agent to make, rename, reorder or remove pages ("put
the energy tiles on a page of their own", "call page 3 Garden", "move the
calendar to page 2"); it can put a tile on a page by name or by number.
Removing a page moves its tiles to the first page. A tile on no page, and
each built-in tile until it is moved, is on the first page.

- **Moving between pages:** swipe sideways (touch, or two fingers on a
  trackpad), turn the page wheel at the right edge of the tiles (below),
  or use Option-Command-1 to 9 and
  Option-Command-Left and Right on the Mac or with a hardware keyboard
  (plain Command-1 to 9 still select threads). The digit keys reach the
  first nine pages; a page past the ninth is reached from the wheel, the
  Mac's View menu (which lists every page), a swipe or the arrow keys. The
  clock and date stay put;
  only the tiles move, and each page scrolls up and down by itself.
- **The page wheel** (iPhone, iPad and Mac): the page in view is the title
  above the tiles (its number and name; on the Mac a strip of every page is
  there instead, each a click away), and the pages are on a
  wheel that comes out of the thin pill at the right edge of the tiles (of
  the screen on an iPhone or a narrow iPad window; on a wide iPad and the
  Mac the wheel stays inside the home screen's column):
  - **Touch and hold the pill**, then drag up or down without leaving the
    edge. The pages fan out on a wheel; the one level with the pill, in the
    bracket, is the one that opens when you let go, and its name is shown
    large beside it and in the title. Dragging down brings earlier pages
    round, dragging up later ones, with a light tap each time another page
    comes to the bracket. Letting go on the page already in view changes
    nothing.
  - **Tap the pill** to open the wheel and leave it open: tap a page to go
    to it, drag anywhere to turn the wheel when there are more pages than
    it shows at once, and tap outside it or the pill again to close it.
    This is also how VoiceOver uses it: the pill is a button named Pages,
    and the open wheel lists every page in order.
  - The pill can be touched up to about 60 points in from the edge, over
    the right side of the tiles, so a phone case's lip is not in the way.
    A touch there that moves at once is still a scroll or a page swipe; a
    tap or a hold there is the pill's, not the tile's under it.
  - Each page has a symbol read off its id and name (a house for Home, a
    bolt for Energy, a book for Journal, a split flap for the Vestaboard, a
    dollar sign for Portfolio, a thermometer for Environment and so on); a
    page it knows nothing about shows its number.
  - Swiping sideways still turns the page, and so do the keys with a
    hardware keyboard. Opening a page from the wheel goes straight to it
    rather than passing through the pages between. With Reduce Motion the
    wheel fades in and out in place.
  - **On the Mac:** with the pointer over the pill, scroll up or down with
    two fingers: the wheel comes out and turns with them (with a faint tick
    on a Force Touch trackpad as each page comes to the bracket, unless
    Quiet Click is on in System Settings > Trackpad), and lifting them
    opens the page in the bracket, also when the wheel was opened with a
    click. Scrolling sideways there is still a page
    swipe. A mouse's wheel over the pill opens the wheel and turns it a page
    a click; click a page or press Return to open it. Click the pill to
    open it for a click, or click, hold and drag as on a touch screen. With
    the wheel out, Up and Down turn it, Return opens the page in the
    bracket and Escape puts it away.
- **Moving a tile:** right-click a tile on the Mac, or press and hold its
  title on a touch screen, and choose **Move to page**. The tile goes to the
  end of that page at once and goes back if the gateway does not confirm
  it. Built-in tiles can be moved too. Offered with more than one page and a
  live connection, and not in kiosk mode. Dragging a tile onto another
  reorders within a page; a drag does not cross pages.
- **Which page is in view** belongs to the device: the Mac and the phone can
  show different pages, the choice is kept across launches, and if that
  page is removed the first page is shown. Nothing about it is sent to the
  gateway.
- Swiping does not take over device controls: a drag that starts on a
  slider, a thermostat's buttons or any other control in a tile works that
  control, as it does when the page scrolls up and down.
- Kiosk mode shows the strip and pages can be swiped; pages never turn by
  themselves. Pinned widgets (other slots) are shown on the first page.

Pages need a Conduit with home pages (`surface.home.pages.v1`). Against an
older gateway the home screen is one page with no strip, as before.

**Saved views.** The agent can save a canvas by name ("save this as a view
called capacity") and show it again later without laying it out again.
Aegis lists the saved canvas views and opens one instantly:

- **Where:** hold the **Canvas** button in the home screen's header (Mac,
  iPhone and iPad). A tap on it opens the canvas the agent drew; holding it
  opens the saved views, and with no canvas to open a tap does too. Each
  entry is the view's name, its key and its description. On the Mac the views are also in the View menu, and
  Control-Command-1 to 9 open the first nine (plain Command-1 to 9 select
  threads, Option-Command-1 to 9 home pages); with more than nine the rest
  are under **More Views**. The same keys work with a hardware keyboard on
  iPad and iPhone.
- **Opening a view** shows it on the canvas of the thread on screen, with
  the data it had when it was last shown. It runs no agent turn and costs no
  tokens; for fresh numbers, ask the agent ("refresh the capacity view").
  A new thread that has no session on the gateway yet gets one first, as
  when a message is sent there, and the view opens once it exists. Main is
  different: it is the gateway's home session for this user, and the app
  learns its key from the first reply in Main. Until then (first launch,
  or after a token change) a notice asks for a message in Main first and
  nothing is sent. Offline, nothing is sent and a notice says so.
- **Empty list:** the list says to ask the assistant to save a canvas as a
  view; when the saved views are all home tiles or pages, it says that.
- **A view that cannot be opened:** a short line at the bottom of the
  window says why for a few seconds; nothing is added to the conversation.
  Only a view the gateway no longer has (or that is no longer a canvas view)
  leaves the list, and the gateway then sends the current list. Each answer
  is matched to its request by id, so several views can be opened at once.
- Only canvas views are listed here. Tile and page views are put on the
  home screen by the agent. Wall displays (kiosk mode) have no Canvas button,
  menu entries or view keys.

Views need a Conduit with saved views (`surface.views.v1`, wire revision 2,
an owner token). Against an older gateway nothing changes: the Canvas button only
opens the canvas, and there are no menu entries. After every reconnect the list is confirmed again: if
the gateway does not send it right after the home screen, the saved views
and menu entries go away.

Needs a current Conduit `main`, and Aegis 0.2.1 or later. Aegis 0.2.0 does not ask for the
saved home screen and shows its tiles empty against that gateway.

### Tile sizes and page layouts

With a gateway that has `surface.layout.v1` (the agent's Widget tool, a
plugin's view, or a rule the agent keeps on the gateway can set them):

- **A tile that is not stretched.** `width: fixed` keeps a tile to its span
  of columns: the other tiles in its row take the rest, and a row with
  nothing left to widen ends short of the edge. `max_width` holds a tile
  to a number of points the same way.
- **A tile that scrolls inside.** `max_height` holds a tile to a height;
  what is beyond it scrolls inside the tile under its fixed title, faded
  at the edge where it is cut. Without one, a tile of mostly list (a
  `list`, or a stack whose largest part is one) is held to 520 points at
  the standard text size, and any other tile is held to that only when it
  is more than one and a half times as tall. A row is as tall as its
  tallest tile after that. The tile scrolls only when its content is
  taller than it: otherwise a drag on it moves the page. On a phone a tile
  that scrolls is at most 60% of the page's visible height, so the page
  can always be dragged by the rest; on the Mac the wheel over the tile
  scrolls it to its end. `compact: hide` leaves a tile off a phone.
- **Page layouts.** A page can have a hero tile at 50 to 75% of the width
  with the others stacked beside it (`master`), or two to four columns of
  given widths, each tile in the column it names or else in the one with
  the fewest tiles so far (`columns`). Narrower than two tiles side by
  side, such a page is the grid.
- **Your own placement is kept.** A drag of a tile onto another is sent to
  the gateway as the page's new order (and, on a page in columns, the
  column it was dropped into); a move to another page too. The gateway
  keeps them as yours: its rules and the plugins' redraws no longer move
  that tile. It shows at once and goes back if the gateway does not answer.
  **Reset to default** in a tile's menu, and **Reset page layout** under a
  page's tiles or in the page strip's menu (Mac and iPad), give the
  placement back to the rules. This device's own drag order is not used
  then (it stays saved for an older gateway).

## Household

Conduit can serve a household: the owner invites members (`conduit member
invite <name>`), each with a member token of their own. Aegis works for
both, and for a gateway or install without members nothing changes.

### Opening an invite

The invite is a QR code and the same as a link (`aegis://invite?…`). With
Aegis installed, point the camera at the code, open the link, or paste it in
**Config > Gateway > Invite**. Aegis shows the server's address, and what it
would leave if it is connected already, and sends nothing before **Connect**.
Then it exchanges the invite's one-use code for a token of this device's own
(`POST /api/invite`, Conduit's docs/rich-client.md "Invites") and connects.

- The link names the server's certificate; a server with another one is sent
  nothing. Redirects are not followed, and a plain `http` address is refused
  outside a tailnet.
- A used, expired or withdrawn invite says so. Nothing changes on the device
  until there is a token.
- The demo opens no invites: quit it first.

### Signed in as a member

Once an install has members, Conduit's first frame (`gateway_info`) says
who the connection acts for (`principal`) and, for a member, which owner
features they may use (`features`). On a member's connection a badge
beside the status badges says **Signed in as Ana** (the name the owner
gave them; "a household member" without one). The owner sees no badge.

The app reads `gateway_info` before it greets the gateway, so a member's
`client_hello` declares only what a member may use: no tools or node types
of this app's, and the home screen, its pages, saved views, home devices
and the household space only when the features say so.
Everything a member cannot use is hidden rather than shown and refused:

| Affordance | Owner (or no `principal`) | Member |
|---|---|---|
| Home screen | as before | `features.home_screen` |
| Home pages (strip, Option-Command keys, Move to page) | with gateway pages | `features.home_pages`, their own |
| Saved views (Views, Control-Command keys) | when listed | `features.saved_views`, their own |
| Home devices (`entities`) | as before | `features.entities` |
| Attaching images (+, drop, paste) | as before | `features.media_upload` |
| Gateway speech in Config | as before | `features.voice` |
| Tools and node types this app offers the agent | declared | not declared |
| Household notes and lists | when the gateway lists them | `features.shared_space`, when listed |
| Relayed messages | when the gateway lists the household | `features.relay` |
| Training (icon, tab, settings, widget) | as before | `reps` in `plugins` |
| Food log (button, menu, quick action, reminders, widgets) | as before | `fuel` in `plugins` |
| Health sync and lab results in Config | as before | `vitals` in `plugins` |

The gateway enforces all of this; the app only avoids buttons that would
be refused. Missing features mean none (a member whose frame has no
`features` gets the conversation only). A current gateway sends
`gateway_info` again when the owner changes a member's features: the
app adopts it at once and, when what it would declare in the hello has
changed, reconnects by itself. With an older gateway a change shows after
the next reconnect, except the home screen, which the gateway empties at
once. Gateway speech set in Config falls back to the device on a
connection without `voice`; the setting itself is kept for when the
role changes back.

`gateway_info.plugins` names the plugins on the gateway that keep records
for this member; missing or empty means none. Without a plugin its part of the app is put away:
nothing is offered, its widgets show no figures, no reminder is pending,
and no upload is tried. A new address or token uploads nothing until the
gateway has said whose it is. What is already stored on the device is
neither deleted nor changed; it is back, and goes on syncing, once the
person it belongs to is signed in.

**Training, food and health records belong to a person, not to the
phone.** A person is a principal on a gateway (`RecordsPerson` in
AegisCore), learned from `gateway_info` and never guessed. Each has their
own training and food stores, their own queue of records still to send,
and their own switches and positions in Apple Health, all off or empty at
first. Signing in as someone else closes one person's and opens the
other's, and the widgets, reminders, Live Activity and the watch's workout
go with them. A tap on a widget or a reminder is logged to the person it
was drawn for, whoever is signed in when it lands. A workout left running
is paused and waits for its person.

- What the device held before it told people apart is the owner's. It is
  not moved or converted, so nothing is sent twice and an older Aegis
  finds it where it left it. Everyone else's is under `People/` in the
  same Application Support folder.
- With a new address or token, Training, food and Health stay hidden and
  nothing is sent until the gateway has said who it is for. Every upload
  names its person (`X-Conduit-Principal`), so the gateway can refuse it.
- Signing out keeps the last person's records in place; it never shows the
  owner's instead.
- A gateway that names itself (`gateway_info.gateway_id`) is known again
  under another address. The owner of a second gateway has records apart
  from the first's. With gateways that do not name themselves, the owner's
  records follow the owner to any address, as before.
- Apple Health is the phone's own. A member who switches Health sync on
  sends what this phone's Health holds, so it belongs on their own phone.

**Each gateway and token keeps its own state.** Threads and their
sessions, the cached home screen and its arrangement, shared tiles closed
on the device and the last known access are saved per identity: the
gateway address with the token, kept as a digest from which the token
cannot be read back. Entering another token shows that identity's own
(possibly empty) threads and home screen; going back restores the first.
Transcripts, images, saved views, the household and device state are held
in memory and are dropped on any change of address or token. The cached
home screen and the pictures fetched from the gateway are also kept in
files, per identity (see [Files on this device](#files-on-this-device)). What was
saved before this version moves to the identity in use at the first
launch, once. A member's last access is applied at launch, so their cached
home is drawn with member rules before the gateway answers.

The owner's state follows the owner. A new owner token, or a new address
for the same gateway (plain to TLS, a host name to a tailnet name), is a
new identity, but when the gateway says the new identity is the owner (or
says nothing about members, as an older gateway does) and it has no
threads of its own yet, the threads, their sessions and the home screen
and its arrangement of the last identity this device used as the owner
are copied to it once, and the app reconnects. The earlier copy stays.
Nothing is ever copied to or from a member's identity, so a member token
on the owner's device starts empty, and the owner's threads come back
after it. A session the new gateway does not know is refused and the
thread starts a new one, as for any session the gateway has dropped.

### A member's home screen

With `features.home_screen` a member has a home screen of their own: the
tiles their assistant puts there and the tiles the owner shares. It has
one page and none of the built-in placeholder tiles (Weather, Calendar and
so on appear only when the member's assistant fills them).

- A tile the owner shares (an id starting `shared.`, sent with
  `"shared": true`) has a **shared** mark in its corner. Its buttons are
  disabled and its checklists cannot be ticked, but the devices on it that
  the owner granted still work: a member switches and dims them as on the
  owner's tiles. Any other device comes as a plain "Unavailable" line.
- A tile drawn by one of the owner's plugins (`shared.plugin.…`, which the
  owner's Conduit config shares) is the same: granted devices work, and
  there are no buttons, sliders, swipes, menus or sheets, because the
  gateway sends none.
- Closing a shared tile hides it on this device only, as the gateway
  asks, with Undo for a few seconds; it comes back when the owner changes
  it. The member's own tiles close as the owner's do.
- If the gateway refuses something as read-only, a short line says so,
  on the tile when the gateway names it (otherwise at the bottom of the
  window); nothing goes into the conversation.
- When the owner switches the member's home off, or a guest's access
  expires, the gateway sends an empty home and the screen clears. Without
  `features.home_screen` the home area says that the home screen is not
  turned on, and the conversation works as usual.

### Household notes and lists

Conduit's household space holds notes and lists people share on purpose
(by asking their assistant). When the gateway offers it (`shared.v1`),
**Household** appears in the home screen's header beside Views, and
Shift-Command-H opens it (also with a hardware keyboard on iPad and
iPhone). It is laid over the window like the gateway details and closes
with Escape or a click outside.

- **The list:** every note and list shared with you, with its title, who
  wrote it, when it last changed, a preview of a note and the number of
  entries in a list. A pinned item says so.
- **Reading:** tap an item to open it: a note's whole text, or a list's
  entries with their ticks, and who it is shared with. Lists are read-only
  here; ask the assistant to add or tick entries.
- **Deleting:** an item you may change (your own; the owner: any item the
  owner can see) has **Delete**, which asks once more before it sends
  anything.
- **Live:** when someone changes an item the list is fetched again, and an
  open item too; a deleted item, or one no longer shared with you, goes
  away with a short note.
- **Empty:** it says to ask the assistant to add a note or a list.
- **Plain text only.** Everything here was written by someone in the
  household, so it is drawn as plain text: no Markdown, no links that
  open, no HTML. Invisible formatting characters are removed.

As with saved views, the list is confirmed again after every reconnect:
if the gateway does not send it right after the hello, Household goes
away. An older gateway, or a member whose sharing is off, never shows it.

### Relayed messages

Someone in the household can ask their assistant to pass you a message
(Conduit's Relay; they confirm the exact text first). It arrives as a
notice at the top of the window, **Message from Ana via Rex**, with the
text exactly as they confirmed it. It is never added to a conversation,
never read to the assistant and never answered automatically.

- Close it, or open Household, where **Messages** keeps this session's
  notices (the newest 20, in memory only; the assistant can read older
  ones with Relay `inbox`).
- **Mute sender** asks the gateway to stop that person's messages to you
  (kept on the gateway); **Unmute sender** lets them through again. A
  current gateway sends the list of muted senders (`relay_mutes`), from
  any device, and Household shows it under **Muted senders** with Unmute.
  An older gateway does not: the button then shows what was changed from
  this device since the app started, and Household says the assistant can
  list and unmute.
- When the app is not in front, a system notification says only **Message
  from Ana**; the text is shown in the app, never on the lock screen or
  read out by VoiceOver's announcement. A relay never brings up the
  notification permission prompt: if notifications were not allowed
  already, the message is shown in the app only.
- A wall display (kiosk mode) shows no notices and has no Household entry.

**Demo:** `--demo` adds an invented household (four items, one message);
`--demo-member` shows the app as a member sees it (a badge, a member home
screen with one shared tile, no Views or pages, no image attachments), and
`--demo-household` opens Household.

Needs a Conduit with members (`gateway_info.principal`, phases 1 to 4) for
the member parts and `shared.v1` (phase 3) for Household.

### The watch for a member

The watch asks through the iPhone's connection, so on a member's iPhone it
is the member's assistant and conversation, with their own sessions. It
shows no home screen, household or relayed messages, as for the owner.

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

Needs a current Conduit `main` with images (`media: true` in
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
- A thread that waits on you (an approval to answer, or an unread reply
  that ends with a question) has its chip's edge lit in amber, and the bar
  scrolls to bring that chip into view. Opening the thread, or answering
  the approval, clears it.
- With more threads than the bar has room for, the chips show numbers
  instead of titles, as the home pages do; the thread on screen keeps its
  title. Past that the bar scrolls.
- **On an iPhone or iPad**, a tap on the conversation puts the keyboard
  away to leave more room for reading, as does dragging the conversation
  down into the keyboard. A tap in the message box brings it back.
- **Copying across messages**: text in the conversation selects inside
  one paragraph at a time. To select from one message into another, open
  the **/** menu and choose **select text**: the conversation is shown as
  one text, where a selection can run across any number of messages
  (**Copy all** takes the lot). **Done** goes back.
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

Needs a current Conduit `main`.

### Notifications on the iPhone

When the gateway has an Apple push key (Conduit's `docs/push.md`), the
iPhone app registers with it after it connects, asks once for permission
to show notifications, and from then on is told when an approval waits, a
question needs an answer, a reply finished while no Aegis of yours was in
front (after 30 seconds), a queued device call is waiting, or someone in
the household relayed a message, or when a reminder is due. Apart from a
reminder, nothing comes while an Aegis of yours is
open in front, on any device: every app tells the gateway when it comes to
the front and when it leaves (the Mac too, which registers no token of its
own). The watch shows the phone's notifications.

A notification says only what kind of thing waits ("Approval needed",
"Reply ready"); the words are the app's own and no conversation text goes
through Apple. Tapping it opens Aegis on the thread it is about: the app
asks the gateway, over its own connection, which thread that was. An
approval that is answered elsewhere replaces its notification with
"Approval settled".

Config > Notifications says how it stands on this device and has a button
that sends a test notification. Household members have the same on
their own iPhones, about their own chats; guests do not. A gateway
without a push key offers none of this and the app asks for nothing.

### The same threads on every device

With a Conduit that keeps thread lists (`threads.v1`), the gateway holds
the list, so the Mac and the iPhone (and every other device signed in as
the same person, owner or household member) show the same threads in the
same order, and a conversation started on one can be picked up on another.
An older gateway never answers `threads.v1`, and Aegis then keeps its own
list exactly as described above.

- **Main is shared.** Every device's Main is the same conversation. A
  `/topic` or `/home` typed on one device moves Main on all of them, and
  the others switch to the new conversation.
- **New, rename, reorder, keep.** **+** makes a thread on every device. A
  thread is still named after the first thing said in it, unless someone
  named it: a name you give (right-click or long-press the thread, then
  Rename) always wins. The same menu moves a thread left or right and
  marks it **Keep Forever**. Command-1 to 9 still select threads in list
  order. Up to 24 threads are open at once; past that the gateway says to
  archive one first.
- **Closing a thread archives it** (Archive Thread, Shift-Command-W, on the
  Mac). It leaves the list on every device and any work running in it
  stops (Aegis asks first when work is running, maybe on another device).
  The notice that follows has **Undo**, which puts it back in its place
  with what you were writing. Archiving deletes nothing; what happens
  later is the retention setting below.
- **When a thread leaves the list elsewhere** (archived on another device,
  deleted or expired on the gateway), what you were writing in it here
  moves to Main's message box, and the notice offers Unarchive. A message
  sent to a thread that turns out to be archived is not lost either: it
  comes back to the message box with the same offer. Right after
  connecting, messages to synced threads other than Main wait until the
  gateway's list has arrived, then go; messages to Main and slash
  commands (such as `/stop`) are never held.
- **History, paged.** A thread opened on a device that has not shown it
  yet loads its newest messages from the gateway; **Earlier messages** at
  the top reads the page before. After a reconnect, after a turn here,
  and when another device writes in a thread you have open, what was
  written since is read; after a long time away (more than two pages of
  it) the newest page replaces the transcript instead. Reading far back
  drops the newest lines (**Newest messages** at the bottom brings them
  back). A message you send waits to be confirmed only once the gateway
  has taken it; one that failed or was refused keeps its place. A
  `/reset` or a compaction (here or elsewhere) replaces the transcript;
  a compaction summary is marked *Earlier messages were summarised*. A
  very long message arrives cut, with **Show full message**. Pictures sent
  with a message are fetched from the gateway. Transcripts are kept in
  memory only (at most a few hundred lines per thread) and belong to the
  sign-in they were read with.
- **Reordering threads**: press and hold a thread's chip, then drag it
  along the bar (iOS 18 and later, and the Mac). Held and let go without
  moving, the chip opens its menu, which also has Move Left and Move Right.
- **Archived threads**: the ARCHIVED button at the end of the thread bar.
  Newest first, with when each was archived, when it was last active, how
  many messages it has and what happens to it: *Expires* (date), *Kept*,
  *Kept forever* (retention is forever) or *Waiting for summary* (past its
  time; the gateway deletes nothing until a summary of it can be kept).
  Search finds archived threads by title and by what was said in them.
  Open one to read it (read-only, paged like an open thread), keep it, or
  **Unarchive** it (also on each row): it goes back to the end of the list
  on every device and opens with its history. A thread the gateway
  archived itself (an extra home session on upgrade) shows *Kept
  (archived automatically)*. With a gateway that writes memos, each row
  also says where its memo stands (*Memo ready*, *Summarising*, *Memo
  waiting* and why) and when it may be deleted, and a **Memos** tab lists
  and searches the memos, including those of threads already deleted. A
  memo written by a model is labelled as a model's summary: it may be
  incomplete or wrong.
- **Retention**: Configuration > Archived threads sets how long archived
  threads are kept (7, 30, 90, 180 or 365 days, or forever). It is stored
  on the gateway, applies to every device at once and changes on the
  others while they are open. A household may allow its members less.
  The gateway never deletes a thread's messages before a memo of it is
  kept; until it can, a thread past its time shows *Waiting for summary*.
  Whether the gateway deletes at all is the owner's choice in its
  configuration (off by default); Configuration shows that mode and any
  suspension (a clock in doubt) but cannot change it.
- **When another device works in a thread**, its dot pulses here too, and
  when the turn ends a thread you have open reads what was written. With
  a gateway that streams turns to every device (`threads.live.v1`), the
  other device's reply streams here as it is written: its question first,
  then the reply with its tool activity, and a line saying which device it
  runs on. It is never spoken aloud, never takes the focus and never
  counts as a reply to this device; a thread not on screen gets its
  unread dot when it ends. Opening a thread while a turn runs there shows
  it from its start (or says the start is missing, until it ends).
- **Adding, interrupting, stopping** (with `threads.live.v1`). A message
  sent while a turn runs, here or on another device, is added to that turn
  (or waits behind it);
  the line says *Added to the running turn*, *Waiting for the running
  turn* or *Dropped* if a stop removed it. A message another device added
  appears in place. A question from the watch or said aloud that is added
  to a turn running elsewhere gets that turn's reply (relayed to the
  watch, or spoken); if a stop drops it, the watch says so at once.
  **Interrupt and send**, above the message box and away from Send, stops
  the running turn and sends the message as the next one (offered only
  for a message: not with an empty message box, a slash command or an
  approval answer, which always go as themselves). Stop stops a turn
  whichever device started it. The **Stop** button and **Interrupt and
  send** ask first when the turn runs on another device, since its
  unfinished reply and pending approvals are dropped. A typed `/stop` does
  not ask. Escape, Command-period (View > Stop) and the menu bar's Stop
  item act only on a turn this device started. The other devices say which app stopped a turn (*Stopped on
  aegis-macos* or *aegis-ios*: the name is the app's, so two Macs read the
  same). A turn this device started that is still running after a
  reconnect streams here again and is spoken and relayed to the watch as
  before; if it does not come back, the answer is read from history, and
  the watch is told within about a minute if there is none.
- **Waiting** (with `turn.wait.v1`). When the gateway's model takes only so
  many requests at once, a turn that has to wait says so: a line above the
  message box and the status beside the avatar read *Waiting for the model:
  2 ahead of you*, *Waiting for your other conversation to finish*, *The
  model server is busy; trying again* or *The model is still loading*. Never
  who is ahead. After half a minute it adds that you can stop. Another
  thread's chip has a still, dim dot. VoiceOver announces the start of a
  wait; a question you spoke gets one short spoken note; the watch shows it
  and keeps waiting instead of giving up.
- **Approvals** (with `threads.live.v1`) asked for by a turn show as a
  card on every device with the thread open: **Approve** or **Deny** (buttons you can reach with
  Tab, never Return in the message box), then *Approved on …, running…*
  while the action runs, and how it ended (approved, denied, expired, or
  *Cancelled: the turn was stopped*) with the gateway's result on the
  card. An answer that comes second says *Already answered*. A prompt the
  gateway shortened offers Deny only: approve it on the device that
  started it. A card that is done leaves after 20 seconds (or with
  Close); one waiting for an answer never does, and past three a thread
  shows *+k more*. After a reconnect the cards stay answerable (the
  gateway takes an answer from any live connection of the sign-in).
  Typing `yes CODE` or `no CODE` works as before, and is the only way
  without `threads.live.v1`. The watch never approves: a question from the
  watch that reads as an approval answer (`yes CODE`) is not sent. Cards belong to
  the sign-in that saw them.
- **Upgrading.** The first time a gateway keeps threads for this device's
  sign-in, Aegis hands it the threads it kept on its own. The gateway may
  already have chosen another device's Main as the shared one; this
  device's earlier Main is then a thread called *Main (aegis-macos)* (or
  *aegis-ios*), and Aegis says so. A thread the gateway does not take is
  kept on this device, marked LOCAL, with a line saying why (this
  device's own Main always is); when the reason may go away (too many
  open threads, a storage error) it is offered again at the next
  connection. One archived meanwhile on another device is under Archived
  threads. Until the gateway answers after a launch, the list saved on
  the device is shown. If the gateway stops keeping threads (rolled back),
  Aegis keeps its own list again, says so, and offers anything made
  meanwhile when the gateway keeps threads again.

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
| Stop a running turn | The **Stop** button, Escape, Command-period, `/stop`, or say "stop". Escape, Command-period and "stop" said aloud act only on a turn this device started; the Stop button asks first for one running on another device, `/stop` does not |
| Steer a running turn | Just send another message while it works |

These are Conduit's own slash commands, the same ones Telegram and the TUI
use; Aegis sends them as chat text. A message sent while a turn is running
is offered to that turn at its next step (the gateway answers "Got it",
then "Folded into the current request"), or runs right after it.

The model list, the command list and the context meter need a current
Conduit `main` (`session.info.v1`). Against an older gateway the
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

### Weather icons

An `icon` node draws a weather symbol by name (`clear-day`, `rain`,
`thunderstorm`, `snow`, ... 28 in all, day and night forms where they
differ) in its natural colors, or in one color when the agent sets a tone.
A `metric` and the pairs of a `kv` take `icon` too. The agent picks the
name; the artwork is the system's symbols.

### To-do lists

A `checklist` node is a list with a checkbox per item. On a home tile you
tick items off yourself: the box changes at once, the gateway records it
without involving the agent, and every device showing the home screen
follows. The agent writes the list and reads it back when it next updates
the tile. On the canvas a checklist is shown but cannot be ticked.

### Rings, spans and range charts

Three things Conduit added for health pages, which any scene may use.
Aegis says it draws them by declaring `surface.health.v1`; without that
the gateway sends gauges, key and value pairs and line charts instead.

- **`rings`**: one to three concentric rings, outermost first, each a
  value against its goal, with a legend beside them ("394 of 600 kcal").
  A ring past its goal goes round a second time as a thin bright line,
  and stops at twice the goal. `size` `s` draws a small dial with no
  legend.
- **`spans`**: stretches of time on up to six labelled lanes, such as a
  night's sleep stages. A span that runs past the axis is cut to it, and
  one too short to see is still drawn as a sliver. The `ticks` are spread
  evenly under the axis, the first at its start and the last at its end.
  Nothing in it can be tapped.
- **`chart`** with `kind` `range`: one bar per point from its low to its
  high, and a dot at the middle value where the series gives one.
- **`reference`** on a chart of any kind: a dashed line across it at that
  value, with its label under the chart.

VoiceOver reads the rings as figures and percentages, the lanes as the
time on each, and a chart's reference with its value.

### Split-flap boards

A `flapboard` node is a split-flap message board: a dark housing and a grid
of flaps, up to 6 rows of 22. The gateway sends the character code of every
flap, so the app draws exactly what the board shows. When the codes change,
each flap that differs steps up through the characters, one about every
55 ms, wrapping after the last, until it shows its new one; flaps stop
independently, so a short change settles quickly and a long one rattles on.

- A board flips only where you can see it. A change that arrives while its
  home page is scrolled away, or the window is out of view, flips when you
  next look. The first time a board appears it flips in from blank.
- With Reduce Motion the board cross-fades to its new state instead.
- Each step makes a soft clack, a few at once at most. The speaker in the
  header of a tile with a board on it turns the sound off and on, as does
  **Config > Split-flap boards**; the setting is this device's. The sound
  mixes with other audio and never interrupts it, an iPhone or iPad set to
  silent stays silent, and there is none for a board you cannot see or
  under Reduce Motion. The clack is made in the app; no sound file ships.
- The app declares `surface.flap.v1`. A gateway that does not know the
  capability never sends the node.

- A board with a `compose` field is one to write on. The board is laid out
  again from what you type and flips to it. The row under the field has a
  key for each color flap and the heart (each adds its code, such as
  `{red}` or `<3`, to the end of the text), Left and Center, and how many
  flaps the message uses. A message with more lines than the board has
  rows reads "Too long" and the buttons that send text switch off. The
  layout is the plugin's own rules, ported and checked against the
  plugin's test vectors (`Tests/AegisCoreTests/Fixtures/wrap_vectors.json`);
  the plugin still lays the message out itself, and when it refuses one
  its reason shows under the field. What you type is kept on this device
  until the plugin's draft changes.
- A button, a row action or a compose button with a `form` opens a sheet
  first: a time picker, chips for a choice, a field for text. Its button
  stays off until every field holds a value. A form with a kind of field
  this build does not know is not offered.

A plain list row (one in a list with no journal bullets) whose `tap` names an action runs it on a tap anywhere on the row: the board plugin's switches are such rows.

`--demo --demo-page=7` shows the Board page with invented content: a board going through three messages, and the board plugin's Compose, Up next, assistant limits and History tiles. In the demo's Compose tile Send writes what was typed on the demo board, Save adds it to the saved messages under the field and Schedule adds it to Up next, all on this device only.

### Sliders, playheads and round buttons

Three things Conduit added for a music page, which any plugin's tile or
sheet may use. Aegis says it draws them by declaring `surface.media.v1`;
without that the gateway sends minus and plus buttons, a still bar and
plain labelled buttons instead.

- **`slider`**: a number set by dragging, on the thin line the home
  devices' sliders use, with the value beside it in the mono face. `tone`
  colours it (`accent` for something that is playing, `muted` for one that
  is not). The value follows the drag on this device and is sent once, when
  you let go, as `surface_slider` (`widget_id`, `node_id`, `value`,
  `request_id`); the gateway runs the node's `plugin` call and answers as
  it does for a plugin's button (`surface_ack`, or an `error_response`
  whose text shows on the tile). What you set stays shown until the tile
  is drawn again; a value that was refused or capped goes back to what the
  tile says. Let go again before the answer and the newer value is sent
  when it arrives, so the last one wins. VoiceOver reads the `label` and
  steps the value by a twentieth of the range. A drag up or down that
  starts on a slider still scrolls the page. On a tile shared with a
  household member the slider is drawn and cannot be moved.
- **`playhead` on `progress`**: the bar becomes a thin line with the time
  gone by under its left end and the time left under its right
  (`1:48`, `−2:07`). While `playing`, the position is worked out again once
  a second from `position_ms` and the time since `as_of`, never past
  `duration_ms`; an `as_of` ahead of this device's clock counts as now.
  Nothing is worked out for a bar on a page that is not in view, in a
  window that cannot be seen or while the app is in the background. A
  `progress` without `playhead` is drawn as before.
- **`icon` and `style: "round"` on `action`**: a round button, 52 points
  across, that shows only a symbol; `on` fills it (the pause button of a
  row). Its `label` is what VoiceOver reads and what the pointer shows.
  A row of nothing but round buttons sits in the middle of its tile. The
  icons are `play`, `pause`, `stop`, `next`, `previous`, `heart`,
  `heart-fill`, `playlist-add`, `speaker`, `speaker-mute`, `shuffle`,
  `move`, `group`, `plus` and `minus`. An `icon` on a button that is not
  round is drawn before its label; a round button whose icon this build
  does not know is the plain labelled button.

`--demo --demo-page=8` shows the Music page with invented content: Now
playing, Rooms, Up next, For you, Recently and the assistant's limits, as
a music plugin draws them, and the demo's Home page has the compact Now
playing tile. Sliders moved in the demo keep their value on this device
only, and the invented track starts again when it ends.

### Tile details, thumbnails and compact charts

More that Conduit added so a page of tiles reads like a designed page.
Aegis says it draws all of it by declaring `surface.rich.v1`; without that
the gateway sends the nearest thing an older client draws.

- **A tile's `detail`**: a short line at the right of the tile's header,
  before the "updated" time and quieter than the title ("2 rooms"). A
  sheet shows its own beside its title.
- **The size of a sheet of details** (a row's details, a plugin's sheet) is
  one rule, `DetailSheetSize`: 90% of the window's width, up to 1800 points,
  and 95% of its height. What needs less height gets a sheet as tall as
  itself. On a phone it takes the width. `--demo --demo-sheet` opens an
  invented mail, `--demo-sheet=short` one with three rows, `=recipe` and
  `=cook` a recipe.
- **A list row's `image`**: a square thumbnail, 40 points, before the
  title. It is the picture the gateway stored (`media`), fetched and
  decoded as a scene's `image` is; a row whose picture the gateway could
  not store has none and is otherwise unchanged.
- **A list row's `lead`**: a few characters in a column of their own before
  the thumbnail and the title (a time). Every row of the list keeps the
  width of the longest, so the titles line up.
- **A list row's `value` and `value_detail`**: a figure at the far end of
  the row over a quieter line ("420 kcal" over "18 g P"), with the row's
  `meta` above them when it has one. VoiceOver reads the lead before the
  title and the value after the meta.
- **`image` on `action`**: the button is drawn as that picture, square
  and as wide as its place, with its label under it on at most two
  lines: a cover to tap. The whole card is the button, and it runs its
  tool, opens its sheet or asks its `confirm` as a plain one does. A
  button whose picture the gateway could not store is drawn plain.
- **`sheet` on `action`**: the button opens one of its plugin's sheets, as
  a row with `sheet` does. Aegis sends `surface_sheet_open` with the
  button's `action_id` and no `node_id` or `item_id`, and the answer is
  the same `surface_sheet`. `tone: "accent"` fills the button in; any
  other is outlined. On a tile shared with a household member, or against
  a gateway that opens no sheets from buttons, the button is drawn and
  does nothing.
- **`style: "chip"` on `text`**: a small boxed label in capitals, outlined
  in the node's tone; without a tone it is quiet.
- **Action icons on an `icon` node**: `speaker`, `speaker-mute`, `play`
  and the rest of a button's icons, as well as the weather symbols, in the
  node's tone and size.
- **Food and training symbols**: `flame`, `fork`, `drop`, `cup`, `pill`,
  `scale`, `target`, `calendar`, `dumbbell`, `trophy`, `timer`,
  `chart-up`, `bolt` and `leaf`. One table (`RichIcon.symbol`) is read
  wherever a scene names an icon: the `icon` node, a `metric`'s `icon`, a
  `kv` pair's `icon` and a list row's `icon` (which keeps the list's own
  names too), so the weather and action names work in all four places as
  well.
- **Tones on icons and figures**: an `icon` node, and a symbol beside a
  `metric` or a `kv` pair, is drawn in the tone of its node or pair
  (accent beside a metric or pair without one); a weather symbol beside
  a reading keeps its own colours. A `metric`'s value is drawn in its
  tone. A list row's `tone` colours its icon and its `value`, so rows of
  protein, carbohydrate and fat can each have their colour.
- **`center` on a ring `gauge`**: `value` large and `label` small under
  it inside the ring, in place of the number.
- **`chart`**: `kind: "dots"` draws a dot a point; a series' own `kind`
  (`line`, `area`, `bar`, `dots`) draws that series its own way over the
  chart's, with lines and dots through the middle of the bars' slots;
  `highlight` is the index of the one point drawn in full colour, the
  others stepping back; `axis: false` leaves out the axis labels and the
  grid (the chart is then a small one), `legend: false` the legend. A
  `range` chart takes no series kinds.
- **`tone` on `progress`** colours the bar, with or without a `playhead`.

A plugin's tile may also name a `column` (1 to 4). On a page that holds
only that plugin's tiles, when every tile names one and the pane is wide
enough for the highest column at the usual tile width, the page is drawn
as columns of stacked tiles instead of rows: the Music page shows now
playing over recently played, the rooms, and what is next over For you.
A pane with room for two columns but not three folds them: the column
that does not fit goes under the stack with the fewest tiles. A phone
keeps its one column (`HomeBoard.columnStacks`, `HomePageLayout`).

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

## Home devices

Conduit can show and switch the devices in a home: lights, switches and
plugs, fans, blinds and garage doors, thermostats, locks, an alarm panel,
sensors, and Home Assistant scenes and scripts. The agent puts a device on
a home tile or the canvas as an `entity` node, and Aegis draws it as a row
you can tap. The same devices can also feed a `metric`, `gauge` or `spark`
([Live values](#live-values)). Setting up the gateway side:
[Gateway setup](#gateway-setup).

### What a row shows

```json
{"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "show": "auto"}
```

A row is a symbol, a name, a state line and a control. The name is the
node's `label`, else Conduit's name for the device, else its id. Under the
name, when there is something to say:

- **Conduit's name for the device**, when the `label` differs from it
  ("Ceiling" over "Kitchen ceiling"). The assistant writes labels; Conduit
  names devices. Showing both means a label cannot hide which device a
  control operates. VoiceOver reads both.
- **The area**, when Conduit knows it ("Kitchen", or "Kitchen ceiling ·
  Kitchen" after Conduit's name).
- **When a scene or script last ran** ("ran 5 min ago"), redrawn every 30
  seconds.

`show` picks the control: `auto` (the default), `toggle`, `slider`, `value`
(a readout, no control) or `buttons`. A value this build does not know reads
as `auto`. A node whose `entity` is missing or not a valid id draws "no such
device" and takes no input. An address (`href`) on a device row, or on
anything that contains one, is ignored, so a tap on a control never also
opens a link.

### Icon, style and controls

Three more properties, all optional (home contract v1.8). A value this
build does not know reads as absent.

```json
{"type": "entity", "entity": "light.reading_lamp", "icon": "sofa", "style": "tile", "control": "default"}
```

- **`icon`** replaces the automatic symbol with one of: bulb, pendant, plug,
  cup, tv, speaker, sofa, bed, car, garage, door, lock, shield, thermo, fan,
  blinds, drop, bolt, washer, tree, gauge, sparkles, play. The colour still
  follows the device's state.
- **`style`** is how much room the device takes:
  - `rows`: the full row described above.
  - `dense`: one line with the name, the state and a small control. A light
    or fan with a level is its own slider: drag along the line, and the
    handle on its bottom edge follows.
  - `tile`: a square with the symbol, the state and the name, lit while the
    device is on, with a level bar. A tap does the device's main action;
    press and hold opens a card with all its controls. Put tiles in a grid.
  - `pill`: a chip with the symbol, a short name and the value. A tap does
    the main action; press and hold opens the card when the device has more
    than one thing to set. A sensor does nothing. Pills in a horizontal
    stack wrap onto more lines.
  - `auto` (the default): Aegis picks `rows`, `dense` or `pill` from the
    room the node gets (its width, its container's height when the scene
    fixes one, and how many devices share the container). A touch screen
    keeps full-size controls, so the same room gives a shorter style there
    than with a pointer. Never a tile.
- **`control`** picks the controls of a full row. `default`: a light or fan
  row is its own level slider (drag anywhere along the row; the line and
  handle under it show the level), a thermostat is a scale from its lowest to
  its highest setting with a tick at the room's temperature and a handle at
  the target, and a cover has up, stop and down buttons. `classic`: a slider
  with its percentage under the row, − and + with a mode chip, and OPEN, STOP and CLOSE.

A tap on a tile or pill sends what the row's own control would send, so
confirmations and codes apply the same way. A thermostat or alarm panel has
no single action, so a tap opens its card. A drag on a level row or the
thermostat scale sends once, on release; a thermostat without a reported
range keeps − and +.

### What each device does

The last column is what Conduit does with its default settings. The owner
changes them in Conduit's config (`home.control`); the app only shows what
Conduit asks. Locks, UniFi Access doors and alarm panels are read-only unless the owner allows
each one there.

| Device | The row shows | Control and what a tap sends | Asks first (Conduit's defaults) |
|---|---|---|---|
| Light | on or off, with the brightness ("on · 62%") | A switch that sends an explicit on or off for what you see, never `toggle`, so a double tap cannot undo itself. A dimmable light also gets a brightness slider | No |
| Switch, plug | on or off | A switch | No |
| Fan | on or off, with the speed | A switch, and a speed slider when the fan has speeds | No |
| Cover (blind, garage door) | open, closed, opening or closing, with the position in between ("opening · 40%") | Open, Stop (when the device can stop) and Close. `show: "slider"` gives a position slider instead | Yes |
| Thermostat | the mode and the current temperature ("heat · 20.5 °C") | The target with − and +, and a mode chip that opens the modes (only when the device reports a mode capability) | Yes |
| Lock | locked, unlocked, locking, unlocking or jammed, and "door open" or "door closed" where Conduit knows it | Lock or Unlock, the opposite of what the lock last reported; only Unlock for a door that locks itself again, then "Unlock sent" | Yes, every command (once allowed) |
| Door behind a UniFi Access reader | open or closed; never "locked", which Home Assistant does not say | Unlock, for the moment the door is set to; then "Unlock sent" | Yes, every command (once allowed) |
| Alarm panel | disarmed, armed and its mode ("armed, away"), arming, pending, disarming or triggered | Arm home, Arm away and Arm night when disarmed; Disarm when armed, triggered, arming (exit delay) or pending (entry delay) | Once allowed: arming asks, then asks for a code if the panel needs one to arm. Disarming always asks for a code |
| Scene | only when it last ran | Activate | Yes |
| Script | "running" while it runs | Run | Yes |
| Sensor | the reading and its unit ("11.4 °C") | None | |
| Binary sensor | a word for its kind (leak or dry, detected or clear, open or closed, problem or ok) and a lit mark when on | None | |

Per device:

- **Sliders** are all drawn the same way: a thin line, bright up to the
  value, with a handle on it. The handle moves by as far as you drag, so
  touching a slider never jumps its value. They send their value once, when
  you let go. VoiceOver steps them by ten.
- **Thermostats** step the target by half a degree Celsius or one degree
  Fahrenheit, within the device's limits. The row shows the new target
  while you press; quick presses add up and go out as one target 0.6 s
  after the last. On a thermostat that asks first, the row goes back to the
  reported target when the card appears, and shows the new one once you
  confirm. A thermostat with a range
  (`target_low` and `target_high`) shows the range without − and +. Only
  off, heat, cool, heat/cool and auto are ever offered as modes, and of
  those only the ones the device lists when Conduit sends a list. A device
  in another mode (`dry`, `fan_only`) shows it as text; it is never offered
  as a choice.
- **Alarm panels.** Any state that starts with `armed_` counts as armed and
  is shown with its mode in words ("armed, vacation", "armed, custom
  bypass"). The buttons follow the state the panel last reported, never a
  guess. Disarm stays available during the exit and entry delays, when it
  is needed most; only while `disarming` do the buttons wait. A state this
  app does not know is shown as text with no buttons. It is never shown as
  disarmed.
- **Red** marks a leak, smoke, gas, carbon monoxide, problem, safety or
  tamper sensor that is on, a jammed lock and a triggered alarm.

What `show` changes: `buttons` gives On and Off chips to lights, switches
and fans; `toggle` drops the slider of a light or fan; `slider` gives a
cover a position slider; `value` gives any device a readout without a
control. Thermostats, locks, alarm panels, scenes and scripts ignore
`toggle`, `slider` and `buttons`. A device type this build does not know is
a switch when Conduit says it can be turned on and off, otherwise a readout.

**Read-only rows.** A device Conduit takes no commands for (a sensor, a
device it holds locked, or a gateway that may not publish) has no control:
a light, switch or fan shows a lit mark when on, anything else a readout.
A small lock beside the state means Conduit holds the device locked.

### After a tap

**The gateway decides everything.** Conduit holds the Home Assistant or
MQTT connection and its credentials; this app holds none and talks only to
Conduit. Conduit sends the state of the devices on the scenes this app
shows (`entity_state`) and carries out a tap (`entity_command`) only if its
policy allows it. The new state arrives as `entity_state` like any other
report.

**What the row shows meanwhile.**

- A switch, slider or thermostat target on a device that does not ask
  first changes at once, and its state line pulses until the device
  reports. If Conduit refuses, or the device has not reported the change
  within 3 seconds, the row goes back to what the device last reported.
- A command to a device that asks first shows nothing until you confirm it
  on the card; from then on it behaves like the case above.
- Lock, Unlock, Arm, Disarm, Open and Close are never shown before a card:
  on a device that does not ask, the row waits for the device's own report.
  After a card the row shows the command on its way ("locking",
  "disarming", "opening") until the device reports.
- A report from the device always wins. An alarm that reports `triggered`
  while the row shows "disarming" turns red at once.

**Repeated input.**

- Switch and button taps on one device closer than 300 ms count once; the
  repeat is dropped.
- Lock, alarm, cover, scene and script buttons take one command at a time:
  they are disabled while a command is out or its card is open, and a
  repeat is dropped. Without an answer from Conduit they are released after
  10 s. For a Home Assistant lock, cover or alarm the gateway may wait up to
  20 s for the device, so the row can say "No answer from the gateway" and
  the device still act; the state then updates when it does.
- A slider let go again within 300 ms is not dropped: its latest value goes
  out once the 300 ms are up. A cover position let go while the cover is
  still busy with the previous command is kept and sent only after Conduit
  answers that command with OK. If that command fails, needs a
  confirmation, or gets no answer in 10 s, the kept position is dropped and
  the row shows why the first command did not go through.
- A thermostat that asks first takes no −, + or mode while its command or
  card is open.
- A value waiting to go out is dropped when any other command to the same
  device goes out first (your latest action wins), when the device goes
  offline or off the screen, when the connection drops, and when its card
  is cancelled or times out. A thermostat target that cannot be sent says
  so on the row.

### Confirmations and codes

When Conduit asks first, a card appears over the window. It says "Confirm"
or "Code needed", then Conduit's own words ("Open “Garage door”
(cover.garage_door)?", never the label on the tile), with Cancel and the
verb (Open, Unlock, Arm, Activate, Run, ...). The code card has a secure
field, and its button says Disarm or Arm.

- The buttons wake 0.4 s after the card appears, so a tap meant for the tile
  underneath does not answer it. Taps outside the card do nothing. On the
  Mac, Escape cancels.
- One card at a time. A second device asking while one is open gets
  "Another confirmation is open" on its row and nothing is sent; tap it
  again later.
- A card whose device goes offline or off the screen closes, and the row
  says "No longer available". A card nobody answers closes after a minute
  with "Confirmation timed out"; nothing is sent.
- A command gets at most two cards. Conduit's confirmation lasts 60 s; an
  answer that reaches it later gets a fresh card. An arm that needs a code
  has already used its second card for the code. With no card left, the row
  says "Not confirmed in time".
- The code is typed each time. It goes to Conduit in that one message and
  is not kept, logged or shown by the app; the field is cleared when the
  card closes.
- **A wrong code.** Conduit refuses the command. The card is gone, the row
  says "Not allowed" for a few seconds, and the panel shows the state it
  last reported. Tap Disarm again to retry. After 5 wrong codes in 10
  minutes Conduit refuses coded commands to that alarm for 5 minutes, and
  the row says "Too many commands". The panel's own keypad is not affected.

### Scenes and scripts

A scene or script row has one button: Activate for a scene
(`scene.movie_night`), Run for a script (`script.goodnight`). It asks
Conduit to activate the scene or start the script, and sends nothing else:
no variables, no stop. Conduit asks for a confirmation by default ("Activate
“Movie night” (scene.movie_night)?"), because what a scene or script does
is not visible to it: it may move a lock or a door. The owner can let one
run on a tap, or lock it.

- The button is disabled while the command is out or its card is open,
  while a script is running, and when the scene or script is offline or
  read-only. While the command is out the row says "sending…".
- Nothing is shown before Conduit answers. OK means Home Assistant accepted
  the call, not that everything it does has finished, and the row says
  "Activated" or "Started" for two seconds. A script's "running" appears
  only when Conduit reports it.
- Without an answer the button is released after 10 s with "No answer from
  the gateway. It may still have run.": the call may have reached Home
  Assistant anyway, and a second tap sends a second run.
- A running script cannot be stopped from a tile.
- `show: "value"` gives the readout without the button; `toggle`, `slider`
  and `buttons` mean nothing here and read as `auto`.

### When something goes wrong

Problems stay on the row for 4 seconds, in amber; "Activated" and "Started"
stay for 2 seconds, in the accent colour.

| The row says | Because |
|---|---|
| No response from the device | A change shown at once was not reported within 3 s. The row shows the last report again |
| No answer from the gateway | A lock, alarm or cover command got no answer in 10 s. Its buttons work again. A later answer is ignored; a state change still shows when the device reports it |
| No answer from the gateway. It may still have run. | The same, for a scene or script |
| Not allowed | Conduit's policy refused the tap, or the alarm rejected the code |
| Too many commands | Conduit's rate limit, or too many wrong codes |
| Device offline | Conduit could not reach the device, its broker or Home Assistant (an older Conduit also says this when the device did not answer it in time) |
| No answer in time. It may still have gone through. | Conduit gave up waiting for the device, any domain, including after a confirmation or code card. Nothing is guessed on the row; the real state shows when the device reports it |
| Read-only, Not accepted, Not on this screen, Command failed | Conduit's `not_controllable`, `invalid`, `not_shown` and `failed` |
| Another confirmation is open, No longer available, Confirmation timed out, Not confirmed in time | See [Confirmations and codes](#confirmations-and-codes) |
| Not sent: device unavailable | A value waiting to go out (a slider, a thermostat target) could not be sent |
| Not sent: a confirmation is open | A thermostat target or other waiting value was due while a card for the same device was open |
| Could not be confirmed | Conduit asked for a confirmation or code but sent no token to answer it with |
| Needs a step this app cannot do | Conduit asked for a step newer than this build |

Any other answer Conduit sends as text is shown as it is, shortened to 60
characters. A command other than a lock, alarm, cover, scene or script
command waits 30 s for its answer; a later one is ignored.

A command Conduit sent but the device did not answer within Conduit's own
wait is not called offline: a slow lock or garage door may still move, so
the row says "No answer in time. It may still have gone through." and its
buttons work again.

**Offline.** A device that is offline is dimmed and says "unavailable"; a
device row keeps its control, dimmed and disabled, so the row does not
change shape. When the connection to Conduit drops, every row dims with its
last values, nothing in flight or waiting survives and an open card closes.
The rows come back when the gateway sends a fresh state after reconnecting.

### Live values

A `metric`, `gauge` or `spark` node can show a device's reading instead of
a value the agent wrote, with `source`:

```json
{"type": "metric", "label": "Flow", "source": {"entity": "sensor.water_flow"}}
{"type": "gauge", "label": "Hallway", "min": 10, "max": 30, "source": {"entity": "climate.hallway", "attribute": "temperature"}}
{"type": "spark", "label": "Power", "source": {"entity": "sensor.desk_plug_power"}}
```

- `entity` names the device; `attribute` one of its attributes, or the
  device's state when left out.
- The node's own `value` (`values` for a spark) becomes optional and is
  shown until the reading arrives and while the device is offline (then
  dimmed; a dash when the node has none).
- A metric shows the reading as Conduit sent it, and a reading that is not
  a number as text, without a unit. A gauge or spark only takes numbers
  and otherwise keeps its own value; a gauge with neither shows a dash and
  no unit.
- **Units.** The device's unit belongs to its state: a node bound to the
  state shows it with a number unless the node sets its own `unit`; a node
  bound to an attribute shows no unit unless it sets its own. VoiceOver
  reads the value with its unit.
- These nodes redraw with the device rows when a reading changes, and
  nothing else does.
- **Display only.** A `source` never gives a control or sends a command,
  and a bound metric keeps its `href` like any other node. A `source` that
  is not usable (no `entity`, or not a device id) is ignored and the node
  is drawn as before.

**Rounding.** `sig_digits` (a whole number from 1 to 15) on a `metric`,
`gauge`, `spark` or `entity` node rounds a value that is a number to that
many significant digits, for readings with more precision than anyone
reads:

```json
{"type": "metric", "label": "Attic", "sig_digits": 3, "source": {"entity": "sensor.attic_temperature"}}
```

- It applies to a live reading (state or attribute, sent as a number or
  as numeric text) and to the node's own value. A metric's `value` is
  rounded only when all of it is a number: "SW 18", "85%" and "16:16"
  stay as they are.
- Half rounds away from zero, there is never scientific notation, and
  digits left of the decimal point are never dropped (12345 at 3 is
  12300). Zeros are kept so the width holds while a reading ticks: 1.5 at
  3 is 1.50, 11 is 11.0, 9.996 is 10.0, 0.0123456 at 2 is 0.012, and 0 at
  3 is 0.00.
- A metric's text is rounded. A gauge rounds the number it writes; the
  dial follows the exact value. A spark rounds the latest value beside the
  line; the line is exact. An entity row rounds a sensor's numeric state.
  VoiceOver reads what is drawn.
- Without `sig_digits`, or with one that is not a whole number from 1 to
  15, nothing is rounded. A number at or above 1e21 or below 1e-15 is not
  rounded either: it would not fit written out.

**Spark history.** For a spark bound to a device's state, Conduit sends up
to 120 earlier values of the state; they replace the line. A spark bound to
an attribute gets no history: it starts from the current reading. After
that each change of the reading adds one point (the line keeps the newest
120). A re-sent identical value adds nothing: the line is a series of
changes, not of time. A device that goes offline keeps its line for when it
returns. Lines are kept for sparks on the home screen and on every open
thread, not only the one on screen, up to 64 bound readings. If Conduit's
state arrives before the scene that binds a spark, the spark still starts
from that state's history. A spark added for a device already on screen
gets its history only with Conduit's next full state; until then it starts
from the current reading.

### Kiosk and demo

**Kiosk mode.** Device controls stay live on a wall display (links do not).
A kiosk uses an owner token like any other screen and gets the same
cards: a confirmation needs only a touch; a code needs a keyboard, the
on-screen one on iPad and iPhone. On a Mac wall display, attach a keyboard,
or leave code-protected devices off that screen.

**A test gateway.** To try a build against a Conduit sandbox on the same
machine, launch it with the sandbox's address and token:

    AEGIS_TEST_TOKEN=<token> Aegis --test-gateway=http://localhost:18990

With `AEGIS_TEST_LAN=tls` (or `plain`, which also allows unencrypted LAN)
the loopback address stands in for a tailnet one, to try the
[local network route](#on-the-same-network-as-the-gateway) without a
tailnet; `AEGIS_TEST_LAN_ADDRESS` is the optional LAN address.

The run uses that gateway and token only. It neither reads nor writes the
saved settings or the Keychain, so it cannot change or use the address and
token the app is set up with. Only a loopback address is accepted. In the
iOS Simulator pass the token as `SIMCTL_CHILD_AEGIS_TEST_TOKEN` to
`xcrun simctl launch`.

Add `--health-fixture` in the iOS Simulator to try
[Health sync](#health-sync-iphone) there: the app then uploads three days
of invented readings in place of the simulator's empty Health store. It is
taken only together with a test gateway, so made-up figures can never
reach the gateway the app is really set up with.

**Demo.** `--demo` shows invented devices that answer a tap after 150 ms,
without a gateway:

- On the House page (the second), a Home tile with two lights (one labelled, so its gateway name shows
  under it), a switch, a thermostat, a lock, the alarm panel, a leak
  sensor, an outdoor temperature sensor, a read-only water main, a scene
  labelled "Movies" and a script. Some devices carry an area; the scene
  says when it last ran.
- A Garage panel on the canvas: the garage door's buttons, a position
  slider for the same door, and a water flow sensor.
- On the same page, a Readings tile: a metric bound to the outdoor temperature, a gauge bound
  to the thermostat's temperature, and a spark bound to an invented plug
  whose power reading changes every three seconds. Two more metrics show
  an invented attic sensor that reports four decimals: one rounded to
  three significant digits with `sig_digits`, one as reported.
- A fourth page, Styles: the same devices as tiles, pills, dense lines,
  full rows with the default and the classic controls, and three `auto`
  panels that come out as rows, dense lines and pills.

The lock, the garage door and the scene ask for a confirmation. The alarm
asks for a code to disarm and to arm away (any code works); arming goes
through a five-second exit delay during which Disarm works. The script runs
on a tap and is "running" for four seconds.

### Versions

Needs a current Conduit main with home devices set up (see
[Gateway setup](#gateway-setup)). Live values, spark history and areas
need contract v1.3, scenes and scripts v1.5. `sig_digits` needs a Conduit
that accepts it (contract v1.7); the rounding itself is done here. `icon`, `style` and
`control` need v1.8; an older Conduit rejects them, and an older Aegis ignores them and draws a full row. Against a gateway without home
devices the app works as before: a device row shows as unavailable, and a
bound node its own value, dimmed. An Aegis build from before home devices
draws nothing for an `entity` node, so a tile of devices appears as an
empty frame, and it draws a bound node as if it had no `source`.

## House view

A house you can turn, zoom into and switch, drawn from a floor plan the
gateway keeps (Conduit's `docs/rich-client.md`, "House view"; capability
`house.v1`). It is a home tile or a canvas node (`{"type": "house"}`); a tap
on it opens the house over the window.

- **Two drawings.** 3D (RealityKit; macOS 15 and iOS 18) and Plan, a
  blueprint drawn on its own. The switch is remembered on each device. An
  older system shows the blueprint only.
- **Getting about.** Pinch, or scroll on a Mac, to zoom around your fingers.
  A drag turns the 3D house and moves the plan. Tap a room to go to it;
  double tap, or the button at the top left, to come back out. Pick a floor,
  or pull the floors apart in 3D.
- **Points and icons.** From afar a device is a point in the color of its
  state, larger with a ring for motion, a leak or an open lock. A tap there
  goes to the room. Near a room the points grow into icons, and those switch.
  On a Mac there are no points: every device is an icon to click at any
  distance, small over the whole house.
  On an iPad and a Mac the icons and the room names grow with the rooms, up
  to a limit; icons that would lie on each other move apart.
- **Furniture.** The plan says what stands where and which way it faces, and
  the app builds each piece from its kind and size: seats, tables, beds,
  shelves, kitchen and laundry appliances, baths and showers. Counters that
  touch share one worktop with the sink and the hob set into it. A kind the
  app does not know is a plain box. The blueprint draws the same pieces as
  symbols.
- **States.** A lamp lights its own room and no other, and so does a switch,
  unless its properties say it is not a light. Blinds and garage
  doors stand where they are, fans turn, motion pulses. An unavailable
  device is faint, and without a connection nothing is drawn as on.
- **Outside.** A porch, deck or yard light belongs outside: it lights the
  ground and the outer walls that face it, fading out over about 6 m, and
  walls stop it, so nothing indoors or round the corner is lit. The plan
  shows the same pool of light. The ground is there only where it is lit.
- **Control.** A tap turns a light, a switch or a fan over; everything else
  opens its card, but for doors and locks. Alarms ask first, as elsewhere.
- **Doors.** A garage door, a lock and a door behind a UniFi Access reader
  (home contract v1.10) ask beside their icon: "Unlock Side gate?", "Open
  Garage door?", and Stop while it moves. The first tap does nothing yet; the
  second, on that card, answers the gateway's own confirmation. A tap
  elsewhere, Cancel or Escape means no, and the card goes away when the door
  moves meanwhile. The icon shows open, closed, opening and closing, and a
  question mark where nobody knows; then nothing can be sent to a garage door.
  A lock whose door stands open is drawn as an open door. Press and hold for
  the full card.
- **Who is at the door.** The card shows the live picture of the camera by the
  door, with its name: the last still at once, then the stream, silent. The
  buttons never wait for it. It is the nearest camera placed on that floor
  within 4 m, one outside before one indoors, or the one chosen under
  "Camera" in the door's properties (or None). Conduit keeps the choice for
  every device. A camera behind a UniFi reader is not known to belong to its
  door, as nothing says so: place it at the door or choose it. The picture
  stays for 15 seconds after the door was unlocked. An open camera picture
  waits meanwhile, and without a camera, or with one that is offline, the card
  is only the question.
- **Unlocked is red.** While Home Assistant says that a lock is unlocked, its
  icon is red with an open padlock, in the drawing, the list and the card, and
  so is the door it belongs to: the nearest one of its room within 1.2 m. A
  door behind a reader that is only a button does not say, so it is never red.
- **Open is amber.** A contact on a door (a `binary_sensor` of Home Assistant
  with the class `door`, `garage_door` or `opening`, whatever makes it) lights
  the nearest doorway of its room within 1.2 m while it says "open": an amber
  frame, the leaf swung in, and an amber icon. `garage_door` goes with overhead
  doors only, `door` with doors and gaps in the wall. A UniFi door that says it
  is open does the same. Not locked weighs more than open: the doorway is red
  then, its leaf still open. A cover moves the overhead door; a contact raises
  it only where no cover is placed. An unavailable contact lights nothing and
  is a question mark. A sensor without a class is not taken for a door's.
- **Cameras.** The cameras of the gateway's camera system can stand in the
  house too, inside or out (`house.cameras.v1`; see Cameras). A tap opens
  the live picture over the drawing, without sound: the last still at once,
  then the stream. One plays at a time; another camera takes its place.
  Its buttons open the whole camera view, with the recordings, and close it;
  on a Mac Escape closes it before anything else. A camera that is offline or
  gone keeps its place and is faint. A Home Assistant `camera` entity is an
  entity like any other.
- **The list.** On a Mac it is one list by floor and room: the name of a
  room picks it, and rooms with nothing in them are left out (click those in
  the drawing). With a room picked it holds that room; "All rooms" goes back.
  In a room the devices go by kind, then by name, with a thin line between
  the kinds: lights (and switches shown as lights), switches, cameras, locks,
  covers, fans, climate, alarm, sensors, the rest.
  On an iPhone and an iPad the rooms follow the devices.
- **Properties.** Press and hold an icon (right-click on a Mac), or use the
  button in the list: the device's controls and, for the owner, what a switch
  shows as (light or switch), which camera a door has, its name in the house,
  its room, and Remove.
  The gateway keeps them for every device; Home Assistant is not changed. A
  Conduit from before "Shows as" draws every switch as a light and says it
  cannot store a choice.
- **Automations.** Choose one to see what starts it and what it touches;
  Run and the switch are beside it. The lines move when the gateway says it
  ran, not when Run is pressed.
- **Edit** (the owner). Search for a device, tap where it goes, drag it,
  remove it; Undo takes back the last changes.
  Dragged past an outer wall, up to 12 m, a device is outside: it says so,
  hangs on that wall by a line, and moves with it when the plan
  changes. "Outside" in its properties does the same. A Conduit from before
  cannot store that; the device then stops at the wall and Aegis says why.
- **Members** see a house on a tile the owner shares, with the devices they
  were granted, and change nothing. Cameras are in it only while the owner
  lets them see cameras.
- **For VoiceOver** the list beside the drawing holds every room, device and
  automation; the drawing itself is hidden from it.

The tile takes no drag, so the page scrolls under it, and draws at most 30
frames a second; the full view 60. Nothing is drawn while nothing moves, or
while the house is out of sight.

**Demo:** `--demo` has an invented house on the House page;
`--demo --demo-house` opens it over the window.

## Cameras

A `camera` node shows one of your UniFi Protect cameras: a still picture that
is fetched again every few seconds while the tile is on screen, and the live
stream when you tap it. Ask the assistant to "show the front door camera" and
it draws one on the canvas or pins it to the home screen. A `camera_wall` node
("show all cameras") is several of them in one tile: a large picture with the
others around it, edge to edge.

Aegis never talks to the camera system. Conduit relays it: the picture and
the stream come from the gateway's `/api/cameras` routes with this device's
token, over the same connection, pinned certificate and tailnet as
everything else. Aegis holds no camera credentials, and the NVR's address
never reaches it. Setting it up is all on the gateway (Conduit's
`docs/rich-client.md`, "Cameras").

- **The picture** is never covered by an error. The camera's name and the
  picture's age are over its lower edge; when the next one is late the last
  one stays and its age counts up. After two minutes a small **Not updating**
  tag appears. A camera Protect calls disconnected keeps its last picture
  without color, with **Offline** and since when. Only a camera with no
  picture yet shows a placeholder with the reason. A late picture is asked
  for again every five seconds; the gateway paces what it asks the cameras,
  so a tile needs no longer waits. Nothing is fetched for a tile that is off
  screen. Pictures are asked for at about the size they are drawn.
- **The camera wall** has room for the picture that matters: the camera that
  last saw a person, vehicle, animal or package is the large one, with what
  it saw and when. A camera stays large for at least 30 seconds. The pin in
  the heading keeps one camera large instead, on that device. On a wide tile
  the large picture has two others beside it and rows of three below; on a
  phone it has the full width, then two across, then three. When the gateway
  cannot reach Protect, one line under the pictures says so and since when.
- **The detections timeline** (a `camera_timeline` node, "show me a timeline
  of the cameras") has a lane per camera over the day. Each person (cyan),
  vehicle (blue), animal (amber) and package (violet) is a mark with its
  icon; the chips above show how many there were and hide a kind. The arrows
  and the day's name go back as far as the gateway keeps detections (30 days
  unless it says otherwise). Below or beside the lanes is the selected
  detection, the latest until you pick one: the still taken when it began,
  its time and length, and **Open camera**. A phone lists the latest five as
  well. New ones appear by themselves. A hatched stretch reads **Not recorded
  by Conduit**: the gateway was not listening then, so it cannot say whether
  anything happened. Nothing from before the gateway began storing is there.
- **The live view** opens out of the picture you clicked and goes back into
  it: the close button, Escape, or on a phone or iPad a swipe down. Escape
  leaves full screen first if the view turned it on. With Reduce Motion it
  only fades. It shows a sharp still at once, under **Starting live** and the
  time it was taken, until the video plays: a camera's stream can only begin
  at its next keyframe, which may be several seconds away. The gateway stops
  the stream soon after the last viewer closes. It runs about 2 to 5 seconds
  behind the
  camera. When the camera sends sound the gateway can relay (AAC or Opus),
  a speaker button appears at the top. Every live view starts muted. Muted, it does not interrupt music or a call's audio;
  with the sound on, an iPhone plays it even with the silent switch on.
  Tiles and the watch are always silent. The gateway relays a few streams
  at once (three by default); past that the view says the streams are in
  use.
- **How large.** The picture fills the window. **Fit** shows all of it;
  click it, or double-click the picture, for **100%**, one pixel of the
  camera on one of the screen. Pinch or turn the scroll wheel for any size,
  drag to move about. The view opens the camera's own resolution
  when the picture is drawn larger than the gateway's standard stream is, and
  that one otherwise; enlarged later, it changes over without a break. When that stream does
  not play on the device, the connection is too slow for it or the gateway
  has none left, the standard one is shown and a line says why. The controls
  fade while you watch. **Full screen** is at the top right (a phone turns
  the picture on its side), and on a Mac so is **picture in picture**.
- **Looking back from a camera.** Along the bottom are the other cameras and
  the day's detections of this one, with a button for the one before and the
  one after (arrow keys on a Mac). A detection shows the still taken when it
  began; **Live** goes back. The list with the day and the kinds is beside
  the picture on a wide window and under it on an upright one. A phone on
  its side has the bar alone.
- **Recorded video.** Where Conduit has a local user of the camera system
  (`cameras.username`), a detection plays from three seconds before it began,
  and the line under the name says **Recording** with the time that is shown.
  Drag along the timeline to look through the day: the nearest picture at hand
  shows at once, a sharper one when the finger rests, and it plays from there
  when you let go. Under the timeline are play and pause, 10 seconds back and
  forward, the detection before and after, the speed (1x or 2x), **Save clip**
  and the part of the day the timeline shows, from 24 hours down to 3 minutes;
  pinching it, or the scroll wheel, does that too. An empty outline on the
  timeline is a time without video; hatching has video, but Conduit was not
  watching for detections. On a Mac the space bar plays and pauses, the arrows
  go 10 seconds, and with Shift from detection to detection. Without that user everything is as
  described before this point, with stills only.
- **Saving a clip.** The scissors zoom the timeline in and put a frame with
  two handles around the detection, or around 30 seconds where there is none.
  Drag a handle to trim and the middle to move it; the picture shows the
  moment under the handle, and at the edge the timeline runs on. The handles
  catch on detections and on the playhead, and stop at five minutes and where
  the video ends. Play goes over the chosen part again and again. On a keyboard
  I and O set the start and the end at the playhead, the arrows move the handle
  used last by a second, Return saves and Escape leaves. Save asks
  where to put it (a Mac) or opens the share sheet with Save Video and Save to
  Files, and then says where the clip went. The MP4 file begins
  and ends where the handles were; it keeps up to a few seconds of video from
  before the start inside, which players skip.
- **The owner's, and the family's if the owner says so.** A household
  member sees cameras only after `conduit member set <name> --cameras on`
  on the gateway: then camera tiles the owner shares, and ones on the
  member's own home screen, show the picture and open the live view, with
  sound. Without it a camera tile reads "Unavailable". Turning it off takes
  effect within a second or two, a live view that is open included. Guests
  and automation tokens never see cameras, and the assistant shows cameras
  in the owner's conversation only.
  Looking back is a switch of its own, `--recordings on`: without it a
  member has the live cameras but no timeline.
- **On the watch** there is a camera list under the avatar. A camera opens
  as a still picture, fetched by the iPhone, shrunk to fit a watch message
  and refreshed every 10 seconds. There is no live video on the watch.

The system player cannot send the device token or use the tailnet, so the
live view plays through a small proxy inside the app
(`Net/CameraStreamProxy.swift`). It listens on 127.0.0.1 on a port the
system picks, answers only under a random path, and exists for as long as
one live view is open.

## Training (iPhone, iPad and Mac)

The fourth pane on the iPhone is a gym logger, and the iPad has the same. It keeps its own store on
the phone (SQLite, in Application Support) and never waits for the
gateway: starting a session, logging a set and the rest timer all work
with no connection, and nothing in it asks the assistant anything.

On an iPad the dumbbell in the window's upper right corner opens it in the
home screen's place, beside the conversation, and a second tap brings the
home screen back. In a narrow window (an 11-inch iPad upright, or a split) it is a
tab. Where the pane is wide enough its home screen and a running session
have two columns: what is next or in hand, and beside it the rest.

On a Mac the pane is for the programme and the exercises; no session is
started or logged there (`TrainingModel.logsSessions`). The same dumbbell,
or View > Show Training (Shift-Command-T), opens it beside the
conversation, and a window under 900 points wide has it as a tab. Its
first screen is a library: the rotation, fixed days and routines on the
left, every exercise with a search on the right, in one column when
narrow. The editors, History, Recovery and sharing are the iPhone's.
Command-S saves, Command-[ goes back, and Escape closes what is open over
a screen. The Mac has a store of its own and syncs with reps as another
device, so changes made there reach the phone when both have synced.

- **Training** shows the next routine in the rotation with its targets,
  the week, and the records of the last 30 days.
- **Session** has each set filled in from the routine's targets and the
  last session of that exercise, so one tap logs it. The steppers move by
  the exercise's own step, effort (RPE 6 to 10) is optional, and a barbell
  exercise shows the plates for each side. You can jump to another
  exercise, skip one, swap one for today, add a set or add an exercise.
- **How an exercise is done.** Each of the 148 standard exercises has a
  figure that does it and the front and back of a body with the muscles it
  works lit. In a session the drawing is open until the first set of the
  exercise is logged and then folds to one row; a tap opens it large, to
  turn with a finger, stop or slow down. The same muscles stand before an
  exercise in the lists, and the next routine and a routine's own screen
  show all it works, the focus in cyan and accessory muscles in
  violet-blue, brighter the more sets a muscle gets. An
  exercise of your own that is like no standard one keeps the symbol of its
  equipment. With Reduce Motion the figure stands still.
- **Recovery** (Aegis only). Training's first page says whether the next
  routine's main muscles are ready, and a routine's own screen gives each
  muscle still recovering its time. The Recovery screen has every muscle
  group, each with a close-up of it on the body: the time left, when it is
  ready, the week's sets beside the usual, and the exercises they came from. It is an estimate from the sets, effort
  and times logged on this device, not a measurement, and works with no
  connection. It is the same estimate as the reps plugin's Recovery tile:
  its numbers change only together with reps, whose `docs/recovery.md`
  gives their sources.
- **Going back.** On iPhone and iPad a swipe to the right, from anywhere
  on a screen, does what its back button does; the food log's screens
  and Aegis's transcripts, memos and Household notes do the same. What
  moves sideways itself (a slider, the turning figure, a strip) keeps
  its drags. A form with unsaved changes, and a screen with a question
  over it, are left with the buttons only. A new screen with a back
  button takes `swipeBack`, and a form `holdsSwipeBack`.
- **Rest timer.** Logging a set starts it and the next log cancels it;
  +30 s and Skip rest change it. It is kept as an end time, so it is right
  after the app has been in the background. It also shows as a Live
  Activity on the Lock Screen and in the Dynamic Island, and a
  notification arrives at zero.
- **Summary, History** and each exercise's page (estimated one-rep
  maximum over time, records) read from the same store. Any set in any
  session can be corrected or removed.
- **Programme** holds the rotation, the routines (sets, rep range, rest,
  supersets) and the exercise list.
- **Sharing a programme.** Programme > Share (or Share this routine, in a
  routine) makes an `.aegisprogramme` file of the routines you tick and
  opens the share sheet, for Messages, AirDrop or mail. It is JSON and
  stands on its own, so the other person can use another Conduit server, or
  Aegis Health with none. It holds sets, reps, rest, supersets and fixed
  days; fixed weights and notes only when switched on; never sessions or
  records. Opening one shows all of it first. What is added uses the
  receiver's own exercise of the same name, then a standard movement, else
  a new one, and goes at the end of the rotation, in place of it, or
  outside it. The records are written and synced like any made by hand.
  (`SharedProgramme`, in AegisTraining; both apps declare the file type.)
  A tap on the file in Messages shows a Quick Look page of it, whose share
  button opens it in the app (`ProgrammePage`, `Apps/iOSPreview`): Messages
  does nothing at a tap on a file that has no preview.

### Training other people

For a personal trainer, in both apps, and off until Settings > Trainer tools
is switched on. Training then has three parts: Mine, Clients and Programs. On
a Mac they are in the same pane.

- **A client** is a name that only the trainer sees and a store of their own
  (`TrainerStore`, a folder for each client). Nothing of a client is written
  to the trainer's own training, and the other way round.
- **A program** is written once and sent as an `.aegisprogramme` file by
  Messages, Mail or AirDrop. Each client gets a copy with a code and the
  trainer's public key in it. A later version changes the client's routines in
  place; a day that both of them changed is asked about.
- **Progress** comes back as an `.aegisprogress` file, which the client's app
  makes when the client sends it. It is encrypted to the trainer's key and
  signed by the client's, and holds codes, days, sets, reps, weights and
  effort: no name, no note, no time of day, nothing logged outside the
  program, and heart rate only if the client switches it on. Messages or Mail
  still shows who sent it.
- **Whose file it is** follows from the code and the signature. A file signed
  by a phone that is not known for that client is asked about: their new
  phone, or someone the program was passed on to. That can be undone from
  the client's page. An older or repeated file changes nothing.
- **Opening** a file made for another trainer says so and saves nothing.
- **On the Conduit server** (Aegis only): while its reps plugin offers it, the
  clients are also kept there, in stores apart from the owner's, and the
  trainer's other devices show the same ones. Settings > Trainer tools turns
  that off: everything is copied to the device first, then removed from the
  server. Changes made on two devices are put together field by
  field; of two to the same field, the one that reaches the server last is
  kept.
  ([Conduit's docs/trainer.md](https://github.com/jefflaplante/conduit/blob/main/docs/trainer.md)
  has the server's side.)
- **The assistant for a client** (Aegis, and only with the clients on the
  server): each client has conversations of their own, with the reps tools on
  that client's store and nothing else. They are not in the owner's chat,
  search or memory, and the owner's assistant has no way to a client. It is
  told "the client", never the name. A change to the program is a card that
  the trainer accepts or declines.
- **Without the server** the clients are on one device. Back up clients, in
  the same place, saves them as an `.aegisclients` file, encrypted as Aegis
  Health's backup is (`AegisBackup`, shared by both apps). That device opens
  its own; another needs the passphrase. Restoring replaces the clients and
  leaves the owner's training alone.

The client needs no switch: opening a program from a trainer is enough, and
sharing progress is asked once.

Config > Training has the units (lb or kg) for new exercises and the
default rest. Weights stay in the unit they were entered in.

On an iPhone, **Heart rate from** picks who measures a session. Watch (the
default) opens Aegis on the paired watch, and if no watch answers in ten
seconds the iPhone runs the workout itself. AirPods (iPhone) skips the
watch: the iPhone runs the workout from the start. From iOS 26 the
iPhone's workout is a live workout session, so AirPods with a heart rate
sensor (AirPods Pro 3, for one) measure heart rate while they are in;
Health's latest reading fills in when they measure nothing. Each beat is
counted once in the session's and each set's figures.

Sets and programme changes are queued on the phone for a server that this
version does not yet talk to. Heart rate, the Health workout and the Watch
are not part of it yet.

**Demo:** `--demo --demo-training` opens the pane with an invented
programme and eight weeks of invented sessions, kept in memory.
`--demo-training=session` (also `summary`, `history`, `exercise`,
`programme`, `routine`, `exercises`, `recovery`) opens one screen.

## Food log (iPhone and Mac)

The iPhone app has a food log, and the Mac app has the same. Like Training it keeps its own store on
the phone (SQLite, in Application Support) and the log sheet reads only
that, so it opens at once and works with no connection. What you log is
sent afterwards to your own Conduit server, where the fuel plugin keeps
it, works out your targets and draws the Nutrition page.

- **Getting to it.** The home page named Nutrition has a **Log food**
  button, and the app's icon on the Home Screen has a **Log food** quick
  action (touch and hold the icon). On the Mac, File > **Log Food…**
  (Command-L) opens it too.
- **On the Mac** the Mac keeps a log of its own and syncs it with fuel
  the same way, each time the app comes to the front. It sends no
  supplement reminders (the phone does) and has no camera scanner: the
  barcode icon opens a field for the digits. The keyboard does the rest:
  type, Up and Down to move through the results, Return to tick one (or
  to put a written line on the plate), Delete in an empty box to take
  the plate's last row off, Command-Return to log, Escape to empty the
  box, then to close.
- **The sheet** is one screen. At the top, a ring shows the energy left
  today and bars the protein, carbs and fat; what is on the plate shows
  as a lighter part of each, and the ring then reads **Left after**.
  Under it is one box, ready to type in when the sheet opens:
  - **Type** a name and your own meals and foods come first (fuel's
    reference foods follow when the gateway answers); tap one to tick it
    onto the plate, tap again to take it off.
  - **Write the plate** in one line, with commas or starting with an
    amount: "2 eggs, 1 slice bread, half a banana, latte". The phone
    reads it into your own foods (nothing is sent anywhere to read it),
    shows a **?** for a part it doesn't know (tap it to search), and
    **Add N lines to the plate** puts the rest on.
  - **The barcode icon** in the box turns the area below into the
    scanner; tap it again for search. The **mic** writes into the box.
  - With the box empty, **Recent**, **Meals** and **Starred** show tiles
    with the usual amount, energy and protein. Recent ranks what you
    usually eat at this hour. Tap several; touch and hold a tile to star
    it (stars are kept on this phone).
  - **The plate** is pinned at the bottom: each item with a stepper in
    its own unit (eggs, slices, cups, servings, in quarters and halves
    where that makes sense) or grams, and switching unit keeps the
    amount. It totals energy, protein, carbs and fat, has **Eaten at**,
    **Save as a meal**, and **Log all N**. After a Log, **Undo** takes the
    entries back out and puts the plate back.
  - **More** at the bottom has Copy a day, Quick figures, Coffee and
    drinks, Today's entries, Earlier days, Supplements, Goal, Your foods,
    Build a meal, Weight and waist and Settings. The weekly check-in and
    supplements due now sit above it.
- **An earlier day.** More has **Earlier days**: a calendar
  of the days the phone holds (the last 60), each with its energy. Any
  of them opens, empty ones too, with its entries to change (amount,
  time, name), remove or log again today, and arrows to the day before
  and after. **Add to this day** goes back to the sheet, which then adds
  to that day until **Back to today**: the plate is logged onto it (at
  the present clock time, or noon before the day's end, and Eaten at
  can move it), Copy copies onto it, and Coffee and the drink builder
  log onto it. The sheet forgets the day when it closes. The Nutrition
  page's Food log tile has the same: **Earlier days** opens fuel's own
  sheets of the days before today.
- **Drinks** are logged like food and shown the same way: as figures.
  Under Copy, **Drinks** lists the ones you logged lately; plus logs one
  more now and minus removes the latest one logged today. Quick has
  **Build a drink**: a kind (beer, wine, spirit, cider), a glass or a
  weight from a scale, and a strength. It shows the alcohol, the standard
  drinks and the energy, worked out on the phone (alcohol is ml × strength
  × 0.789; energy is 7 kcal a gram of it and 4 a gram of carbohydrate; a
  weight becomes a volume through the density of ethanol and water at
  that strength), and the drink becomes one of your foods the first time
  you log it. Copying a day or a meal's hours leaves drinks out unless
  you switch on **Include drinks**. On a day with alcohol the sheet has
  an Alcohol line under the bars, and its carbs and fat targets are the ones fuel
  shows with room made for it.
- **Settings** (under More): the grams in a standard drink,
  whether room is made, when a day ends, and whether the assistant reads
  drinks or may bring them up. Food, supplements and drinks logged
  earlier on the clock than the day's end (04:00 unless you change it)
  count toward the day before; weight and waist keep their calendar date.
- **Sync.** The phone sends what is waiting and takes what changed
  elsewhere when the app comes to the front, when the sheet opens and
  shortly after each change. With no gateway it waits and sends later.
- **Supplement reminders** are local notifications that repeat every
  week: one for each slot on each weekday that has something due, so
  they go on whether or not you open the app. **Taken** on a reminder
  records the doses without opening the app. A slot you record before
  its time does not remind you that day. The phone asks to send
  notifications when you save your first supplement, not at launch.
  What the phone cannot know without running stays as it was: a
  supplement changed or a dose recorded somewhere else is followed the
  next time the app runs.
- **Weight and waist.** With **Food and supplements** on, or Health
  sync's Body category, every weighing and waist measurement Apple
  Health will give the app goes to fuel: the whole history the first
  time, in pages, then what changes. Your trend, goal and weekly
  check-in are worked from it. iOS decides how much history an app may
  read.
- **Sex, height and birth year.** With either of those on, the app
  also reads your sex, your most recent height and your date of birth
  from Apple Health and sends fuel the sex, the height and the year
  only, for its first estimate of what you burn. They go when fuel has
  nothing for them and again when they change in Health. A figure you
  set in fuel yourself is kept. If Health has no value, or you did not
  allow one to be read, nothing is sent for it and the app does not ask
  again.
- **Apple Health.** Config > Health sync > **Food and supplements** is
  off until you switch it on. On, the nutrients of what you log here are
  written to Health (one amount for each nutrient, replaced when you
  change the entry and removed when you remove it), a drink is also
  written as a number of alcoholic beverages (its standard drinks, as
  your setting counted them when it was logged), vitamin and
  mineral amounts that other apps wrote there are read so your totals
  count them, and body weight and waist are read. Switching it on is the only time the app asks to write to
  Health, with one exception: if it was already on before the app wrote
  drinks, iOS asks about that one type the first time you log a drink.
  Nothing about drinks is read from Health. Medications are never read
  or written.

**Demo:** `--demo --demo-food` opens the sheet on invented pescatarian
days ("Acme" foods and supplements), kept in memory: no gateway, no
Health, no notification prompt. `--demo-food=picked` (also `units`,
`typing`, `line`, `scan`, `logged`, `more`) opens the sheet in one of
those states; `copy` and `quick` open those screens, `search`, `meals`
and `scan` the sheet as the old tabs did; `--demo-food=goal` (also
`mealBuilder`, `supplements`, `supplementEditor`, `reminders`, `day`,
`drinkBuilder`, `foodSettings`) opens one screen.

## Health sync (iPhone)

Aegis on an iPhone can read Apple Health and upload it to your own Conduit
server, where the [vitals](https://github.com/jefflaplante/vitals) plugin
keeps it and draws a Health page of tiles. It is off until you switch it on,
and health sync only ever reads. The one thing that writes to Health is the
food log, and only when you switch on Food and supplements (see Food log).

**Config > Health sync** (iPhone only; an iPad and a Mac do not have it):

- **Send health data to Conduit** is the master switch. The first time it
  is switched on, Aegis says where the data goes (your Conduit server, and
  from there whatever AI service its assistant uses) and asks once.
- **Categories**: Activity, Heart, Sleep, Workouts, Body, Vitals. Turning
  one on opens the iOS permission sheet for just that category's types.
  iOS does not tell an app what you answered, so a type that is on but
  shows "Nothing received" under **Last sample seen** was probably not
  allowed in the Health app. Check it in iOS Settings > Health > Data
  Access & Devices > Aegis; once allowed there, its history is sent the
  next time Aegis comes to the front.
- **History** is how far back the first upload goes: 30 days, 1 year or
  everything iOS lets the app see. Daily figures for the range, hourly
  figures for the last 400 days.
- **Last upload**, how many types are **waiting** to catch up, and
  **Upload now**. Upload now also asks iOS again for the categories that
  are on, which brings up its sheet for any type it has not asked about.
- **Last uploads** lists the last three runs with how long the tailnet
  connection took to come up and how long the upload took.

What is sent, in the units the plugin stores (metres, kilograms, kcal,
minutes, bpm, ms, percent, degrees Celsius):

| Category | Sent as |
|---|---|
| Activity | Hourly and daily sums of steps, distance, flights, active energy, exercise minutes and stand hours; the three rings with their goals |
| Heart | Heart rate low, average and high by hour and by day; one daily average each of resting and walking heart rate, variability and VO2 max |
| Sleep | Each stage span, with whether a watch or the phone recorded it |
| Workouts | Activity, start, end, duration, energy, distance, average and highest heart rate. No route |
| Body | Each weight and body fat reading |
| Vitals | Daily averages of blood oxygen, respiratory rate and wrist temperature; each blood pressure reading |

Never sent: a device's name (a reading says watch, phone or other),
locations, or any type that is not in the table.

**When it uploads.** iOS wakes the app when a type that is on changes: at
once for a night, a workout or a weighing, at most hourly for the rest.
The app then reads what changed since last time, totals the hours and days
it touches, and posts one batch to `POST /api/plugins/vitals/ingest` with
the gateway token, over the same path as everything else (the embedded
tailnet when it is on, the pinned certificate either way). It also reads
when it comes to the front. History is sent newest first, only while the
app is in front or the phone is charging. Hourly and daily figures resume
where they stopped. The first read of sleep, workouts and body readings
is one piece: cut off, it starts again (nothing is lost or sent twice).

**Locked phone.** iOS does not let an app read Health while the phone is
locked. A type that could not be read is counted under Waiting and read as
soon as the phone is unlocked.

**What the server can change.** Its answer to each upload says which
categories it takes and carries the store's id. A category switched off on
the server (the Sync and privacy tile) is no longer read on the phone. A
different store id, or a category wiped on the server, sends that history
again: Health on the phone stays the source of truth.

Where each type's next read starts is saved only after the server has
acknowledged the upload, so a failed upload is simply read again. No
reading is written to disk on the phone, and nothing in the app's log
carries one: only counts, sizes and seconds.

iOS background delivery needs **Background App Refresh** on for Aegis
(Settings > General), and does not run for an app you have force-quit
until you open it again.

## Replies, notifications and the menu bar

### When a reply arrives

A finished reply, in any thread, is marked in up to three ways. Each is a
switch in Config, in the panel named after the assistant ("When Nova
replies"), and takes effect with **Save and connect**:

| Switch | Default | What it does |
|---|---|---|
| Play a sound | on | A short tone made by the app (it ships no sound files): one soft note for a reply, two rising notes for a reply that ends by asking you something. Not played while you are speaking, while the assistant is speaking, or when the reply is about to be read aloud |
| Light up the edge of the window | on | When the window is in view (always, on iPhone and iPad): the edge lights once in the accent colour for a reply, twice in amber for a question (once with Reduce Motion). It never takes a click |
| Open the menu bar conversation when the window is not in view | off | Mac only. When the window is closed, minimized, hidden, on another Space or fully covered, the menu bar conversation opens on the thread that replied. It does not take the keyboard from what you are doing. Not in kiosk mode |

On the Mac, while the window is out of view, the menu bar icon changes to a
speech bubble, or a bubble with a question mark, until you come back to the
window or open the menu bar conversation. A reply you read in the open menu
bar conversation counts as seen: nothing else happens. Demo mode plays no
cues.

Whether a reply "asks something" comes from the gateway when it says so:
Conduit asks the assistant to mark a reply that waits on you, and reports it
with the reply (`stream_end.awaiting_user`). With an older gateway Aegis
reads the text instead: the last line ends with a question, or asks one and
adds a short remark, which an odd phrasing can fool.

### Notifications from the assistant

The assistant can get your attention. When it calls the `notify` tool this
app offers, every connected device shows a system notification (the first
one asks your permission) and a row in one panel in the middle of the
Aegis window, the newest first; the rest of the window stays usable around
it. The panel is as tall as its rows, never wider than 520 points or
taller than 560 however large the window, and scrolls past that. Each row
has its level's color and the panel's edge takes the most serious one.
`info` rows clear themselves after a minute; `important` and `critical`
ones stay until you dismiss them, and on the Mac also bounce the Dock icon
(`critical` until you come back). The assistant is told, per device,
whether it was shown, so it can use another channel when it was not.

**Demo:** `--demo --demo-notify` shows one notification of each level.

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
gateway details does it on demand. Only the tailnet needs this: a dropped
[local network connection](#on-the-same-network-as-the-gateway) starts no
node, it connects again or goes over to the tailnet.

Needs Conduit with the `Device` tool (in `enabled_tools`).

### Tools this app offers the assistant

Like [node types](#node-types-this-app-adds), the things the assistant can
do through this app are declared by the app (`ClientTool.catalog`,
`AegisCore/ClientTools.swift`) and sent in `client_hello`. Conduit lists them for the agent and passes calls
here; it has no code for any of them. `notify` is the only one so far.

A tool can ask Conduit to keep a call for a device that is away and send it
when the app next connects (`notify` does). Conduit delivers such a call at
least once: one sent while the app was being suspended may have been carried
out without the answer getting back, and comes again under the same id.
Aegis remembers the ids of the last 60 calls it carried out, across
launches, and answers a repeat with "already done" without carrying it out
again, so a notification is not shown twice.

To add a tool: declare it in the catalog and carry it out in
`AppModel.runClientTool` (`App/AppModel+Device.swift`).

### Menu bar (Mac)

Aegis sits in the menu bar and keeps running when its window is closed.

- **Click** for a small conversation: the current thread, the message box
  and the microphone, without bringing the main window forward.
- **Right-click** (or Control-click) for a menu that fits the moment: the
  notifications waiting, with Dismiss All Notifications; Open Aegis; Stop
  (the assistant's) Current Work while it is working; Show Canvas or Hide
  Canvas when there is one; New Thread; Reconnect when not connected;
  Gateway Details…; Settings…; Quit Aegis.
- The icon is a bell while a notification is waiting, a speech bubble (or a
  question mark bubble) while a reply is waiting
  ([When a reply arrives](#when-a-reply-arrives)), dots while the assistant
  is working, and a struck-through shield when not connected.
- **Open Aegis** brings the window back, opening a new one if it was closed.

## Focus timer

The timer icon in the header (on an iPad and a Mac, in the window's upper
right corner) opens a small timer: 25 minutes of focus, a break of 5, and
after every fourth focus a long one of 15. The gear in it changes the lengths
and switches the sound off. Nothing starts by itself: when time is up you
start the break, add five minutes or stop. The count of sessions begins again
each day.

Your devices share one timer where the gateway offers it (`focus.v1` in
Conduit): start it on the Mac and pause it on the iPhone. The three lengths
and the day's sessions are shared too; the sound and the menu bar item are
each device's own. The device you used last is the one that rings, the other
shows the end silently, and an answer on either is the answer. If nobody
answers on the Mac, the iPhone says so after 20 seconds. Without a
connection, or with an older gateway, each device's timer goes on by itself
("Not synced" behind the gear), and they agree again on reconnecting: the
later action wins, and no session is lost or counted twice.

- **iPhone.** While it runs or is paused, the time left is in the Dynamic
  Island and on the Lock Screen, with Pause and Stop. On iOS 26 and later an
  alarm says that time is up, also with the app closed or the iPhone
  silenced; iOS asks for permission at the first start. On an earlier iOS,
  without that permission or with the sound off, a notification does, with
  the same two answers: start the next phase, or stop.
- **Mac.** The timer has a menu bar item of its own, beside Aegis's. Click it
  for the timer, right-click for Start or Pause, Reset, Skip and Show Aegis.
  When time is up a panel opens under it and stays until you answer; it does
  not take the keyboard from what you are doing. Config > Focus timer takes
  the item out of the menu bar; a notification then says when time is up, as
  it does when the menu bar has no room for the item. File > Start Focus
  Timer (Shift-Command-F) starts and pauses it too.

While the iPhone's app is not open, the gateway keeps its Lock Screen right
through Apple's push service (Conduit's docs/push.md). Two things follow from
how iOS works. An alarm the iPhone set is taken back by a background push
when you change the timer on the Mac; iOS may delay or drop such a push, and
gives none to an app you swiped away, so the old alarm can then still ring.
And macOS shows the iPhone's Live Activities in the menu bar, so the timer
can be there twice: Aegis cannot see or remove that one, but you can, in
System Settings > Menu Bar > Live Activities (macOS 27.3 or later), by
turning Aegis off.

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
- Voice, and [camera](#cameras) stills: no typing, no canvas, no widgets on
  the watch.
- Questions from the watch always go to the Main thread, whichever thread
  is on the iPhone's screen, so the answer is in the same place on every
  device.
- The watch never answers an approval. A question that reads as one
  (`yes CODE`, `no CODE`) is refused on the iPhone and not sent.
- With a gateway that streams turns to every device (`threads.live.v1`), a
  question asked while a turn already runs in Main, on any device, is added
  to that turn (or waits behind it), and the watch gets the reply that
  answers it. If a stop drops the
  question, the watch is told at once; if that turn is stopped, the watch
  is told it stopped.
- When the iPhone's connection drops while the watch waits, the question
  is not failed at once: after the reconnect the iPhone waits 8 seconds
  for the turn to come back, then reads Main's history for the answer for
  10 more seconds. With no answer by then, or with the connection still
  down after 45 seconds, the watch is told the question failed. Against an
  older gateway a dropped connection fails the question as before.

## Layout

```
Packages/AegisShared/        what Aegis and Aegis Health share
  Sources/AegisCore/     Foundation only: wire protocol, scene model, layout arithmetic, templates, home board and pages,
                         surface reducer, saved views, home devices, members and identity scope, household and relay,
                         thread list, history, memos and live turns (ThreadBoard, ThreadHistory, ThreadMemos, ThreadsLive*),
                         path parser, watch link, and every demo's data
  Sources/AegisDesign/   palette and the avatar
  Sources/AegisStacks/, AegisScene/   layouts, controls and the scene renderer
  Sources/AegisAnatomy/  how each exercise is done and what it works: the moving figure and the lit body
                         (Data/exercises.guide, a resource of the two iPhone apps; scripts/exercise-guide makes it)
  Sources/AegisTraining/, AegisFood/  the training and food logs: stores, logic, screens, sync
  Sources/AegisFitness/  what the logs need from the iPhone: Apple Health, scanner, widgets, reminders
  Sources/AegisSettings/ the settings panels both apps show
  Sources/AegisFocus/    the focus timer: its rules, tape and Live Activity
  Sources/AegisHouse/    a house plan as geometry: rooms, walls, stairs and furniture as triangles, ways on foot
  Sources/AegisWatchKit/ the workout on the watch
  Tests/                 a test target for each
Packages/AegisKit/           Aegis, the Conduit client
  Sources/AegisWatchRemote/ the watch app's conversation
  Sources/AegisKit/
    App/                 AppModel (single source of truth) and its AppModel+<area> extensions, settings, Keychain, watch relay
    Net/                 WebSocket connection, certificate trust, tailnet node, media, status and voice endpoints
    Voice/               microphone, recognition, speech output, wake word
    UI/                  home screen and pages, canvas window, chat,
                         thread bar and archive, memos, live cards, household, status sheets, menu bar
    Focus/               the focus timer's face, menu bar item, alarm and notification, and FocusSync,
                         which shares it over the gateway
Packages/AegisHealth/        Aegis Health: the app, its plugin host, and the Go library in Go/
Apps/macOS, Apps/iOS, Apps/watchOS, Apps/iOSWidgets   Aegis's entry points
Apps/Focus, Apps/FocusWidget   the focus timer's buttons and Live Activity
Apps/Health              Aegis Health's
project.yml              XcodeGen spec (the .xcodeproj is generated, not committed)
scripts/build-tailscalekit.sh
```

## Install

### Mac: download a release

1. Download `Aegis-<version>-macos.dmg` (or the same app as
   `Aegis-<version>-macos.zip`) from
   [Releases](https://github.com/jefflaplante/aegis/releases). Open the disk
   image and drag Aegis to Applications, or unzip the zip. A release built
   without the embedded tailnet is universal (Apple silicon and Intel) and
   runs on macOS 14 or later; see below for one built with it. An ad hoc
   release has no disk image.
2. A release that says "notarized" in its notes opens like any other app.
   One that says "signed ad hoc" is blocked on first launch and the warning
   offers no Open button. For those, clear the quarantine flag:

   ```bash
   xattr -dr com.apple.quarantine ~/Downloads/Aegis.app
   open ~/Downloads/Aegis.app
   ```

   Or, without Terminal: dismiss the warning, then System Settings >
   Privacy & Security > Security > **Open Anyway**.
3. To look around with no gateway, press **Try the demo** on the Config
   screen the app opens with: invented content, no network, until you
   quit. From Terminal, `open ~/Downloads/Aegis.app --args --demo` does the
   same with the canvas open (add `--demo-home` for the home screen alone).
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
make ios-install        # build, sign and install on every connected iPhone and iPad
make install            # the same for the Mac app, into Applications
```

`make ios-install` installs on every iPhone and iPad this Mac can reach,
cabled ones first, and says which ones failed. To pick, pass
`DEVICE="name or identifier"` (several separated by commas) as
`xcrun devicectl list devices` shows them. A name is matched loosely: letter
case, straight or curly apostrophes and a trailing "(1234)" do not matter,
and part of a name is enough when only one device has it. With no match it
lists the devices to choose from. A device that has never run a build from
this Mac needs one Run from Xcode first (`make ios-project`, pick the
device, Run): that registers it for signing.

`make build` and `make run` keep those settings. A plain
`xcodegen generate` drops them; run `make ios-project` again.

The watch app is embedded in the iPhone app and installs with it. If signing
the watch target fails, remove the `- target: AegisWatch` line under
`AegisIOS` in `project.yml`, regenerate, and install the phone app alone.

With a free Apple ID the install stops opening after 7 days (Run again to
renew) and at most three such apps can be installed at once. A paid
membership lifts both limits: an install then lasts a year. See
[Signing with an Apple Developer membership](#signing-with-an-apple-developer-membership)
for what changes when you move from a free Apple ID to a paid one.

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
from your certificates on every build (`make signing-status` shows which).

**Every target**

| Command | What it does |
|---|---|
| `make` / `make build` | Builds the Mac app in Release into `build/` with the embedded tailnet, signs it, clears the download flag. Fails when the tailnet did not end up in the app, as does `make ios-build`. |
| `make help` | Lists the targets. |
| `make run` | `build`, then opens the app from `build/`. |
| `make install` | `build`, then copies the app to `/Applications`, or `~/Applications` when this account may not write there. An installed copy is moved aside and replaced, never written over. Refuses while Aegis is running. |
| `make update` | `git pull`, then `run`. |
| `make ios-build` | Builds the iPhone app (with the watch app inside and the embedded tailnet), signed for your team, into `build-ios/`. |
| `make ios-install` | `ios-build`, then installs on every connected iPhone and iPad, cabled ones first. |
| `make ios-project` | Regenerates the project with your phone settings and opens Xcode. Needed for the first install, and for anything Xcode's window is for (the watch, the debugger). |
| `make project` | Regenerates `Aegis.xcodeproj` without opening it. Keeps your phone settings when `project.local.yml` exists. |
| `make tailnet` / `make tailnet-ios` | Builds the tailnet framework: Mac only, or Mac and iPhone. The builds above run these when needed, and again when the build script changes; once the iPhone slices exist a rebuild keeps them. |
| `make signing-status` | Lists the signing certificates in your keychain with their teams, and says which one signs the Mac app, which team signs the phone app and whether notary credentials are saved. |
| `make dist` | `build`, then signs with your Developer ID Application certificate and a secure timestamp, has Apple notarize the app and staples the ticket: `dist/Aegis-<version>-macos.zip`, which opens on any Mac without a warning. Needs a paid membership and `make notary-login` once. |
| `make dmg` | `dist`, then puts the notarized app in a disk image with a shortcut to Applications and a Read Me that explains demo mode, and signs, notarizes and staples the image: `dist/Aegis-<version>-macos.dmg`. This is the one to send to someone. |
| `make release VERSION=1.2.3` | The whole release from this Mac: `dmg` for that version, then tags the commit, pushes the tag and publishes the GitHub release with the notes from `docs/releases/1.2.3.md` and the notarized zip and disk image. `PRERELEASE=0` for a full release. Needs the GitHub CLI signed in. |
| `make release-upload` | Attaches `dist/`'s notarized zip and disk image (and their checksums) to the GitHub release `v<version>`, replacing files of the same name. Needs the GitHub CLI signed in, and the release to exist. |
| `make notary-login` | Saves the notary service credentials in your keychain (your Apple ID and an app-specific password), once. |
| `make signing-identity` | Creates a self-signed "Aegis Local Signing" certificate in your login keychain. Only useful without any Apple certificate. |
| `make unquarantine` | Clears the download flag on a release downloaded from GitHub. |
| `make plugins` | Builds the plugin library that Aegis Health runs (`Packages/AegisHealth/Vendor`). |
| `make health-sim` / `make health-unsigned` / `make health-build` | Builds Aegis Health for the simulator, for a phone without signing, or signed. |
| `make test` | Runs the package tests and the Go library's. |
| `make clean` | Removes `build/`, `build-ios/`, `dist/` and the generated project. Keeps the tailnet framework. |
| `make clean-all` | `clean`, and removes the tailnet framework too. |

**Options** (put them after the command, or before it as environment)

| Option | Default | Effect |
|---|---|---|
| `TAILNET=0` | `1` | Mac build without the embedded tailnet: universal, macOS 14. Needs `make clean-all` first if the framework is present. For the phone it only skips building the iPhone slices. |
| `VERSION=1.2.3` | newest `v*` tag | The version shown in About Aegis. |
| `INSTALL_DIR=/path` | `/Applications`, else `~/Applications` | Where `make install` copies the Mac app. |
| `DEVICE="name or id[,...]"` | every connected iPhone and iPad | Which devices `make ios-install` installs on. |
| `IOS_BUNDLE_PREFIX=com.you.aegis` | kept from last time | The iPhone and watch bundle identifier prefix. The Mac app's is not touched. |
| `TEAM=ABCDE12345` | the Developer ID certificate's team, else an Apple Development certificate's | The signing team for the iPhone and watch apps. Given after the command once (`make ios-project TEAM=...`), it is kept in `project.local.yml` (`AEGIS_PINNED_TEAM`; delete that line to go back to finding it). As an environment variable it applies to that run only. |
| `SIGN_IDENTITY="Name"` | Developer ID Application, else Apple Development, else Aegis Local Signing, else none | Who signs the Mac app. `SIGN_IDENTITY=-` signs ad hoc. |
| `NOTARY_PROFILE=name` | `aegis-notary` | The keychain name `make notary-login` saves the notary credentials under and `make dist` reads. |
| `KEEP_LIBRARY_VALIDATION_OFF=1` | off | Keeps the library-validation exception when signing with a team certificate (see below). |
| `XCODE_APP=/path/Xcode.app` | `/Applications/Xcode.app` | Which Xcode to use when the Command Line Tools are the active developer directory. |
| `DOWNLOADED=/path/Aegis.app` | `~/Downloads/Aegis.app` | The app `make unquarantine` works on. |

**Things that will otherwise surprise you**

- **Why signing matters.** A build signed "to run locally" is a different
  app to macOS every time, so it asks for the microphone again after each
  rebuild. Signed with one certificate, every build is the same app. The
  Makefile uses the best certificate in your keychain: Developer ID
  Application, else Apple Development (created by Xcode on the first
  device Run), else the one `make signing-identity` creates.
- **Changing who signs the Mac app makes it a new app to macOS, once.**
  The first build signed with a different certificate (for example your
  new Developer ID) asks for the microphone and speech recognition again,
  and may ask to read the saved gateway token from the keychain. After
  that it stays quiet.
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

Schemes: **AegisMac** (Xcode builds it with no signing team; `make` signs it afterwards) and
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

### Signing with an Apple Developer membership

A paid membership changes three things: Mac builds can be signed with a
Developer ID and notarized, so they open on any Mac without a warning; an
iPhone install lasts a year instead of 7 days; and the release workflow can
do the Mac signing for you.

**Once, on your Mac**

1. Xcode > Settings > Accounts: select your Apple ID. If you used it
   before joining, it now lists two teams: "Your Name" (the paid one) and
   "Your Name (Personal Team)" (the free one). They have different team
   ids.
2. Select the paid team > Manage Certificates > **+** > **Developer ID
   Application**. Only the account holder can create this one. Add
   **Apple Development** for the paid team the same way if it is not
   listed.
3. `make signing-status`. It should show the Developer ID certificate, say
   the Mac app is signed with it, and name the paid team for the phone. If
   it warns about two teams and picked the wrong one for the phone, set it
   once: `make ios-project TEAM=<paid team id>`.
4. For notarized builds: create an app-specific password at
   appleid.apple.com (Sign-In and Security > App-Specific Passwords), then
   `make notary-login` and enter your Apple ID and that password.

**Then**

```bash
make install        # Mac: now signed with your Developer ID
make dist           # Mac: notarized zip in dist/, for other Macs
make dmg            # Mac: the same in a disk image with a Read Me, to send to someone
make ios-install    # iPhone: signed for the paid team, lasts a year
```

The first phone install under the paid team goes through Xcode once more,
like the very first one did: `make ios-project`, pick the paid team for
**AegisIOS** and **AegisWatch**, and Run on the phone. That is what
registers the phone (and a paired watch) with the new team; a build from
the command line does not. Delete the old Aegis from the phone first: iOS
will not install an app from another team over it. After that,
`make ios-install` works as before.

| What | Free Apple ID | Paid membership |
|---|---|---|
| Mac app on this Mac | Apple Development or local certificate | Developer ID Application |
| Mac app on another Mac | blocked until the download flag is cleared | opens normally once notarized (`make dist`) |
| iPhone install | stops opening after 7 days, three apps at most | lasts a year |
| Library validation in the Mac app | off (no team in common with the tailnet framework) | on: the app loads only Apple's code and code signed by your team |

**What to expect when you switch**

- **The Mac app asks for its permissions once more**, because a different
  certificate makes it a different app to macOS (see above).
- **The phone app starts empty.** A new team is a new app to iOS even under
  the same identifier, so the gateway address and token have to be entered
  again.
- **The phone's bundle identifier may be refused for the paid team** if the
  free team registered it first ("cannot be registered to your development
  team"). Use another prefix, `make ios-project
  IOS_BUNDLE_PREFIX=com.yourname.aegis2`.
- **Two certificates with one name** (after renewing one) are fine: the
  first one listed by `make signing-status` is used.
- **"This operation can only be performed by the Account Holder"** when
  adding a Developer ID certificate in Xcode, on an individual membership
  where you are the holder: Xcode is using an old sign-in. Remove the
  Apple ID under Settings > Accounts and add it again (the paid team's role
  then reads Agent), or create the certificate on developer.apple.com
  (Certificates > +) from a request made in Keychain Access.
- **"Revoke certificate: your account already has an Apple Development
  signing certificate for this machine, but its private key is not
  installed"** from `make ios-install`: the account still lists a
  certificate this Mac has lost the key for, and the command line cannot
  revoke it. `make ios-project`, select the target the error names
  (AegisWatch or AegisIOS) > Signing & Capabilities, and press Revoke
  Certificate. Only development builds use that certificate; the Developer
  ID one is not affected.
- **"Build input file cannot be found: ….mobileprovision"** right after
  that: the build still remembers the old profile. `rm -rf build-ios`
  (from Xcode: Product > Clean Build Folder), then build again.
- **Library validation.** Xcode builds the Mac app with no team, so the app
  and the embedded tailnet framework share none, and the project switches
  library validation off to let the framework load. When the Makefile signs
  both with a team certificate they do share a team, so it removes that
  exception again. If the app then fails to launch with a "different Team
  IDs" message in Console, build with `KEEP_LIBRARY_VALIDATION_OFF=1` and
  report it.

**Signed releases from GitHub**

The release workflow signs and notarizes when these repository secrets
exist (Settings > Secrets and variables > Actions), and falls back to an
ad hoc signature when they do not:

| Secret | What it is |
|---|---|
| `MACOS_CERTIFICATE_P12` | The Developer ID Application certificate with its key: in Keychain Access, My Certificates, right-click it > Export as `.p12` with a password, then `base64 -i certificate.p12 \| pbcopy`. |
| `MACOS_CERTIFICATE_PASSWORD` | The password you chose for that export. |
| `NOTARY_KEY_P8` | An App Store Connect API key (App Store Connect > Users and Access > Integrations > Team Keys, role Developer), downloaded once as `.p8`: `base64 -i AuthKey_XXXX.p8 \| pbcopy`. The first time, the account holder has to press Request Access on that page before keys can be made. |
| `NOTARY_KEY_ID` | That key's id. |
| `NOTARY_ISSUER_ID` | The issuer id shown above the list of keys. |

The exported `.p12` holds your signing key. Delete the file after pasting
it into the secret. Anyone with write access to the repository can read
these secrets, because a manually started workflow runs the workflow file
from whichever branch is chosen; pull requests from forks cannot. To
narrow that, put the secrets in a GitHub Environment restricted to `main`
with yourself as required reviewer, and add `environment: <name>` to the
release job.

TestFlight is not part of this workflow: `make testflight` sends the iPhone,
iPad and watch app from a Mac (docs/app-store.md, "TestFlight").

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
| Option-Command-1 to Option-Command-9 | Go to one of the first nine home pages by number (with more than one page; not while Config or a sheet is open). The View menu lists every page |
| Option-Command-Left and Option-Command-Right | Previous and next home page |
| Control-Command-1 to Control-Command-9 | Open a saved canvas view by its place in the Views list (when the gateway lists views; not while Config or a sheet is open) |
| Shift-Command-W | Close the thread (Archive Thread when the gateway keeps the thread list) |
| Command-R | Refresh Tiles: the gateway draws the plugin tiles of the home page in view again now, and the home screen and canvas are rebuilt, images fetched again and fresh copies asked for. For new data now, a bad render or something an animation left behind |
| Shift-Command-R | Refresh Tiles on Every Page: the same, for every home page |
| Command-comma | Config (the gear in the upper right corner) |
| Shift-Command-A | Show or hide the Activity pane (the bolt in the upper right corner) |
| Shift-Command-H | Open or close Household (when the gateway offers the household space; not while Config or a sheet is open) |
| Command-period, Escape | Stop the running turn when this device started it (never one running on another device: use the Stop button) |
| Escape | With Config, Household or the Gateway or Tailnet sheet open: close it (Config closes without saving; in Household an open item goes back to the list first). With a device confirmation card open: cancel it |
| Option-Command-Q | Quit and stop the work in every thread (plain Command-Q leaves it running on the gateway) |
| Command-V, Shift-Command-V | Paste an image into the message |
| Command-plus, Command-minus, Command-0 | Text size |
| Control-Command-K | Kiosk mode |

All of them are in the View and Edit menus.

The page keys also change the page while the canvas covers the home
screen (the page changes underneath). When the macOS Zoom accessibility
shortcuts are on, Option-Command-8 toggles Zoom instead, so page 8 is then
reached through the strip or with Option-Command-Right.

Text size: Command-plus and Command-minus step through six sizes (85% to
175%) and Command-0 returns to the designed size; on the Mac they are also in
the View menu. The choice is saved on the device. Changing it rebuilds the
interface, so scroll positions reset and unsaved edits in Config are lost;
text being typed in the composer is kept.

**Try the demo** on the Config screen (shown until an address and a token
are saved) fills the app with invented content, makes no network
connection and lasts until the app is quit. It is there on the Mac, iPhone
and iPad. The `--demo` launch argument does the same from the start. Add `--demo-home` for the home screen alone,
`--demo-canvas` to open the canvas window, or `--demo-chat` for the
conversation on a narrow layout. The demo home screen has eight pages
(Home, House, Desk, Styles, Journal, Health, Board, Music); `--demo-page=2` opens on the
second, `--demo-wheel` shows the page wheel part way through a turn
(`--demo-wheel=tap` as a tap on the pill opens it), and `--demo-health` opens Config > Health sync on an iPhone. Moving a tile to
another page works in the demo without a gateway. The demo also lists
three saved canvas views (capacity, on-call, service-alpha) under Views and
Control-Command-1 to 3; opening one replaces the demo canvas.
The thread bar is the synced kind: Main and two threads, three archived
threads under ARCHIVED (one kept, one expiring, one waiting for a
summary) and a retention setting in Configuration, with renames, moves,
archives and unarchives answered locally as a gateway would. Memos, another
device's live turn and approval cards are not in the demo.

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
| CI | manual | Builds the package, runs the tests, builds for iOS and watchOS; a second job builds the embedded tailnet, runs the tests with it, and builds and launches the Mac app |
| CI, app targets job | manual | Generates the project and builds the Mac, iPhone and watch apps, unsigned |
| Screenshots | manual | Launches the Mac and iPhone (simulator) apps in demo mode; captures go to the `ci-screenshots` branch |
| Generate project | manual | Publishes a generated `Aegis.xcodeproj` to the `ci-project` branch |
| Release | manual, input `version` | Mac build, signed with a Developer ID and notarized when the [signing secrets](#signing-with-an-apple-developer-membership) are set (ad hoc otherwise), launch check, zip (and a notarized disk image when signed), pre-release `v<version>` |

To cut a Mac release: Actions > Release > Run workflow, and enter the
version (for example `0.2.0`). With the signing secrets set it publishes a
notarized zip and disk image; without them, an ad hoc zip.

To publish notarized files without putting the signing key on GitHub, do
the release from the Mac that holds the certificate. Write the notes in
`docs/releases/<version>.md`, merge them, then on `main`:

```bash
git pull
make release VERSION=0.13.0
```

It builds, notarizes and makes the disk image first, and only when that
has worked tags the commit, pushes the tag and publishes the release with
the notes, the zip, the disk image and their checksums. It refuses to run
with uncommitted changes, off `main`, or when the release already exists.
`make release-upload` replaces the files on an existing release.

## Gateway setup

Aegis needs a current Conduit `main`. The wire protocol is in
[`docs/rich-client.md`](https://github.com/jefflaplante/conduit/blob/main/docs/rich-client.md)
there.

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

### What each feature needs from the gateway

Aegis asks for features by name in `client_hello` and uses only what the
gateway takes up, so one build works against an older Conduit with less.
The current Conduit `main` has all of these. This build declares
`surface.v1`, `surface.home.v1`, `surface.home.pages.v1`,
`surface.views.v1`, `surface.list.v1`, `surface.list.v2`,
`surface.sheet.v1`, `surface.health.v1`, `session.info.v1`, `entities`,
`shared.v1`, `threads.v1`, `cameras.v1`, `cameras.wall.v1`, `cameras.events.v1`, `surface.flap.v1`,
`surface.media.v1`, `surface.rich.v1` and `surface.layout.v1` (`Capability.declared`, `AegisCore/Entities.swift`); a household
member's connection declares fewer (see [Household](#household)).
`threads.live.v1` and `turn.wait.v1` are asked for only when the gateway lists them in
`gateway_info.supports`, and `threads.memos.v1` is never declared: Aegis
reads it from `supports`.

| Needs | For | Against a gateway without it |
|---|---|---|
| `surface.v1` and the `Canvas`/`Widget` tools | The canvas and pinned widgets | No canvas or widgets arrive (not tested; the conversation does not depend on them) |
| `surface.home.v1` | The saved [home screen](#home-screen) | Not tested. Every Conduit with a home screen has it; Aegis 0.2.0, which did not ask for it, showed its tiles empty |
| `surface.home.pages.v1` | [Pages](#home-screen) | One page, no strip, no Move to page |
| `surface.views.v1` (wire revision 2, owner token) | [Saved views](#home-screen) | No saved views on the Canvas button, menu entries or keys |
| The vitals plugin with `ingest` set (`POST /api/plugins/vitals/ingest`, owner token) | [Health sync](#health-sync-iphone) | The Health sync screen says the gateway takes no health uploads; nothing is marked as sent |
| `surface.health.v1` | [Rings, spans and range charts](#rings-spans-and-range-charts) | An older gateway refuses a scene that uses them, so none arrives; nothing else changes |
| `surface.media.v1` | [Sliders, playheads and round buttons](#sliders-playheads-and-round-buttons) | The gateway sends the legacy form: − and + buttons for a slider, a still progress bar, labelled buttons |
| `surface.rich.v1` | [Tile details, thumbnails and compact charts](#tile-details-thumbnails-and-compact-charts) | The gateway sends the legacy form: no header detail, a row's lead and value in its meta and subtitle, sheet buttons as rows of a list, a chip as a label, dots as a line |
| `surface.layout.v1` | [Tile sizes and page layouts](#tile-sizes-and-page-layouts), drags kept by the gateway, Reset to default | Every page is the grid, a drag is kept on this device only, no reset; the default height for long tiles still applies |
| `session.info.v1` | [Model list, command list, context meter](#commands-model-and-context) | Typed commands work, the menu has a built-in list, the meter appears after the first reply |
| `entities` and Conduit's `home` section | [Home devices](#home-devices), live values | Device rows show as unavailable; a bound node shows its own value, dimmed |
| `gateway_info.principal` and `features` | [Member mode](#signed-in-as-a-member) | The connection is the owner's, as before members |
| `shared.v1` | [Household notes and lists](#household-notes-and-lists), [relayed messages](#relayed-messages) | No Household entry, no relay notices |
| `threads.v1` | [The same threads on every device](#the-same-threads-on-every-device): synced list, archive, retention, paged history, busy dots for other devices | Each device keeps its own list (up to 12 threads) and reads recent messages on reopening |
| `threads.memos.v1` in `supports` | The Memos tab, each archived thread's memo state, the deletion mode in Configuration | None of these (a gateway that sends no `supports` at all, but a deletion mode in its thread settings, is taken to have memos) |
| `threads.live.v1` in `supports`, with `threads.v1` | Another device's turn streaming here, *Added to the running turn* notes, **Interrupt and send**, approval cards on every device, watch answers from a turn on another device | A turn elsewhere shows as a busy dot and its reply appears when it ends; approvals are answered by typing `yes CODE` / `no CODE`; no Interrupt |
| `turn.wait.v1` in `supports` | Why a turn has not started to answer, and how many requests go first | *Thinking* |
| `cameras.v1` in `supports` (a Conduit built with `with_unifi` and `cameras` configured); for a member, only with the owner's cameras switch | [Cameras](#cameras) | A camera tile says the gateway has no camera support; the assistant is not offered the node |
| `cameras.wall.v1` (Conduit's camera wall) | [Cameras](#cameras) | The assistant pins a grid of single camera tiles; pictures have no age from the gateway and count from when they arrived |
| `cameras.quality.v1` in `supports` (a live view in the quality asked for) | [The live view](#cameras) at the camera's own resolution | The standard stream is shown at every size |
| `cameras.footage.v1` in `supports` (Conduit with `cameras.username`) | [Recorded video](#cameras) | A detection shows its still, as before |
| `cameras.events.v1` in `supports` (Conduit's stored detections); for a member, only with the owner's recordings switch | [The detections timeline](#cameras) | The tile says that this gateway does not store detections; the assistant is not offered the node |
| `media: true` in `/api/voice/capabilities`, owner token | [Sending pictures](#images) | A message with pictures is not sent, and Aegis says why |
| The `Device` tool in `enabled_tools` | [Notifications from the assistant](#notifications-from-the-assistant) | The assistant cannot call `notify` |
| `GET /api/status` | Health and host readings in the gateway details | The details show the connection only |

What this build does when the gateway takes a feature away is under each
feature: a gateway rolled back from thread lists, for example, makes Aegis
keep its own list again (see *Upgrading* under
[The same threads on every device](#the-same-threads-on-every-device)).

### Home devices on the gateway

Everything about the devices is set up in Conduit; Aegis needs no settings
and no Home Assistant or MQTT credentials of its own.

- A `home` section in Conduit's config turns home devices on and names
  their sources (zigbee2mqtt, plain MQTT topics, Home Assistant). Its
  `control` part says which devices ask first, which are locked and which
  locked ones may be controlled at all. The agent cannot change
  `home.enabled`, `home.control` or the Home Assistant settings.
- Add `Home` to `enabled_tools` so the assistant can list the devices to
  put on screen as `entity` rows and operate them. Conduit asks for your
  approval first, except for direct devices whose topics you exempted, and
  the assistant can never disarm the alarm.
- Device state and taps go only to connections with an owner token that
  declare the `entities` capability (Aegis does). An `automation` token
  gets neither.

Details: [`reference/home.md`](https://github.com/jefflaplante/conduit/blob/main/reference/home.md)
and the "Home devices" part of
[`docs/rich-client.md`](https://github.com/jefflaplante/conduit/blob/main/docs/rich-client.md#home-devices)
in Conduit.

Keep both sides current. Home devices need this app's support as much as
the gateway's: an Aegis build from before them draws nothing for `entity`
nodes, so a tile of devices appears as an empty frame. After updating the
gateway, rebuild and reinstall the app (`make install`, `make ios-install`).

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


### On the same network as the gateway

With the tailnet switch on, **Config > Tailnet > Route** decides how the
gateway is reached:

- **Automatic** (the default, also after an update): on Wi-Fi or Ethernet
  Aegis asks for the gateway on the local network first, for at most a
  second, and uses the tailnet when it is not there. On the local network
  no tailnet node is started.
- **Tailnet only**: as before.

Nothing has to be set up. Needs a Conduit that sends `gateway_info.lan`
(its `docs/rich-client.md`, "Local network route"), and one connection over
the tailnet first: that is where Aegis learns the gateway's local
addresses, their certificate and its public key. It takes these only from
an encrypted connection whose other end is known: https, or http to a
`.ts.net` name or a tailnet IP address inside the tailnet. With any other
http address it stays on the tailnet.

- **Before the token is sent** on the local network, the gateway signs a
  number Aegis has just made up, and the signature must fit that key. Over
  https the certificate must be the one learned (or, for one from an
  authority, trusted by this device). Redirects are not followed.
- **https first.** Plain http is used only with **Allow unencrypted LAN**
  on (off by default) and only to a private address. The signature then
  says the gateway is there, but the connection itself is not protected:
  someone on the network can read it, the token included, or stand in
  between. Turn on TLS in Conduit instead where you can.
- **LAN address** is for a gateway that does not know its own address, as
  in a container. It is held to the same key and certificate.
- **Anything that goes wrong** there (no answer, another certificate, a
  wrong signature, a refused token, no local network permission) means the
  tailnet, without a question. A network that failed is tried again after
  half a minute, then at longer intervals up to ten minutes, and at once
  on another network.
- **Coming and going.** Leaving the network reconnects at once. Arriving on
  it, Aegis looks for the gateway in the background and goes over when no
  reply is streaming and nothing is being sent. A running reply is picked
  up again after a change of route.
- **The same gateway.** Threads, caches and records belong to the address
  in Config, whichever way is taken. Pictures, voice, cameras and the
  health, food and training uploads follow the same rules.

The gateway details show the route, and **Diagnostics** the connect times
by route. iOS and macOS ask once whether Aegis may use the local network;
refused, it stays on the tailnet.

## Files on this device

Aegis keeps two things in files, both per identity (the gateway address
with the token, as a digest; see
[Signed in as a member](#signed-in-as-a-member)). Neither holds a token.

On the Mac the app is sandboxed, so its `~/Library` is the container's:
`~/Library/Containers/<bundle id>/Data/Library`. The bundle id is
`dev.aegis.mac` unless you changed the prefix (see [Build](#build)). A
build without the sandbox uses `~/Library` itself. The iPhone keeps the
same folders inside the app's container, which you cannot open from the
phone.

**Pictures from the gateway** are cached so a launch does not fetch again
what the last run had:

    ~/Library/Caches/<bundle id>/media/<identity>/<media id>

- One folder per identity, one file per picture, named by its media id.
  Another gateway or token reads only its own folder.
- Only pictures fetched from the gateway by media id are written, and only
  when the bytes are an image the app recognizes. Camera pictures and
  streams, pictures waiting in the message box and the demo's pictures are
  never written.
- The whole cache is held under 256 MB, all identities together. Past
  that, the files used longest ago are deleted until it is back at about
  80 percent of the cap.
- It is a cache: the system may empty it at any time, and the only cost is
  fetching again.

**The home screen** as this device last saw it, drawn at launch until the
gateway answers:

    ~/Library/Application Support/Aegis/home/<identity>.json

- One file per identity, with the tiles and the pages.
- It is written a second after the last change (at the latest ten seconds
  after the first, when changes never pause), and at once when the app
  goes to the background (on the Mac, stops being the active app) or quits.
- Earlier versions kept it in the app's defaults. The first launch of this
  version moves it to the file and removes the two defaults values, once
  per identity. A `--demo` launch reads it and moves nothing.
- A household member without a home screen has no file: the app deletes it
  when the gateway says so.

**To clear them**, quit Aegis first, then delete the folder:

| To clear | Delete |
|---|---|
| The cached pictures | `~/Library/Caches/<bundle id>/media` (or one identity's folder in it) |
| The cached home screen | `~/Library/Application Support/Aegis/home` (or one identity's file in it) |

Both come back from the gateway at the next connection. Without deleting
anything, View > Refresh Tiles (Command-R) on the Mac fetches every
picture again and writes it over the cached file, and asks the gateway for
a fresh home screen, which replaces the cached one. There is no command
in the app that only empties the home screen cache. On the iPhone,
deleting the app removes both.

**Health sync** (iPhone) keeps one small file with your switches, where
each type's next read starts, and the times of the last uploads:

    ~/Library/Application Support/Aegis/health/state.json

It holds no reading. It is left out of backups, and stays readable after
the first unlock so an upload can run while the phone is locked again.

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
- **Health data** is read only, category by category, after you switch
  it on, and goes to your own gateway only. See
  [Health sync](#health-sync-iphone).
- **No cleartext tokens.** The app refuses to connect over plain `http://`
  unless the host is loopback or the hop is inside the tailnet.
- **The canvas is data, not code.** Scene nodes are validated on the gateway
  and rendered by fixed native views. Text is rendered as text. The one web
  view is the `html` node (and SVG and GIF images), which loads nothing from
  the network; pictures come only from the gateway's media store, over the
  app's own connection (see [HTML](#html) and [Images](#images)).
- **Agent-placed buttons are user turns.** Activating an `action` node sends
  its id to the gateway, which accepts it only if that action is currently on
  screen and then runs it as a normal user message, so approvals and the
  transcript apply. Actions with a `confirm` text need a second tap.
- **Home devices are the gateway's to control.** The app holds no Home
  Assistant or MQTT credentials and talks only to Conduit, which checks
  every command against its own policy. The app sends a device command only
  for your own tap or slide on a device row; nothing the agent draws sends
  one by itself.
- **Prompts are the gateway's text.** A confirmation or code card shows
  Conduit's words, written from its own name for the device, never the
  label the agent gave the row. A row whose label differs from Conduit's
  name shows that name too.
- **Codes are typed each time.** An alarm code goes to the gateway in the
  one command it answers and is never stored, logged or shown by the app.
- **A `source` binding is display only.** A metric, gauge or spark bound to
  a device never gets a control and never sends a command; Conduit refuses a
  command for a device that only a `source` names.
- **Kiosk is not special.** A wall display holds an owner token like any
  other screen and still gets every confirmation and code card.
- **Household text is someone else's.** Notes, lists and relayed messages
  are drawn as plain text, never as Markdown or HTML, and nothing in them
  opens. A relayed message is a notice: it is not put in a conversation and
  nothing is sent because of it.
- **A member's limits are the gateway's.** The app hides what a household
  member cannot use, but Conduit decides: a member's token cannot reach the
  owner's sessions, home screen or devices whatever the app sends.

## Verification

| Area | State |
|---|---|
| `AegisCore` (protocol, reducer, parser) | Unit tests pass in CI |
| Home devices, live values, scenes and scripts | The decisions are unit-tested in `AegisCore`: decoding, what a row shows, what a tap sends, guesses and their revert, confirmations, codes and timeouts, alarm states, held values, the thermostat, live values and spark lines. The SwiftUI rows, the card and VoiceOver labels are not covered by tests. No run against a live gateway or real devices is recorded |
| Reply cues, notifications, client tools | Reply kinds, the generated tones, notification lifetimes and de-duplication of repeated calls are unit-tested. The sound, the flash and the menu bar opening are not covered by tests |
| Wake word | Phrase matching is unit-tested. Microphone, recognition and end-of-request timing have never been run (CI has no microphone) |
| Home pages | Decoding (pages, a tile's page, the `home.pages` op, placement-only tiles, lenient and older frames), which page each tile is on and in what order, the page in view and its fallback, page numbers and stepping, the `surface_place` frame, the shown-at-once move and its rollback, and the single resync for an unknown page are unit-tested in `AegisCore`. The pager, the strip, the keys, the menu items and the tile menu compile in CI; they have not been seen on screen, swiping has not been tried on a trackpad or a touch screen, and how it shares gestures with sliders, steppers and tables wide enough to scroll sideways inside a tile has not been checked on a device. Nothing has been run against a gateway with pages |
| Saved views | Decoding, list replacement, numbering, request ids, which errors remove an entry or hide the feature, the confirmation after a reconnect and the demo views are unit-tested in `AegisCore` (`SavedViewsTests`). The Views button, the menu, the View menu entries and the Control-Command keys compile in CI and have not been seen on screen. Not run against a gateway |
| Household members, household space, relay | What a member may use (`MemberAccess`), what the hello declares, identity scope and the owner's carry-over, the member home and shared tiles, the household list state and relay inbox are unit-tested (`MembersTests`, `IdentityScopeTests`, `HouseholdTests`). The badge, Household, the relay banner, mute and the system notification compile in CI and have not been seen. Not run against a gateway with members |
| Synced threads (`threads.v1`) | The list reducer, the queue of edits, adoption, the sync/local decision, archive state and retention are unit-tested (`ThreadSyncTests`, `ThreadAdoptTests`, `ThreadSyncPolicyTests`). The thread bar menu, archive sheet and retention setting compile in CI. Not run against a gateway; never tried with two devices |
| Paged history, archived transcripts, memos | Paging, catch-up, the transcript merge and its bounds, ranged reads and memo text are unit-tested (`ThreadHistoryTests`, `TranscriptMergeTests`). The views compile in CI. Not run against a gateway |
| Live mirror, steering, interrupt, approvals (`threads.live.v1`) | Ordering by `seq`, gaps, steering notes, interrupt choice, stop confirmation, answer routing for the watch and voice, and approval card states are unit-tested (`ThreadsLiveTests`, `ThreadsLiveAnswerTests`, `ThreadsLiveApprovalTests`). The app glue (`AppModel+ThreadsLive.swift`, `AppModel+LiveState.swift`) and the card strip (`LiveViews.swift`) only compile. Not run against a gateway; never tried with two devices or the watch |
| Why a turn waits (`turn.wait.v1`) | Frames, wording, presence and the end of a wait are unit-tested (`TurnWaitTests`, `OwnTurnFramesTests`). Seen in the iPhone simulator, as the owner and as a member, against a Conduit built from the matching branch. The spoken note, VoiceOver and the watch have not been tried on devices |
| Cameras | Node decoding, ids, failure states, refresh pace, the camera wall's order, layout and picture states, the proxy's request parsing, the watch messages and the picture shrinking are unit-tested (`CameraTests`, `CameraWallTests`, `CameraProxyTests`, `CameraThumbnailTests`, `WatchLinkTests`). Seen in the iPhone simulator against a Conduit built from the matching branch and a stand-in NVR: tiles refreshing and the live view playing, about 2.5 s behind. The camera wall and its states were seen in the Mac app and the iPhone and iPad simulators the same way, with the stand-in limiting requests, hanging and going away. Used with a real UniFi Protect console on a Mac and an iPhone. Not yet tried on a watch |
| Kiosk mode, iPad | Seen in captures: Mac full screen, iPad simulator. Display-sleep prevention and the long-press exit not exercised |
| Networking, voice, UI | Compile in CI; UI seen in demo mode only (Mac app, iPhone simulator). Networking has run only in the one iPhone session noted under the tailnet; voice never run. SwiftUI views are not covered by tests |
| Watch module and iPhone relay | Compile for watchOS and iOS in CI; never run on a watch |
| App targets (`project.yml`) | The Mac app is built with the tailnet and launched in demo mode by CI when it is started by hand. The iPhone and watch apps are built (unsigned) only by the manual app targets job, not on pull requests. Signing and install on a real iPhone or watch untested |
| Signing (`scripts/signing.sh`, `sign-mac-app.sh`, `notarize-mac-app.sh`) | Run on one Mac with a paid individual membership: `make install` signed with a Developer ID (the app launches and connects with library validation back on), `make notary-login`, `make dist` (accepted by Apple, stapled, Gatekeeper reports "Notarized Developer ID", and the unzipped copy runs), and `make ios-install` on one iPhone under the paid team. The certificate and team choice and the signing order are also tested against stand-ins (`scripts/test-signing.sh`, run by CI), and CI signs the built Mac app again ad hoc and launches it. Not run: `make dmg` with a real certificate (CI builds the unsigned image and checks what is in it), the release workflow's signing steps (no secrets are set), a renewed certificate with a duplicate name, the watch |
| TailscaleKit integration | Written against libtailscale `da5e102`; compiled, linked and launched on the Mac in CI; seen working on one iPhone against a live gateway |
| WebSocket through the tailnet SOCKS proxy | Seen working only in that iPhone session; relies on `URLSessionConfiguration.proxyConfigurations` applying to WebSocket tasks |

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

### Measuring performance

The app times its own work (connecting, reading frames, streaming and
drawing a reply, pictures, device states) as signposts for Instruments and
as counters and histograms shown under Config > Diagnostics. What is
measured, the subsystem and signpost names, and how to compare two builds
are in [`docs/performance.md`](docs/performance.md). The registry, its
percentiles, the export and the gateway-clock arithmetic are unit-tested
(`MetricsTests`, `StreamTimelineTests`); the signposts and the Diagnostics
view compile and have not been looked at in Instruments or on a device.

### Not yet verified on a device

**Rings, spans and range charts** have been seen in the iPhone simulator
and on an iPhone against a test gateway (the rings, the sleep lanes and a
chart's reference line). Not on a Mac or an iPad.

**Health sync** has run in the simulator and on one iPhone against a test
gateway on the local network, with the tailnet off. Seen there: a first
upload of years of history in all six categories, the readings from a
walk with the phone locked arriving after it was unlocked, and an upload
on coming back to the front. Not yet seen: a background wake, how long
the tailnet takes to come up inside one, a force-quit app, Background App
Refresh switched off, and whether wakes survive a restart of the phone.

Everything from home pages onward (pull requests #31 to #36) was written
without a Swift toolchain. CI compiled it for macOS, iOS and the watch
module and ran the `AegisCore` tests; nothing more. In particular:

- **Never seen on screen:** the page strip and pager, swiping between pages
  next to sliders and steppers, Move to page, the Canvas button's hold and the saved-view list, the
  press particles in motion,
  the member badge and member home, Household and the relay banner, the
  thread bar's context menu, Rename, the archive and Memos views, the
  Retention setting, **Earlier messages** and **Show full message**, the
  live mirror's device line, the stop confirmation, **Interrupt and send**
  and the approval card strip. The manual Screenshots workflow has page-2
  captures that have not been looked at.
- **Never run against a gateway:** home pages, saved views, members and
  the household space, relay, thread sync, paged history, memos and the
  live features. The wire follows Conduit's `docs/rich-client.md` and was
  checked frame by frame against Conduit's code, not against a running
  gateway.
- **Never tried with two devices:** anything that depends on another
  device: Main moving after `/topic` on another device, archive and undo
  across devices, adoption when another device already chose Main,
  another device's turn streaming here, stopping it, and answering an
  approval on one device after another answered it.
- **Never run on a watch:** watch questions going to Main, a watch
  question added to a turn on another device, the waits after a dropped
  connection, and the refusal of an approval answer from the watch.
- **Keys:** Option-Command and Control-Command digits on the Mac and with a
  hardware keyboard on iPad have not been pressed; whether a system
  shortcut takes any of them is not known beyond the Zoom note above.
- **VoiceOver:** the labels, actions and announcements added for pages,
  threads, Household and cards have not been heard.
