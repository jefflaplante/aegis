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
copied text on lines that start with `turn correlation_id=`.

## What each metric answers

Durations are milliseconds on this device's monotonic clock.

| Metric | Answers |
|---|---|
| `connection_attempts_total`, `connection_reconnects_total` | How often the socket connects, and how many of those followed a drop or a failure |
| `connection_handshake_ms` | Connect start to the WebSocket being open: name lookup, TCP, TLS and the upgrade |
| `connection_first_frame_ms` | Connect start to the gateway's first frame, when the app goes online |
| `frame_decode_ms`, `frame_bytes` (by frame type) | What decoding one inbound frame costs, and how big frames are |
| `stream_send_to_start_ms` | A message handed to the socket to its `stream_start` |
| `stream_first_text_ms` | A message handed to the socket to the first streamed text: time to first token as this device sees it |
| `stream_duration_ms` | `stream_start` to `stream_end` here |
| `stream_gateway_duration_ms` | The same turn on the gateway's clock (last `t_ms` minus first). Next to `stream_duration_ms` it says how much of a turn was delivery |
| `stream_deltas_per_turn` | How many `stream_delta` frames a reply is |
| `stream_flush_wait_ms` | How long streamed text waits for its redraw (bounded by the 40 ms cap in `StreamCoalescer`) |
| `stream_flush_apply_ms` | What one flush costs on the main thread: text into its rows and the transcript published |
| `stream_flush_bytes`, `stream_flush_deltas` | How much text and how many deltas one flush gathers |
| `stream_jitter_ms`, `stream_jitter_worst_ms` | For consecutive frames of a turn, (receive interval here) minus (send interval at the gateway), when later: delivery delay and queueing. The worst of each turn is kept too |
| `stream_clock_resets_total` | A turn's `t_ms` went backwards (the gateway restarted). That interval is thrown away, and the turn gets no gateway-side duration |
| `render_markdown_blocks_ms`, `render_markdown_blocks_bytes` | Splitting a text into Markdown blocks each time its view is drawn; grows with the reply |
| `render_markdown_inline_ms`, `render_markdown_inline_bytes` (`growing`, `settled`) | Reading one block's inline Markdown. `growing` is the block a streaming reply is still adding to, read at every flush; `settled` blocks are read once and kept |
| `history_page_ms`, `history_page_rows` | A history page asked for to its rows being in the transcript, and how many rows |
| `history_catch_up_threads_total` (`read`, `skipped`) | After a reconnect, threads read again against threads left alone |
| `history_own_turn_page_total` (`read`, `skipped`, `read_after_list`) | Whether the page after this device's own turn was read, skipped, or read once the thread list disagreed |
| `media_loads_total` (`memory`, `disk`, `network`, `joined`, `failed`) | Where pictures come from. `joined` waited for a load already under way |
| `media_load_ms`, `media_load_bytes` (`disk`, `network`) | What a disk read or a fetch costs |
| `media_image_decode_ms`, `media_image_decode_bytes` | Decoding a picture for the place it is drawn in |
| `camera_snapshot_ms`, `camera_snapshot_bytes`, `camera_snapshot_failures_total` | Camera snapshots |
| `entity_state_ms` (`applied`, `skipped`), `entity_state_entities` | An `entity_state` applied and published, or skipped because the store's revision did not move |
| `home_cache_write_ms`, `home_cache_bytes` | Encoding and writing the home screen's file (off the main thread) |
| `thread_switch_ms` (`select`, `swipe`) | A thread chosen to the end of the run loop pass that commits its first frame |
| `main_hitch_ms` | Stretches of 50 ms or more in which the main thread did not return to its run loop |

`thread_switch_ms` and `main_hitch_ms` come from an observer on the main
run loop. They see time on the main thread; they do not see the render
server or whether a frame made its deadline. Use Instruments' Hitches for
that. A stretch longer than 5 s is not counted as a hitch: it is the app
having been suspended, or a run loop run inside the main one (a menu, a
system panel), not one blocked pass. A real block that long is missing
from `main_hitch_ms`; Time Profiler shows it.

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
| `ui` | `ThreadSwitch` | `MainHitch` |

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
- `main_hitch_ms`: whether any single stretch held the main thread for
  50 ms or more;
- `stream_jitter_ms` against `stream_flush_wait_ms`: whether text was late
  because it arrived late or because it waited here.

Reset before the run so the numbers are that reply's alone, and Copy as
text afterwards to keep them.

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
