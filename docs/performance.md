# Measuring performance

Aegis measures its own work in two ways, fed by the same call sites
(`Perf` in `AegisKit/App/Perf.swift`):

- **Metrics** kept in memory since launch: counters and histograms with
  fixed buckets (`AegisCore/Metrics.swift`). Read them in the app under
  **Config > Diagnostics > Open diagnostics**.
- **Signposts**, which cost a check when nobody is recording and show up
  as intervals and events in Instruments.

Neither holds message text, media ids, tokens, hostnames, thread titles or
entity names: only sizes, counts, durations and labels from a fixed list.
`MetricsTests` fails when a metric or a label is added without being added
to the list in the test.

## In the app

Config > Diagnostics > Open diagnostics lists every metric something was
recorded in (the rest behind "Show metrics with nothing recorded") with
its count, median (p50), 95th percentile and largest value since launch or
since **Reset**. **Copy as text** and **Share** give the same numbers as plain
text. The view reads the registry once a second while it is open and does
nothing while it is closed.

Percentiles are estimated from the buckets (a value is placed evenly
inside its bucket and kept within the smallest and largest value seen), so
read them as "about". The largest value and the count are exact.

**Last turns** lists the last 8 streamed replies with the gateway's
`trace_id` when it sends one (1 to 128 letters, digits, `_` or `-`;
anything else is not kept). That id is the gateway's own random id for
the turn: search the gateway's logs for it to see the same turn from the
other side. It is kept in memory only, is not a metric, and appears in the
copied text on lines that start with `turn correlation_id=`. Each line
ends with `hitches=` and, when there were any, `worst_hitch_ms=`: the
main-thread hitches that fell in that reply (see `main_hitch_streaming_ms`).

## What each metric answers

Durations are milliseconds on this device's monotonic clock.

| Metric | Answers |
|---|---|
| `connection_attempts_total`, `connection_reconnects_total` | How often the socket connects, and how many of those followed a drop or a failure |
| `connection_handshake_ms` (by route) | Connect start to the WebSocket being open: name lookup, TCP, TLS and the upgrade |
| `connection_first_frame_ms` (by route) | Connect start to the gateway's first frame, when the app goes online |
| `connection_ready_ms` (by route) | From the app setting out to connect to being online: the look on the local network, the tailnet node coming up and the connect. Routes are `direct`, `tailnet`, `lan` and `lan_plain` |
| `connection_lan_check_ms` (by result) | Asking the gateway on the local network to prove itself; `failed` when none did in time |
| `frame_decode_ms`, `frame_bytes` (by frame type) | What decoding one inbound frame costs, and how big frames are |
| `stream_send_to_start_ms` | A message handed to the socket to its `stream_start` |
| `stream_first_text_ms` | A message handed to the socket to the first `stream_delta` frame: time to first text as this device sees it. A gateway that gathers deltas before sending adds its gathering time (up to 25 ms) |
| `stream_duration_ms` | `stream_start` to `stream_end` here |
| `stream_gateway_duration_ms` | The same turn on the gateway's clock (last `t_ms` minus first). Next to `stream_duration_ms` it says how much of a turn was delivery |
| `stream_deltas_per_turn` | How many `stream_delta` frames a reply is. Frames, not the model's tokens: a gateway that gathers deltas sends fewer, larger frames for the same reply |
| `stream_flush_wait_ms` | From the first streamed text of a batch arriving to its flush into the transcript beginning. Only text starts it (not an empty delta, a tool event or any other frame). It is what was left of the 40 ms redraw interval in `StreamCoalescer` plus `stream_flush_late_ms` |
| `stream_flush_late_ms` | How long after it was due a flush began: its timer ran late, or the main thread was busy. 0 for a flush on time, or one another frame asked for early. This is the part of the wait that is not the redraw interval |
| `stream_flush_apply_ms` | What one flush costs on the main thread: text into its rows and the transcript published |
| `stream_flush_bytes`, `stream_flush_deltas` | How much text and how many `stream_delta` frames one flush gathers |
| `stream_jitter_ms`, `stream_jitter_worst_ms` | For consecutive frames of a turn, (receive interval here) minus (send interval at the gateway), when later: delivery delay and queueing. The worst of each turn is kept too. It is per frame and about the frame's `t_ms`, whatever the frame carries |
| `stream_clock_resets_total` | A turn's `t_ms` went backwards (the gateway restarted). That interval is thrown away, and the turn gets no gateway-side duration |
| `render_markdown_blocks_ms`, `render_markdown_blocks_bytes` | Splitting a text into Markdown blocks each time its view is drawn; grows with the reply |
| `render_markdown_inline_ms`, `render_markdown_inline_bytes` (`growing`, `settled`) | Reading one block's inline Markdown. `growing` is the block a streaming reply is still adding to, read at every flush; `settled` blocks are read once and kept |
| `history_page_ms`, `history_page_rows` | A history page asked for to its rows being in the transcript, and how many rows. The time is the three below together |
| `history_page_queue_ms` | Asked for to the request written to the socket: time on this device before it left (the send starting on the main thread, encoding, the socket taking it) |
| `history_page_round_trip_ms` | The request written to the socket to the answer read from it: the network both ways and the gateway, with whatever the gateway did first on that connection |
| `history_page_apply_ms` | The answer read from the socket to its rows being in the transcript: decoding, waiting for the main thread, the merge |
| `history_page_merge_ms` | The work of putting the page's rows in the transcript once the main thread took it up. It is inside `history_page_apply_ms`; what is left of that is waiting for the main thread |
| `history_catch_up_threads_total` (`read`, `skipped`) | After a reconnect, threads read again against threads left alone |
| `history_own_turn_page_total` (`read`, `skipped`, `read_after_list`) | Whether the page after this device's own turn was read, skipped, or read once the thread list disagreed |
| `media_loads_total` (`memory`, `disk`, `network`, `joined`, `failed`) | Where pictures come from. `joined` waited for a load already under way |
| `media_load_ms`, `media_load_bytes` (`disk`, `network`) | What a disk read or a fetch costs |
| `media_image_decode_ms`, `media_image_decode_bytes` | Decoding a picture for the place it is drawn in |
| `sheet_open_ms`, `sheet_open_*_ms`, `sheet_open_bytes`, `sheet_opens_total` (`opened`, `failed`, `no_answer`, `closed`) | From the tap to a plugin's sheet being drawn, in parts; see [Reading a slow sheet](#reading-a-slow-sheet) |
| `camera_snapshot_ms`, `camera_snapshot_bytes`, `camera_snapshot_failures_total` | Camera snapshots |
| `entity_state_ms` (`applied`, `skipped`), `entity_state_entities` | An `entity_state` applied and published, or skipped because the store's revision did not move |
| `home_cache_write_ms`, `home_cache_bytes` | Encoding and writing the home screen's file (off the main thread) |
| `thread_switch_ms` (`select`, `swipe`) | A thread chosen to the end of the run loop pass that commits its first frame |
| `main_hitch_ms` | Stretches of 50 ms or more in which the main thread did not return to its run loop |
| `main_hitch_streaming_ms` | Those of `main_hitch_ms` whose stretch overlaps a reply streaming: a turn was between its `stream_start` and its `stream_end`, or its `stream_end` was handled in the stretch |
| `main_pass_ms` | Every stretch of work on the main run loop (a pass can be two), up to 5 s. Its `sum` against the time measured is the share of the time the main thread was busy: an idle app is a few percent, and one near 100% has something drawing it again all the time |
| `publishes_total` (`model`, `transcript`, `entities`, `cameras`, `voice`) | Times an observed object said it changed, by which. Every view that watches it is run again; `model` is watched by nearly all of the interface |
| `view_bodies_total` (`interface`, `home`, `tile`, `canvas`, `chat`) | Times a view's body was run: the whole interface, the home screen, one home tile, the canvas, the conversation column. Against `publishes_total` it says who redraws what |

