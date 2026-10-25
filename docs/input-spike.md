# Input spike: stylus input and drawing in Flutter

Status: **measured on Linux (many strokes) and on the Galaxy Tab S9 with its
S Pen (many strokes, raw input, drawing, palm, resampling; two sessions on
2026-10-25).** The only open item is the camera latency test (section 1),
which decides whether native work is worth discussing. Until it is done the
recommendation about native code stays provisional.

The measuring code was throwaway (a hidden screen in the app, only in debug
and profile builds) and has been **removed from the repository** after the
spike; it is not part of any release. This document is what remains. It
describes the method precisely enough to rebuild the tests when they are
needed again (for example the camera comparison, or a re-run on another
tablet). The measurements used `Listener`, `SchedulerBinding.addTimingsCallback`
(`FrameTiming`), `PlatformDispatcher.frameData.frameNumber` to match input
events to frames, and `GestureBinding.resamplingEnabled`.

## 1. What was measured and how

| # | Question | Tool in the spike | Automatic? |
|---|---|---|---|
| 1 | Which fields does the engine report per pointer kind? | "Raw input": a `Listener` with a live overlay (kind, pressure and its min/max, tilt, orientation, hover distance, buttons, contact size/radius, timestamp), events per second, events per frame, cancels | needs a stylus |
| 2 | Frame times and event-to-frame time of drawing | "Drawing": polylines with pressure width; `FrameTiming` (build, raster, total); for each input event the time to the vsync of the frame that drew it and to the end of that frame's raster phase | needs a stylus |
| 3 | Palm rejection | "Drawing" with the switch "Palm rule": ignore touch while a stylus is down, and for 400 ms after it was last seen (hover or contact); counters for touch accepted, ignored by the rule, and canceled by the system | needs a stylus and a palm |
| 4 | Stylus buttons and eraser end | "Raw input": `buttons` values and `PointerDeviceKind.invertedStylus` are listed per kind | needs a stylus |
| 5 | Batched input and resampling | "Raw input": events per frame; "Drawing": switch for `GestureBinding.resamplingEnabled`; step length statistics (spread of the distance between drawn points, a measure of unevenness) | needs a stylus (or `adb shell input swipe` for touch) |
| 6 | 1000, 5000, 20000 strokes | "Many strokes": runs by itself, 8 s per combination, 1 s warm-up not counted | yes |

Frame times come from `SchedulerBinding.addTimingsCallback`. Numbers are in
milliseconds. "Janky" means the frame took longer than one refresh period
(16.7 ms at 60 Hz, 8.3 ms at 120 Hz).

### Honest limit: event-to-frame is not pen-to-pixel latency

The spike measures from the **timestamp of the input event** to the start of
the vsync of the frame that drew it (`event_to_vsync_ms`) and to the end of the
raster phase of that frame (`event_to_raster_finish_ms`). Both use the
monotonic clock of the engine, the same one that stamps the events.

It does **not** include: the time between the pen touching the glass and the
event timestamp (digitiser sampling and the touch controller, often 4 to
10 ms), the time the display needs to scan the frame out (about half a refresh
period on average, plus panel response), and any buffering in the compositor.
The real latency is therefore larger than `event_to_raster_finish_ms`, by an
amount that must be measured from outside.

### How to measure the real latency with a 240 fps phone camera

1. Fix the tablet and the phone so that both are still; the phone films the
   tablet's screen and the pen tip from the side at 240 fps (slow-motion mode).
2. Draw a fast, straight stroke (a flick of about 20 cm/s) in the "Drawing"
   screen with "Palm rule" off.
3. Play the video frame by frame. Find the frame where the pen tip is at a
   point P, and count the frames until the end of the drawn line reaches P.
   Each frame is 4.17 ms.
4. Repeat 10 times and take the median. The pen tip is ahead of the line by
   (frames counted) x 4.17 ms; this is the end-to-end latency.
5. Do the same for another app (for example the system notes app) on the same
   tablet as a reference. The *difference* is what native work could win.

## 2. Devices

