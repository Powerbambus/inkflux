# Editor

The first editor milestone: drawing with four pens, erasing, undo and redo, and
saving into the `.onf` file. Open a note in the library to edit it; a note
without any editable page opens in the read-only viewer.

## Input

Rules from the input spike (`input-spike.md`):

- A stylus and the mouse draw. A finger moves and zooms the page, unless
  "Draw with finger" is on (pen settings sheet).
- The inverted end of a stylus, and a stylus with its side button pressed,
  erase. The eraser tool does the same for any pointer that draws.
- A cancelled pointer drops the stroke that it was drawing.
- The eraser removes whole strokes and shapes. It checks the way between two
  pointer samples, so a fast move does not skip ink. One drag is one undo step.
- A page that cannot be edited (see below) shows a message when the pen
  touches it.

## Saving

- Changes are saved two seconds after the last one, when the user leaves the
  note, and when the app goes to the background.
- A save writes only if the file is still the version the editor read
  (version token). Otherwise nothing is written and the user chooses: save the
  own version as a copy (`Name (conflict …).onf`, editing continues on the
  copy), load the other version (own changes are dropped), or overwrite after
  a confirmation. "Decide later" keeps everything in memory.
- A failed save (disk full, offline, no permission) keeps the changes in
  memory and shows "Not saved"; leaving then asks before discarding.
- The file is rewritten with `patchOnf` (see `SPEC-FINDINGS.md`, F30 to F32):
  every entry the editor does not change is copied as it was.
- Pages are read-only if they cannot be read, if their `strokes.bin` holds data
  that InkFlux cannot write back, or if the whole file is from a newer major
  version of the format.

## Rendering

Committed content is drawn from tiles (`lib/editor/tile_cache.dart`): 512 pixel
squares of background, images, text and ink, made at a power-of-two scale that
is never below the screen scale, so zooming inside a bucket reuses them. A
change removes the tiles it touches; a missing tile is drawn directly for that
frame and built right after it (at most six per frame). The stroke being drawn
is painted on top in the same canvas, so the highlighter multiplies with the
tiles. The viewport itself mirrors `DocumentViewport` (layout, pan, zoom).

Measured on the Galaxy Tab (SM-X710, profile build, one A4 page with 5000
strokes, scripted input at 120 Hz; frame times in milliseconds):

| Scenario | Direct drawing (no tiles) | Tiles |
|---|---|---|
| One finger pans | 12 fps, build p50 73, raster p50 59 | about 110 fps, build p50 0.8, raster p50 1.6, p99 2.9 |
| Pinch zoom over several scale buckets | build p90 64, raster p90 84 | build p99 1.6, raster p99 2.8, no frame over 8.3 ms |
| Stylus draws one long stroke | build and raster about 22 | build p50 1.6, raster p99 3.1 |
| 20 short strokes (each commit changes tiles) | build 16, raster 14 | build p99 2.3, raster p99 3.2 |

A first version of the cache, which drew missing tiles directly and dropped
tiles on every change, reached the same pan figures but stalled for up to
250 ms when a zoom crossed a scale bucket and for up to 120 ms when a stroke
ended. The version in the code shows other scales or the old image until a
tile is made, builds three tiles per frame, and merges a new stroke into its
tiles instead of rendering them again. The first painting of a page shows the
bare background for a few frames before the ink appears.

Limits of the measurement: one device, simulated pointer events, one page.
The numbers say nothing about pen latency (the camera test of the spike was
not done) or about a note with many large images.

## Not done

- Partial erasing (Section 7.6.1), selection, shapes, text, images, adding or
  removing pages.
- Thumbnails (removed on every save that changes ink).
- Pen tilt and hover; the width does not depend on tilt.
- Palm rejection beyond "finger does not draw".
- Watching the open file for changes by other programs; a conflict is found
  when saving.