`thread_switch_ms`, `main_hitch_ms`, `main_hitch_streaming_ms` and `main_pass_ms` come from an observer on the main
run loop. They see time on the main thread; they do not see the render
server or whether a frame made its deadline. Use Instruments' Hitches for
that. A stretch longer than 5 s is not counted as a hitch: it is the app
having been suspended, or a run loop run inside the main one (a menu, a
system panel), not one blocked pass. A real block that long is missing
from `main_hitch_ms`; Time Profiler shows it.

### A main thread that is busy all the time

`main_pass_ms` with a `sum` near the whole time measured, and hitches
whether or not anything is happening, is the interface being drawn again
for every frame. Anything animated by a `TimelineView` has the system look
over its whole view tree for each frame, and the cost grows with what is in
the tree (tiles, a canvas of tables), not with what moves. So nothing
that lasts is driven by the frame clock in the interface (a press's spark
and a tile waiting for its device are, for the moment they show):

- The avatar is drawn in the window's own small tree, under the interface,
  which is a view tree of its own (`RootView`, `OwnTree`).
- A dot or an edge that pulses is a layer animation (`Breathing`).
- A clock or "3 min ago" around a lot of views (the home screen, a tile)
  is a timer that sets the view's own date (`Ticking`), not a
  `TimelineView` with a periodic schedule. One around a line of text can
  stay a `TimelineView`: it asks for no frames by itself.

A `TimelineView(.animation)` that stays on screen inside the interface
brings the cost back. Check with Time Profiler: the main thread under
`ViewGraphRootValueUpdater.render` for most of its samples is this.

### The thread bar's dots

A window that stops answering with several threads at work was this (two
freezes on the Mac, the second sampled). The main thread was in layout for
every sample: two thirds of it under the thread bar's `ViewThatFits`, a
third inside `Breathing`'s answer to "how big are you".