| Device | Details |
|---|---|
| Linux desktop | Fedora 44, KDE Plasma (Wayland session), AMD Ryzen 5 7535HS with Radeon 680M, display 60 Hz, Impeller OpenGL ES backend, Flutter 3.47.8 profile build |
| Android tablet | Samsung SM-X710 (Galaxy Tab S9), Android 16 (API 36), 1600 x 2560 at 340 dpi (device pixel ratio 2.125), display 120 Hz, Flutter 3.47.8 profile build, Impeller (Vulkan) unless stated, connected by USB (charging, about 24 C battery temperature during the runs) |

The Linux machine has no stylus, so only the many-strokes test (section 3)
could be run there. On the tablet the many-strokes test ran by itself and
the stylus tests were done by hand. Profile builds are used because a debug
build runs with assertions and a JIT and says little about real frame times.

## 3. Many strokes (measured on Linux)

5000 strokes of 40 points each (200 000 line segments with pressure width),
on a 1600 x 6000 page; "pan" scrolls the whole page every frame, "writing"
adds one point per frame to a new stroke on top of the committed strokes.
Three ways to organise the layers:

- **single painter**: one `CustomPainter` draws all strokes and the live one
  in every frame (the naive approach);
- **recorded picture**: the committed strokes are recorded once into a
  `ui.Picture` that is drawn in its own `RepaintBoundary`; the live stroke is
  in a second `RepaintBoundary`; a pan moves the first layer with a
  `Transform` (no re-recording);
- **bitmap**: the same, but the committed strokes are rasterised once into a
  `ui.Image` (`Picture.toImageSync`) that the layer draws.

Frame times in ms, 60 Hz display (budget 16.7 ms), median / 99th percentile,
8 s per row (1 s warm-up not counted):

| Strokes | Scenario | Layout | Build p50 / p99 | Raster p50 / p99 | Janky frames |
|---|---|---|---|---|---|
| 1000 | pan | single painter | 10.4 / 12.5 | 5.0 / 6.9 | 313 of 411 |
| 1000 | pan | recorded picture | 0.5 / 0.9 | 6.7 / 8.8 | 0 of 420 |
| 1000 | pan | bitmap | 0.5 / 0.9 | 0.6 / 1.0 | 0 of 420 |
| 1000 | writing | single painter | 10.4 / 12.7 | 4.9 / 6.9 | 304 of 406 |
| 1000 | writing | recorded picture | 0.5 / 1.0 | 6.3 / 8.0 | 0 of 420 |
| 1000 | writing | bitmap | 0.6 / 1.1 | 0.6 / 1.1 | 0 of 424 |
| 5000 | pan | single painter | 45.5 / 52.6 | 22.8 / 28.4 | 126 of 126 |
| 5000 | pan | recorded picture | 0.5 / 0.9 | 27.0 / 33.1 | 258 of 258 |
| 5000 | pan | bitmap | 0.5 / 0.9 | 0.6 / 0.8 | 0 of 423 |
| 5000 | writing | single painter | 45.8 / 51.5 | 21.8 / 26.4 | 125 of 125 |
| 5000 | writing | recorded picture | 0.5 / 1.0 | 25.5 / 30.7 | 269 of 269 |
| 5000 | writing | bitmap | 0.6 / 1.1 | 0.6 / 0.9 | 0 of 420 |
| 20000 | pan | single painter | 186 / 226 | 101 / 198 | 33 of 33 |
| 20000 | pan | recorded picture | 0.5 / 301 | 92 / 110 | 75 of 75 |
| 20000 | pan | bitmap | 0.5 / 0.8 | 0.6 / 1.0 | 1 of 417 |
| 20000 | writing | single painter | 186 / 226 | 96 / 179 | 36 of 36 |
| 20000 | writing | recorded picture | 0.5 / 296 | 89 / 99 | 77 of 77 |
| 20000 | writing | bitmap | 0.6 / 1.1 | 0.6 / 1.2 | 3 of 413 |

(The raw lines are in `spike-results.jsonl` of the run; the numbers above are
copied from it.)

What this shows, for this machine:

- **A single painter that redraws everything does not scale**: 1000 strokes
  already miss most frames at 60 Hz (10 ms on the UI thread plus 5 ms raster),
  5000 strokes take about 70 ms per frame.
- **A separate layer helps the UI thread a lot, not the GPU**: with a recorded
  picture in its own `RepaintBoundary`, the build time falls to 0.5 ms (the
  UI thread is free for input), but the raster thread still replays 200 000
  segments in every frame (27 ms at 5000 strokes). Flutter's raster cache does
  not keep a texture of such a large picture. Frame rate is not saved.