The bar tries its chips with titles and then with numbers, and the stacks
around it ask again for each of their own passes, so one pass of the
window asked a chip's dot its size along dozens of paths. SwiftUI keeps no
answer for a platform view, and the dot answered by asking its hosting
view for `fittingSize`, which builds an Auto Layout engine each time and
leaves it to be freed when the run loop next turns. With the main thread
never back at the run loop, nothing was freed: the app held 32 GB.

So a size that is asked for in layout costs nothing:

- `Breathing` takes its content's size from the caller where it is known
  (the dots are 6 points), and otherwise measures the content once each
  time it changes and keeps the answer. It never asks Auto Layout.
- `BreathingTests` lays the bar out again and again with threads at work
  and fails if a dot is measured at all.

Any `NSViewRepresentable` or `UIViewRepresentable` inside a `ViewThatFits`
or a few stacks deep wants the same care in its `sizeThatFits`.

That made each pass cheaper and did not end the freeze: it came back the
same day with no dot in the stack. What the two freezes share is the
conversation's lazy rows being placed again and again inside one turn of
the run loop (`LazyLayoutCacheItem.AllItemsPhaseMutation` applied on every
pass), right after a thread was chosen, with its transcript still blank;
the second also has the Mac's selectable text (`SelectionOverlay`) updated
on each pass and asking for layout again. It does not happen on iOS, does
not happen every time the same thread is opened, and no invented
conversation has made it happen in a test. The cause is not known.

A third freeze (0.29.0, mid-reply, about a second after a tool call, no
thread chosen) had the main thread in the thread bar again: its
`ViewThatFits` of the collapsing row and a scrolling row of numbers,
measuring the scrolling row down to a chip's title. With the collapsing
row each chip is itself a `ViewThatFits` of two chips, and the stacks
around the bar ask again for their own passes. The bar is now one
collapsing row inside a scroll view that is told the width it is seen in
(`CollapsingChipRow.width`), so a pass measures one row. In
`ThreadBarLayoutTests` a chip is asked its size about 6 times a pass,
down from 11 to 14; the test fails above 8.

It came back on 28 December (0.34.0, build 693): five seconds after a tool
call in a reply, on the Journal page, with nothing chosen and no camera
open. A full core, and from 760 MB to over 6 GB. The samples of it, and
those kept from 21 December, have `AllItemsPhaseMutation` again: each pass
of the lazy stack queued another. What these freezes share is the
conversation's lazy stack, so there is none any more: the conversation is
an ordinary stack of its newest rows (`TranscriptWindow`), and "Earlier
messages" adds a page of the ones above. Rows that are all built have no
such mutation to queue.

What starts it is still not known, and the change is not a cure that was
seen to work: the freeze could not be made to happen. `TranscriptSoak`
puts a conversation through replies, tool calls, approvals, resizes,
history merged in and scrolling, at random, and says when the main thread
stays away for eight seconds. The lazy stack went through about 190,000
such steps without freezing, in the chat column alone and in the whole
window. Its window is behind the others and not the key window, and its
conversations are invented. A freeze after this one with
`AllItemsPhaseMutation` in it is from another lazy stack; one without it is
another freeze.

### A hang

When the main thread has not answered for five seconds, the app writes the
stack of every thread, the main thread's first, to
`Application Support/Aegis/hangs/hang-<date>-<time>.txt` (on the Mac under
`~/Library/Containers/<bundle id>/Data/Library`), and the ten newest are
kept (`HangWatchdog`). The file is there after a force quit and needs no
administrator to read, where the system's own hang reports do. If the
main thread answers again the file ends with after how long: a long
hitch, not a hang. Still silent at twice and four times the silence (10
and 20 seconds), the main thread's stack is added again with the memory
("main thread, again"): the same frames each time point to work going
round, frames that move on to one long pass.

A report also says what came before it (`HangTrail`): the kinds of the
last frames from the gateway, a thread chosen and how many rows it had, a
page of history put in, each with how many seconds earlier. A freeze
depends on what the conversation was doing just then, and the stacks do
not say.

A report has addresses, each with its image and offset and the nearest
symbol, the names of threads, and those kinds and counts: nothing written
or received, no ids.
Swift symbols are as the binary has them (`swift demangle` reads them);
`atos -o <the build's dSYM> -l <load address>` gives lines.

The stacks are read by a few lines of C (`AegisStacks`): a thread is held
still while it is read, and may be holding the allocator's lock or the
Swift runtime's, so nothing between holding it and letting it go may
allocate or call into a runtime.

### A hitch for every tool call

Hitches of a tenth of a second and more, a few a second while a reply
streams and none while only text arrives, are the model's change notices.
`publishes_total` (`model`) against `main_hitch_ms` says so: about one
hitch for each. The model says it changed for every tool call, every
thread's state, every notice, and whatever watches the model is built
again each time. Three things made each of those cost the whole window,
and none of them may come back:

- **The scene watches nothing.** The app's scene (`AegisMacApp`,
  `AegisIOSApp`) holds the model and does not watch it. A scene built
  again hands the window its surroundings anew, and a view tree of its own
  inside the window (`OwnTree`) then takes them as changed and goes over
  every text and redraws every panel in it. The window's root (`RootView`)
  does not watch the model either. Menus that follow the model watch it
  in views of their own.
- **One op of the home screen says so once.** A write to a published value
  says the model changed, whether or not the value did, and an animation
  around it lays the window out for as long as it runs. What an op may
  settle (a drag, a move, a closed tile) is written only when it did.
- **An environment value can be compared.** One that cannot (a function)
  is taken to have changed each time it is set, and every view that reads
  the environment is looked at again. `MediaFetch` is equal to another of
  the same owner for that reason.
- **The home screen and the canvas do not watch the model.** They are
  built again when what they show changes (`HomeInputs`, `CanvasInputs`;
  a sheet over the home screen, its rows and the op's revision are not
  among it),
  and in the wide layout they are a tree of their own (`Stage`), so the
  conversation's changes go over the conversation only. A view of theirs
  that reads something new of the model's must add it to those inputs, and
  one that reads something new of the environment must have it handed on
  in `StageTree`.

`view_bodies_total` names what was built again: `home` and `tile` that
rise with `publishes_total` while the home screen shows the same are this
problem. `Aegis --demo --demo-load` reproduces it without a gateway: a
canvas and a home screen six times the demo's, and a reply of 1,080 frames
with a tool call every half second, over and over. It prints the metrics
to standard output every 30 seconds. On the machine this was fixed on, in
30 seconds of that: 54 hitches (median 198 ms, longest 452 ms), the main
thread busy all of the time and 254 flushes of text before; no hitch, the
longest pass 47 ms, the main thread busy 55% of the time and 704 flushes
after.

A tile is a view of its own as well (`HomeTileView`), compared by what it
shows (`HomeTileInputs`): a tile that reads something new of the model's
must have it added there. Before that, one tile's change built all 91
tiles of that home screen again in one pass of 250 to 310 ms; now it
builds the tiles that differ (two to four) and the longest pass in a
minute of the same demo is 56 ms.

What a tile compares must be the tile's own. The states of rows and the
row actions on their way are kept for the whole home screen, and each tile
is given only those of its own rows: with all of them, one row's change
built every tile again.

A hitch of `main_hitch_streaming_ms` is counted while any reply streams,
in any thread; a turn's line under Last turns counts its own. Diagnostics
lists the replies still streaming with their hitches so far, and the two
add up with those.

### A hitch for every line of a reply, in a long conversation

Hitches of 75 to 100 ms a few times a second while a reply streams, with
`stream_flush_apply_ms` under a millisecond and few `view_bodies_total`,
are layout: the time is in the system's own layout code, not in any view's
body. A sample of the main thread shows it (`sample Aegis 10`): stack
layout under the conversation's scroll view, many levels deep.

The conversation was one stack of every row. Each line the reply grew by
changed the height of the last row, and the stack then asked every row
where its leading edge was, which a row answers by laying itself out again
down to its last paragraph. The cost grew with the length of the
conversation, so the short demo never showed it. Now:

- only the newest rows are built and laid out, not all of them. This was a
  lazy stack, until it was given up for the freezes above; now it is the
  newest 24 to 36 rows, fewer when they are long (`TranscriptWindow`);
- streamed text is told to the one row it belongs to (`LiveText`), not to
  the transcript, so a flush does not have the rows compared;
- the column is built again when its rows change, not for each thing the
  model says (a tool call).

The load demo opens with 160 earlier messages (headings, lists, a table,
code) so that this is measured. 30 seconds on one Mac, a delta every 37 ms
and a tool call about every half second:

| | One stack of every row | Lazy rows, live text |
|---|---|---|
| `main_hitch_ms` count | 105 | 3 |
| `main_hitch_ms` p50 | 75 ms | under 50 ms for all but 3 passes |
| `main_pass_ms` sum of 30 s | 30.1 s | 17.1 s |
| flushes that reached the screen | 460 | 693 |

A view that is compared before it is built again (`.equatable()`) must
not also watch an object. The conversation column did both: a message
sent tells the model and the transcript at once, the comparison found the
column the same, and the rows built for the transcript's sake were
dropped, so the message showed only when the thread was shown again. The
compared views now watch nothing and hand what they are given to a view
below that does the watching. With rows reaching the screen as they
should, the load demo counts 6 stretches of 50 ms or more in 30 seconds
(longest 73 ms), not the 0 to 3 measured while some were being dropped.

### The avatar's share of the main thread