- **A bitmap of the committed strokes fixes both**: 0.6 ms raster and
  0.5 ms build at every size, also at 20 000 strokes, also while a new stroke
  is being written on top. Cost: the bitmap must be re-made when strokes are
  added, erased or when the zoom changes enough to need sharper pixels, and it
  uses memory (1600 x 6000 x 4 bytes = 38 MB here; a real page would be tiled
  and rendered at screen resolution).

### Tablet (Galaxy Tab S9, 120 Hz, budget 8.3 ms)

Same test, profile build. On Android the raster time of `FrameTiming` is
only the CPU side (the GPU keeps working after the raster thread is done), so
a frame can look cheap there and still arrive late. The table therefore also
gives **fps** (frames in the measured 7 s) and the **frame interval** (time
between consecutive vsync starts), which is what the user sees. Build and
raster are medians in ms.

| Strokes | Scenario | Layout | fps | Interval p50 / p99 (ms) | Build p50 | Raster p50 |
|---|---|---|---|---|---|---|
| 1000 | pan | single painter | 34 | 25.0 / 33.3 | 17.5 | 9.2 |
| 1000 | pan | recorded picture | 121 | 8.3 / 8.3 | 0.5 | 6.8 |
| 1000 | pan | bitmap | 119 | 8.3 / 8.3 | 1.4 | 1.6 |
| 1000 | writing | single painter | 37 | 25.0 / 33.3 | 18.6 | 9.7 |
| 1000 | writing | recorded picture | 120 | 8.3 / 8.3 | 0.9 | 6.5 |
| 1000 | writing | bitmap | 119 | 8.3 / 8.3 | 2.9 | 1.7 |
| 5000 | pan | single painter | 9 | 100 / 133 | 82 | 0.1 |
| 5000 | pan | recorded picture | 39 (30 on a repeat) | 33.3 / 58.3 | 1.1 | 0.2 |
| 5000 | pan | bitmap | 61 (27 on a repeat) | 8.3 / 33.3 (33.3) | 0.7 | 0.1 |
| 5000 | writing | single painter | 10 | 100 / 100 | 83 | 0.1 |
| 5000 | writing | recorded picture | 30 | 33.3 / 33.3 | 1.5 | 0.3 |
| 5000 | writing | bitmap | 34 | 33.3 / 33.3 | 1.5 | 0.2 |
| 20000 | pan | single painter | 2.9 | 333 / 1633 | 328 | 0.1 |
| 20000 | pan | recorded picture | 30 | 33.3 / 33.3 | 1.2 | 0.3 |
| 20000 | pan | bitmap | 33 | 33.3 / 33.3 | 1.2 | 0.3 |
| 20000 | writing | single painter | 2.9 | 333 / 400 | 330 | 0.1 |
| 20000 | writing | recorded picture | 30 | 33.3 / 33.3 | 1.6 | 0.3 |
| 20000 | writing | bitmap | 30 | 33.3 / 33.3 | 1.4 | 0.3 |

(The repeat runs started with the layered layouts only, to rule out heat or
ordering: 5000 strokes, bitmap: 27 fps pan, 33 fps writing; recorded picture:
30 fps and 33 fps. The display stayed at 120 Hz throughout, so this is not
the system lowering the refresh rate.)

With Skia instead of Impeller (`--no-enable-impeller`), same tablet:

| Strokes | Scenario | Layout | fps | Interval p50 / p99 (ms) |
|---|---|---|---|---|
| 1000 | pan / writing | bitmap | 119 / 119 | 8.3 / 8.3 |
| 1000 | pan / writing | recorded picture | 86 / 94 | 8.3 / 8.3 |
| 5000 | pan / writing | bitmap | 62 / 61 | 8.3 / 16.7 |
| 5000 | pan / writing | recorded picture | **0.9 / 0.9** | 800 / 5000 |

(The 20 000-stroke Skia rows were not finished: the run was stopped after the
5000-stroke recorded picture ran at about one frame per second.)

What the tablet shows:

- **A single painter fails early**: 34 fps at 1000 strokes, 9 fps at 5000.
  The editor must not redraw committed strokes every frame. This agrees with
  Linux.
- **A separate layer is enough for the UI thread** (build 1 to 3 ms at every
  size) and, up to **1000 strokes, keeps 120 fps** with either a recorded
  picture or a bitmap.
- **From 5000 strokes on, both layered layouts plateau at 30 to 60 fps on
  this tablet**, whether the layer is a recorded picture or a bitmap, and
  also at 20 000 strokes. That is **not explained**: a bitmap of 5000 strokes
  should cost the GPU the same as one of 1000. The bitmap in this test is the
  whole page (1600 x 6000 logical, about 3400 x 12 750 physical pixels, far
  larger than the 2560 x 1600 screen); a hypothesis is that such a large
  texture is what the tablet's tile-based GPU struggles with, and that a real
  editor, which draws only the visible tiles at screen resolution, would not
  see this. **Untested.** It should be tested first when the editor is built:
  tiles of about 512 x 512 physical pixels, only the visible ones.
- **Skia is worse than Impeller for large recorded pictures** (one frame per
  second at 5000 strokes) and slightly better for a large bitmap (61 against
  30 fps). Impeller is the default and the one to plan for.
- On both platforms the layered approach needs the strokes in a **bitmap or
  tile cache, not a recorded picture**, if pages can hold thousands of
  strokes.

## 4. Stylus, palm, buttons, batching (Galaxy Tab S9, S Pen)

One session on 2026-10-25: two "Raw input" saves (about 10 000 events) and five
"Drawing" saves, Impeller, 120 Hz. The counters in "Drawing" were not reset
between the saves, so those lines are cumulative; where a number can only be
read per run, it is said so.

### Which fields arrive (raw input)

| Field | S Pen (`PointerDeviceKind.stylus`) | Finger (`touch`) |
|---|---|---|
| Kind | `stylus` for tip contact and for hover | `touch` |
| Pressure | 0.0 to 0.95 seen (light to hard), continuous | always 1.0 (`pressureMin` = `pressureMax`): no pressure |
| Tilt | 0.02 to 0.84 rad (the field `tilt`) | 0 |
| Orientation | arrives, about 26 distinct values in one run | one value |
| Hover | **yes**: 550 and 820 `PointerHoverEvent`s, `distance` up to 104 (unit not defined by Flutter) before touching | none |
| Contact size | `size` = 0 and `radiusMajor` = 0: **not reported** for the pen | `size` 0.047, `radiusMajor` 5.6 |
| Buttons | tip contact = `1` (primary); S Pen button pressed = `2` (`kPrimaryStylusButton`), seen while hovering and writing. The value `4` (secondary stylus button) never appeared: the S Pen has one button | `1` while touching |
| Eraser end | **no `invertedStylus` event** in the session: this pen has no eraser end. The code path was not exercised, so nothing is known about it | n/a |
| Cancels | 0 stylus cancels | see palm test |

### Batching and rate

- The pen delivers about **450 to 480 events per second** while writing
  (median 2.0 ms between moves, mean 2.1 ms, 99th percentile 3 ms while
  drawing; the larger gaps in the raw-input numbers are pauses).
- At 120 Hz that is **3.9 events per drawn frame** (median 4, 99th
  percentile 5, maximum 12 during fast zig-zag). Each of them arrives as its
  own `PointerMoveEvent` with its own timestamp; **nothing is lost**: the
  steps between consecutive events are about 0.9 px at normal writing speed.
- A caveat on a number in the raw-input lines: "events per frame" there is
  about 90, but that screen only repaints five times a second, so it counts
  events between those repaints. Use the 3.9 of the drawing screen.
- A few events carry a timestamp of 0 (probably the `up` and `cancel` events
  of touch pointers): they make the *means* of the time columns meaningless
  in the last three drawing saves (large negative values). Medians and
  percentiles are not affected and are the ones quoted here.

### Event-to-frame time (not pen-to-pixel latency, see section 1)

Drawing with cached layers (committed ink in a recorded picture, live stroke
in its own layer), 120 Hz:

| Saved after | Ink on the page | Event to vsync p50 / p90 | Event to end of raster p50 / p90 / p99 | Raster p50 |
|---|---|---|---|---|
| 6 strokes | little | 4.8 / 7.8 ms | 9.0 / 12.5 / 14.6 ms | 1.5 ms |
| 12 strokes | | 4.8 / 7.9 | 10.2 / 14.2 / 16.7 | 3.3 |
| 24 strokes | | 4.8 / 8.0 | 11.9 / 16.7 / 25.3 | 5.5 |
| 88 strokes (long fast zig-zags) | much | 5.1 / 11.4 | **17.6 / 41.3 / 54.4** | 6.5 (p90 13.8) |