Sitting still, the app spends part of every frame on the avatar. A sample
shows two parts: its drawing code and the view update around it, and under
`-[RBLayer display]` the turning of its stroked curves into pixels. The
second part is now done off the main thread (the canvas renders
asynchronously); the drawing code still runs on the main thread, where its
clocks are kept. Plain demo, 10 seconds sampled, one Mac: the main thread
was busy 21 to 24% of the time before and 18% after, with the process's
whole CPU use about the same (24 to 26% before, 26 to 29% after). On a
larger avatar at work the pixel part was 14% of the main thread.

### The avatar drawn by the GPU

On the Mac, the iPhone and the iPad the avatar is drawn with Metal
(`CoreMetalAvatar`): the tangle's shape is given to the GPU once, a frame
costs the app the cells' positions and a handful of numbers, and those are
worked out on a thread of the avatar's own when the display asks for a
frame. The canvas avatar is still what the watch, stills and tests draw,
and what is drawn where Metal cannot be set up or its shaders do not
compile. To go back to it: `Aegis --canvas-avatar` at launch, or Config >
Avatar, which applies at once.

It draws everything the canvas avatar draws, by the same numbers: halo and
inner glow, fibres, dendrites, cells and flares, the fibres a firing cell
lights and the signals along them, a phase's arcs, ripples or dashed ring,
the motes for work elsewhere and an event's ring, with round line ends.
What glows is drawn a second time into a picture of its own, blurred
across and down, and laid under the sharp drawing.

Plain demo sitting still, 10 seconds sampled, one Mac:

| | Canvas | Metal |
|---|---|---|
| main thread busy | 16% | 1 to 2% |
| the process's CPU | 26 to 28% | 13% |

Under the load demo the main thread is about as busy either way (some 15 s
of 30): there the conversation is most of the work.

To compare the two by eye, `AEGIS_SNAPSHOT_DIR=<folder> swift test --filter
testRenderBothAvatarsSideBySide` writes every phase at one instant, canvas
on the left and Metal on the right, at 280 and at 44 points. What still
differs: one blur width serves every glow (the canvas uses a width per
kind of thing, 2.5 to 4 hairlines), so an event's ring glows a little
tighter and a cell's a little wider; a firing cell's flare is a soft disc
worked out in the shader, not a blurred one; and the halo's gradient is
not dithered.

### Ridgeline

The Ridgeline tile measures itself. Tap its caption to show, once a
second: frames drawn a second, the share of one core the frames took on the
main thread (`draw`), the share of the GPU's time (`gpu`), the share of one
core the spectra took on the audio thread (`fft`), and the whole app's CPU
for comparison (`app`). Every frame and spectrum also goes into
`ridgeline_frame_ms`, `ridgeline_gpu_ms` and `ridgeline_spectrum_ms` in
Diagnostics. The CPU figures are each thread's own CPU time, so waiting
for a drawable or for the GPU is not counted.

What it costs, release build, one Mac (Apple silicon), from the cost tests
(`swift test -c release -Xswiftc -enable-testing --filter
'RidgelineTests/testCostOfAFrame|RidgelineCostTests'`):

| | per frame or spectrum | per second |
|---|---|---|
| a frame, 1800 x 640 px, 4x MSAA: CPU | 0.02 ms | 0.07% of a core at 30 fps |
| the same frame: GPU | 0.22 ms | 0.7% of the GPU at 30 fps |
| a spectrum (2048-point FFT, 64 bands, shaping) | 0.007 ms | 0.02% of a core at about 23 a second |
| the whole tap, 48 kHz stereo in 1024-frame blocks | | under 0.15% of a core |

When it does nothing: with listen off, or once the lines have settled flat
with no sound, the view is paused and nothing is drawn, so `draw` and `gpu`
are 0. With listen off the input is closed too. Listening to silence keeps
the input open (to hear the music come back): that is the audio engine's
I/O thread plus a spectrum about 23 times a second.

Not in these figures: what the window server spends putting the view on
screen (the view is not opaque), and the audio engine's own I/O thread.

### Reading the stream's waits

Text that streams in is shown at most once per 40 ms. The first text
after a pause is shown at once; text that arrives within 40 ms of a flush
waits for the rest of the interval, on a timer. A timer runs when the
main thread is free, so text that arrives after a flush was due asks for
it at once instead of waiting for the timer: in a burst of frames the
flush is not held behind the burst.

- `stream_flush_wait_ms` near or under 40 and `stream_flush_late_ms` near
  0: text waits for the redraw interval and nothing else.
- `stream_flush_late_ms` large: flushes begin late. With
  `main_hitch_streaming_ms` large too, the main thread is busy between
  flushes (drawing the reply so far: see `stream_flush_apply_ms` and the
  `render_markdown_*` metrics); without, the timer itself is late.
- `stream_jitter_ms` large and the two above small: the text arrived
  late, and was shown as soon as it came.

### Reading a slow history page