- Frame **build** stays small (0.7 to 1.2 ms median). The growth comes from
  the **raster** time of the recorded picture, which increases with the
  amount of ink: exactly what section 3 predicted. After 88 long strokes the
  median is already 17.6 ms, more than two frames at 120 Hz, and the 99th
  percentile 54 ms.
- The pen events themselves reach the app early: **median 4.8 ms before the
  vsync** that shows them, within one frame.
- This number does not include the digitiser and the display. Without the
  camera test no statement about the real latency is possible.

### Palm rejection

Two sessions. The counters are per save in the second one.

| Case | Palm rule | Touch accepted by the app | Ignored by the app rule | Canceled by the system | What happened |
|---|---|---|---|---|---|
| Palm first, then the pen touches (first session, cumulative) | off and on | 4 | 0 | 3 | the palm was delivered as touch, **Android cancelled it when the pen made contact** |
| Pen **hovering first**, then the palm rests (second session) | off | **0** | 0 | 0 | **no touch event at all reached the app**: the system suppresses the palm while the pen is in range |
| Pen hovering first, palm, **rule on** | on | 3 | 0 | 3 | the app rule did not fire; the touches were delivered and then cancelled by the system |

- **The platform's own palm rejection works on this tablet**: touch is
  suppressed while the pen hovers, and a touch that came first is cancelled
  when the pen touches down (`PointerCancelEvent`, kind `touch`). No stylus
  pointer was ever cancelled.
- **The simple app-side rule is not reliable and is not needed on this
  tablet.** It failed in the third case because the S Pen sends hover events
  only while it moves; a pen held still above the screen sends nothing, so
  "seen in the last 400 ms" is false after a short pause. A rule would have
  to track hover enter and exit (`MouseRegion` receives them for the stylus),
  not the time since the last event.
- What the editor should do: remove the stroke that a cancelled touch had
  started (a short smudge from the palm before the cancel is possible), and
  treat touch without pressure (always 1.0) as navigation, not as ink, when
  a pen is in use. A tablet other than the Galaxy Tab S9 may behave
  differently; this is one device.

### Resampling

Same fast zig-zag movement (about 12 seconds, one stroke per run), 120 Hz,
one run per setting, so these are indications, not statistics:

| | Resampling off | Resampling on |
|---|---|---|
| Events per drawn frame (mean / p90 / max) | 3.7 / 4 / 5 | 4.6 / 7 / 9 |
| Event to vsync p50 / p90 / p99 | 4.5 / 7.8 / 8.8 ms | 5.2 / 11.6 / 16.2 ms |
| Step length between points, mean | 1.29 px | 1.14 px |
| Spread of the step length (coefficient of variation) | 0.615 | 0.588 |
| Frame interval p90 | 8.3 ms | 16.7 ms (some frames missed) |

- With resampling **on** the events arrive in uneven batches (up to 9 per
  frame instead of at most 5), the delay to the frame grows (p50 +0.7 ms, p90
  +3.8 ms) and some frames are missed. The path is **only 4% more even**
  (coefficient of variation 0.588 against 0.615), which is within what a
  different hand movement could give.
- At about 480 events per second the raw samples are already dense (about
  one pixel apart); resampling has nothing to improve and adds delay.
- **Keep resampling off for drawing** (it is off by default in Flutter).
  The raster times differ between the two runs (6.8 and 9.7 ms median) because
  they were drawn on different amounts of ink, so only the event-delivery
  columns are comparable.

## 5. Recommendation

**For the Flutter side this is a clear recommendation; about native code it
is provisional** until the camera test is done. Based on the many-strokes
numbers (Linux and tablet) and the stylus sessions on the Galaxy Tab S9.

1. **Drawing performance: the Flutter built-ins are probably enough, if the
   page is layered and the committed ink is cached as tiles.** The editor
   must not repaint committed strokes on every frame. It needs a tiled bitmap
   cache of committed ink (only visible tiles, at screen resolution), a
   separate layer for the stroke in progress, and re-rendering of tiles in the
   background when strokes change. All of this uses `ui.Picture`,
   `Picture.toImageSync` and `RepaintBoundary`; no native code. **The tablet
   did not reach 120 fps with thousands of strokes in this spike** (it
   plateaued at 30 to 60 fps with a page-sized bitmap); whether tiling fixes
   that is the first thing to test, not an assumption.