`history_page_ms` is the sum of its three parts. Requests are not sent one
after another: each goes to the socket as soon as it is asked for, and
only "what was written since" for one thread waits for the same thread's
earlier request of that kind. A large `history_page_queue_ms` or
`history_page_apply_ms` is this device (the main thread was busy when the
page was asked for, or when it came back, as it is at the end of a long
reply); a large `history_page_round_trip_ms` is the network or the
gateway, including requests the gateway answers in order on one
connection (after a reconnect every thread is opened again before the
pages are asked for).

### Reading a slow sheet

`sheet_open_ms` runs from the tap on a row or button being handled to the
sheet being drawn, and is the sum of four parts:

| Part | From | To |
|---|---|---|
| `sheet_open_queue_ms` | the tap handled | the socket took the request |
| `sheet_open_round_trip_ms` | the socket took the request | its answer was read from the socket |
| `sheet_open_main_wait_ms` | the answer read | the main thread took it up (decoding included) |
| `sheet_open_draw_ms` | the main thread took it up | the end of the pass of the main run loop that put the contents in the window |

The round trip is the network and the gateway, and the gateway logs its own
share; the others are this device. `sheet_open_build_ms` is inside the
draw: until the sheet's view was built with the answer in hand. "Drawn" is
when the contents, not "Opening…", were in the window's tree of views and
the pass that put them there had committed them to the system. It says
nothing of an animation that then stands still. The frame reaches the screen a
little later, the panel then grows to its content's height, and the
sheet's pictures come when they are loaded: none of that is in it.

`sheet_open_tap_wait_ms` comes before all of these and is not in the sum:
the system's stamp on the click or key to the app handling it, which grows
when the main thread was busy as the user clicked. It is measured on the
Mac only. On the iPhone and iPad a tap that waited is not seen here.

The parts are of sheets that opened. `sheet_opens_total` counts the rest
too: `failed` (refused), `no_answer` (nothing in 10 seconds) and `closed`
(closed, or another asked for, before it was drawn). A sheet asked for
again after a reconnect is counted like one that was tapped.