2. **Stylus input: the Flutter built-ins deliver everything the S Pen
   reports.** Pressure, tilt, orientation, hover (with distance), the pen
   button and all samples (about 470 per second, about four per 120 Hz frame)
   arrive through `Listener` with no loss. What does not arrive: contact size
   for the pen, and (for this pen) an eraser end. Event to end-of-raster
   time is 9 to 12 ms with little ink; it grows with the raster time of the
   committed ink, which the tile cache in point 1 takes away. This is a good
   result for Flutter; **no native code is justified by these numbers**.
3. **Whether prediction or a low-latency native path is worth it is decided by
   the camera test (section 1), which has not been done.** If the tablet
   feels or films noticeably worse than the system notes app, try the cheap
   Dart prediction first (below). Nothing native is to be written without
   approval.
4. **Palm rejection can rely on the system on this tablet**: it suppresses
   touch while the pen hovers and cancels a touch that came first. The app
   should handle `PointerCancelEvent` by removing the stroke that the
   cancelled touch started. A time-based app rule does not work (the pen
   sends no hover events while still); if one is needed, track hover
   enter/exit instead.
   **Resampling stays off**: it added delay and uneven batches without a
   visible gain.
5. **Handle pen-only drawing**: because touch has no pressure (always 1.0),
   a finger stroke must not be drawn with the pen's width mapping.

### Native options, if the camera test shows a gap (not implemented)

| Option | What it is | Cost | Risk |
|---|---|---|---|
| App-side motion prediction | Extend the stroke by 1 to 2 predicted samples (for example a short extrapolation of position and pressure) in Dart; drop the prediction when the real samples arrive | small (days), pure Dart | wobble at corners; must never be saved into the note |
| Android `MotionEvent` prediction (`MotionPredictor`, API 33+) | Ask the platform for predicted events and send them to Dart over a channel | medium (about 1 to 2 weeks): Kotlin plugin, a channel that must be fast, tests on devices | Android only; the channel adds latency of its own, which can cancel the gain |
| Android low-latency graphics path (front-buffered rendering, `androidx.graphics`) | Draw the stroke in progress on a native surface (`SurfaceView` / `GLFrontBufferedRenderer`) on top of the Flutter view | large (weeks): native rendering of strokes, a second renderer to keep identical to Flutter's, gestures between two surfaces | high: two renderers; z-order and transforms with the Flutter UI; maintenance; per-device behaviour |
| Skia/Impeller flags, direct-to-display | none are exposed to apps | n/a | n/a |

The cheapest path that could matter is the first one, then the second. The
third is only worth it if the camera test shows that Flutter is clearly worse
than the system notes app and prediction does not close the gap.

## 6. How the sessions were run (for repeating them)

The spike screens were: a raw input screen (a `Listener` printing every
field of every pointer event, with counters), a drawing screen (pressure
width polylines, switches for the palm rule, resampling and the layer
strategy, `FrameTiming` and event-to-frame times), and a many-strokes
benchmark that ran by itself (8 s per combination, 1 s warm-up, 1000 / 5000 /
20 000 strokes of 40 points, three layer layouts, two scenarios). Profile
build on the tablet, Impeller, USB-connected.

1. **Many strokes**: no input needed; about 3 minutes.
2. **Raw input**: write with the stylus (normal, light, hard), hover without
   touching, press the stylus button while hovering and while writing, turn
   the stylus (eraser end, if any), tilt it, touch with a finger.
3. **Palm**: rest the side of the hand and write a line, once with the palm
   first and once with the pen hovering first; with and without the app rule.
4. **Resampling**: the same fast zig-zag movement for about 10 seconds with
   resampling off and on, one run each, counters reset between runs.
5. **Camera test** (section 1): not yet done.

A practical note: the Android log cuts lines at about 1000 characters; long
result lines must be printed in pieces (700 characters worked).

### Still open

The **camera test** (section 1). It is optional for the Flutter decision and
decisive for any discussion of native work. Everything else in section 1 has
been measured.