The copied text ends with the last 10 openings on lines that start with
`sheet at=`: the time of the tap (UTC), how many seconds the app had been
running (`up_s`, the Mac's sleep not counted), how it ended and its parts.
Match `at` with the time of the gateway's `plugin sheet opened` line. They
do not say which sheet it was. A `closed` line with `main_wait_ms` and no
`build_ms` had its answer and never showed it. A `no_answer` line with
`answer_late_ms` had its answer that long after it was given up on, and
the sheet went on saying "No answer".

The end of a line says what went on from the answer taken up to the view
built with it, for a long `build_ms`: `changes`, the times the model said it
changed (the answer's own included); `redraws`, the times the whole interface
was built; `stale` and `missing`, the times the sheet's view was built and had
no contents, as if nothing had been answered or knowing the sheet and not
finding its contents; and `last_change_ms`, from the last change to the
build. After a long wait, a small `last_change_ms` says some later change
ended it, so the answer's own was lost on the view; one as long as the wait
says nothing was lost and the system was late to build.

That is why a sheet's answer is not written inside `withAnimation`
(`handleSurfaceSheet`). A change that is animated, right behind one that is
not, has SwiftUI bring the views up to date for the first while the second
is announced and not yet stored, and the view reads the old value. Let the
view animate instead (`.animation(_:value:)`).

### A gateway that gathers deltas

A gateway may gather the model's deltas for a few tens of milliseconds
and send them in one `stream_delta` frame, stamped with `t_ms` when the
frame is sent. Nothing here counts tokens: every `deltas` number
(`stream_deltas_per_turn`, `stream_flush_deltas`, `deltas=` on a turn's
line) is frames. The jitter compares a frame's arrival with its own
`t_ms`, so it still measures delivery; the gateway's gathering is not in
it. The gathering is in `stream_first_text_ms`, and it adds to this
device's own 40 ms redraw interval: text can be up to the two together
old when it is drawn.

### The gateway's clock

`trace_id` (on `stream_start`) and `t_ms` (on `stream_start`, each
`stream_delta` and `stream_end`) are optional; a gateway that does not
send them leaves the gateway-side metrics empty and everything else
working. `t_ms` is milliseconds since the gateway process started. It is
never compared with this device's clock, only with other `t_ms` values of
the same turn. Frames of a catch-up (a turn sent again after a reconnect)
arrive in a burst and are not timed.

## In Instruments

Signposts use the subsystem **`aegis.performance`**, with one category per
area:

| Category | Intervals | Events |
|---|---|---|
| `connection` | | `Handshake`, `FirstFrame` |
| `decode` | `FrameDecode` | |
| `stream` | `StreamTurn` (start to end of a reply), `StreamFlush` | `FirstText` |
| `render` | `MarkdownBlocks`, `MarkdownInline` | |
| `history` | | `HistoryPage`, `CatchUp` |
| `media` | `MediaLoad`, `ImageDecode`, `CameraSnapshot` | |
| `entities` | `EntityState` | |
| `home` | `HomeCacheWrite` | |
| `ui` | `ThreadSwitch` | `MainHitch`, `MainHitchStreaming` |

Each carries numbers only: `label=`, `size=`, `count=`, `ms=`.

To record:

1. Build a release configuration and profile it (Xcode: Product > Profile;
   or open Instruments and choose the running app). A debug build is
   several times slower and not worth measuring.
2. Choose a template:
   - **Logging**, or a blank document with the **os_signpost** instrument,
     to see the intervals above. Find the subsystem `aegis.performance`
     in the os_signpost track; its categories are listed under it.
   - **Time Profiler** to see where the time goes. Add the **os_signpost**
     instrument to the same document (the + button) and the signpost
     intervals line up with the samples: select a `StreamFlush` or
     `MarkdownBlocks` interval and the call tree is filtered to it.
   - **Hitches** (iOS) or **Animation Hitches** when the question is
     dropped frames.
3. Record, do the thing, stop. The os_signpost track groups by category
   and name; its summary gives count, total, average and maximum per
   interval name.

## Recipe: main-thread time during a long streamed reply, before and after

This compares `main` at `dfdd6a7` with a branch. The earlier commit has no
signposts or metrics, so the comparison is made with Time Profiler alone;
on the branch the signposts say where to look.

1. Pick a prompt that gives a long reply with headings, lists and code
   (a few thousand words), and use the same gateway and model for both
   runs. Keep the transcript the same length at the start of each run (a
   new thread is simplest).
2. Build the first commit in release:

   ```bash
   git worktree add ../aegis-before dfdd6a7
   cd ../aegis-before && make build
   ```

   For the iPhone, `make ios-project` and profile from Xcode with the
   Release configuration.
3. Open Instruments > Time Profiler, attach to the app, start recording,
   send the prompt, and stop when the reply ends.
4. In the call tree, turn on **Separate by Thread** and select the main
   thread. Drag over the timeline from the first streamed text to the end
   of the reply. Note two numbers: the main thread's total weight in that
   range, and the weight under `MarkdownView.body` (and
   `AttributedString(markdown:)` below it).
5. Do the same on the branch. Add the os_signpost instrument first; then
   the range to select is exactly the `StreamTurn` interval, and
   `StreamFlush`, `MarkdownBlocks` and `MarkdownInline` show how the time
   divides.
6. Compare main-thread weight per second of reply (the replies will not
   be the same length): weight in the range divided by the range's
   duration. Repeat each side three times and compare medians; one run of
   a streamed reply varies by more than most changes make.

On the branch the app's own numbers give the same picture without
Instruments. After the reply, open Diagnostics and read:

- `stream_flush_apply_ms`: count and sum are the flushes and their total
  main-thread cost;
- `render_markdown_blocks_ms` and `render_markdown_inline_ms` (`growing`):
  the parsing a streaming reply causes, with the sum as the total;
- `main_hitch_streaming_ms`: whether any single stretch held the main
  thread for 50 ms or more while the reply streamed (`main_hitch_ms` has
  those and every other), and the reply's line under Last turns for how
  many and the worst;
- `stream_jitter_ms` against `stream_flush_wait_ms` and
  `stream_flush_late_ms`: whether text was late because it arrived late,
  or because it waited here longer than the redraw interval.

Reset before the run so the numbers are that reply's alone, and Copy as
text afterwards to keep them.

## The house view

`HOUSE_MEASURE=1 swift test --package-path Packages/AegisShared --filter
HouseStageTests/testMeasure` draws the invented house offscreen, every room
lit and one lamp changing on each frame. On a Mac Studio (December 2026):

| size | CPU, median / p95 | until finished, median / p95 |
| --- | --- | --- |
| 900 × 600 | 0.15 / 0.19 ms | 0.48 / 0.57 ms |
| 2400 × 1500 | 0.18 / 0.44 ms | 0.76 / 1.06 ms |

The scene takes about 80 ms to build. This is a debug build on a fast
machine: it says nothing about a phone.

## Cost of measuring

Recording an observation is one lock, an addition and a bucket increment
in arrays allocated at launch; nothing is formatted or allocated, and no
string is looked up. `StreamTimelineTests.testTheCostPerDeltaIsNegligible`
times the whole per-delta path (find the turn, count the delta, work out
and record its jitter) and prints the result: about half a microsecond per
delta in a debug build and 70 to 100 ns in a release build on an Apple
silicon Mac.

On the decode side, a stamped frame costs one more look into the frame's
keys for `trace_id` and `t_ms`; a key that is absent is asked for, not
decoded, so nothing is thrown for the deltas that carry `t_ms` alone.
`StreamTimelineTests.testTheCostOfReadingTheStampIsPrinted` decodes the
same `stream_delta` with and without `t_ms`: 5 to 7 microseconds either
way in a release build, the two within each other's run-to-run spread (no
more than about 1.5 microseconds apart in any run).

### What the window costs, measured

`InterfaceBenchmark` hosts the whole window with the demo in it and prints
what each of a few stretches took of the main thread's own processor time:
opening, sitting still, the model saying it changed, a reply streaming with
tool calls, one tile changing, turning through the pages, resizing. It is
skipped unless asked for:

    cd Packages/AegisKit
    AEGIS_BENCH=1 swift test -c release -Xswiftc -enable-testing \
        --scratch-path .build/bench --filter InterfaceBenchmark

`AEGIS_BENCH=streaming AEGIS_BENCH_SAMPLE=/some/file` writes the stacks of
that stretch as well. Runs differ by about 15%, so compare a few.

What it found, and what must not come back:

- **An animation in the interface lays all of it out for each frame.** The
  words under the avatar faded for 0.3 seconds whenever they changed, which
  is twice for every tool call: more than half of what a streaming reply
  cost. A line that changes while a reply streams is not animated. What has
  to move does so as a layer animation (`Breathing`) or in a tree of its
  own (`OwnTree`).
- **New content in a tile is not animated, a move is**
  (`SurfaceState.arrangement`).
- **Only the home pages near the one shown are built**
  (`HomeView.keepPagesBuilt`): it and the ones a swipe can reach, with the
  ones seen in the last few seconds. The next page is built a tile at a time
  after a turn: built whole it held the window for a fifth of a second. A
  page with something that would be lost with its views (a line typed, a row
  taken off a list this device keeps) says so with `keepsHomePage` and
  stays. A view on a tile that holds something of the kind must do the same.
- **A shape painted with a gradient is a picture of its whole frame.** The
  one point outline of each tile was one, kept twice: about 580 MB in a wide
  window. A gradient cut to the shape (`mask`) looks the same and keeps
  none. Regions of several megabytes under CoreAnimation in `vmmap <pid>`
  are this.
- **The avatar is drawn 60 times a second**, also on a display of 120 Hz.
  At rest (ready or offline, no work elsewhere, no event's ring) it is
  drawn 30 times a second, from 1.5 seconds after the last thing that moved
  quickly: 3.0% of a core instead of 5.7% (process time, a 420 point avatar
  in a window of its own, two runs of each).

Splitting the window into views that each watch less of the model was tried
and measured, and is not worth its risk. A refresh that changes nothing
(`model says`) costs 7 to 9 ms. As soon as one view in a tree is looked at
again SwiftUI walks the tree, some 4 ms, whichever view it was; each of the
views that watch the model adds under 1 ms to that. While a reply streams
the tree is walked for the text anyway: with every watcher but the Activity
pane and the food log's switched off, streaming cost the same. The conversation and the
Activity pane as trees of their own (`OwnTree`) saved about 6% there, within
the spread between runs. Only a change that no view hears of is free, so
what helps is not publishing: set a published value only when it differs.

The benchmark once ran with Config open over the window, where a page cannot
be turned, and called a page turn 5 ms. A stretch that suddenly costs
nothing is to be looked into, not reported.

Tried on a streaming reply and left out: no text selection while it streams
(7.3 ms a delta instead of 8.1, and nothing could be copied meanwhile);
showing the text every 80 ms instead of every 40 (6.4 ms, for text that
comes in half as often); jumping to the end only when the reply grows by a line (no gain on a Mac;
on an iPhone it is worth it, see below).
Not jumping at all measured 5.7 ms, but only because the reply had scrolled
out of view: the lazy rows do not hold the end by themselves. A `@State`
set to the value it has already costs nothing that can be measured.

The bounded stack of rows costs a little more than the lazy one did on a
Mac, and with the jump to the end made once for each line a reply grows by
(not for each piece of text) less on an iPhone. On the Mac Studio, two runs
of each side by side:

| | Lazy rows | Newest rows |
|---|---|---|
| a piece of a streaming reply | 4.4 ms | 4.8 ms |
| the model says it changed | 7.0 ms | 8.0 ms |
| opening the window | 762 ms | 855 ms |
| a step of resizing | 40 ms | 43 ms |

The load demo with Chat open in simulators, about 70 seconds from the
start (`main_pass_ms` sum, `main_hitch_ms` count):

| | Lazy rows | Newest rows |
|---|---|---|
| iPhone 17 Pro | 40.5 s, 69 | 23.3 s, 23 |
| iPad Pro 11-inch | 7.4 s, 0 | 7.7 s, 0 |

With the jump still made for each piece of text the iPhone took 48.6 s and
99 hitches. The lazy rows did not hold the end by themselves, and neither
does the scroll view's own anchor (`defaultScrollAnchor`) here.

It goes with the number of rows: 40 to 60 of them cost 5.2 ms a piece where
the lazy ones cost 3.2 and 20 to 30 cost 4.0. The finished rows in a stack
of their own, beside the one that grows, gained nothing.
