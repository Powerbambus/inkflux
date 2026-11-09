# Editor

The first editor milestone: drawing with four pens, erasing, undo and redo, and
saving into the `.onf` file. Open a note in the library to edit it; a note
without any editable page opens in the read-only viewer. Several notes can be
open at once, each in a tab (see `workspace.md`); the pen, color and width and
the clipboard are shared by the tabs.

## Input

Rules from the input spike (`input-spike.md`):

- A stylus and the mouse draw. A finger moves and zooms the page, unless
  "Draw with finger" is on (pen settings sheet).
- The inverted end of a stylus, and a stylus with its side button pressed,
  erase. The eraser tool does the same for any pointer that draws.
- A cancelled pointer drops the stroke that it was drawing.
- The eraser has two modes, chosen in the toolbar while the eraser is
  selected. "Whole stroke" removes whole strokes and shapes. "Part of a stroke"
  cuts out the part within reach of the eraser (the eraser radius plus half the
  line width) as in spec Section 7.6.1: the remaining parts are new strokes at
  the place of the original in the drawing order, they keep color, tool, width
  and flags, a cut end lies on the border of the erased area (position,
  pressure, time and tilt interpolated), a fountain pen stroke gets no taper at
  a cut end, and every part's time starts at 0. A shape cannot keep a partly
  erased outline, so a touched shape is deleted whole. Both modes check the way
  between two pointer samples, so a fast move does not skip ink. One drag is
  one undo step.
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

## Pages

- The editor shows a strip of page pictures at the side (wide screens, the
  pages button toggles it) and a pill with arrows and the page number. On a
  phone the pages button opens the page overview instead.
- Menu (three dots): add a page after the current one, duplicate it, delete
  it, open the overview. A new page has the size and background of the page it
  follows; a copy has the same content.
- The overview shows all pages as a grid. "Select" chooses pages: duplicate
  (one undo step), delete (after a question; a note keeps at least one page),
  move (one page, to a position by number). Dragging pages to reorder is not
  implemented.
- Adding, removing and moving are steps in the same history as drawing, so the
  undo button takes them back. They are saved like ink changes, by
  `restructureOnf`: pages are renumbered `p00001` onwards, everything not
  belonging to a page is copied, and images that only deleted pages used are
  removed from the file (Section 7.6: deleted content is not kept).
- Pages that cannot be read are shown with a note, can be moved and deleted,
  but not copied. A file of a newer major version cannot get other pages.
- Page pictures are made on demand, one per frame, and again 0.6 s after the
  ink of a page stopped changing.

## Layers

A page has layers as in spec Sections 3.4 and 5.6: numbers 1 to 65535, drawn
bottom to top, and a layer exists only while something is on it. The editor
has an *active layer* per page (not saved, not undoable); new ink, text and
images go to it, by default the top layer. The layers button (in the More menu
on a phone) opens a sheet that lists the layers top first with what each
holds. A tap makes a layer active, the arrows swap it with its neighbour (one
undo step; the numbers of the two layers are exchanged), and two buttons add a
new layer above or below the active one. If no number is free between two
layers they are renumbered at even spacing. Erasing and selecting work on all
layers. See SPEC-FINDINGS F46.

## Page overview

The page strip opens pages; a long press (or a right click) on a page opens a
menu to move it up, down or to a position, or to delete it. The overview opens
pages and chooses them: duplicate, move to a position (one page), delete (not
all pages; asks first), plus add a page, insert a blank page after a chosen
one, select all, and undo and redo. A long press on a page in the overview
picks it up, and dropping it on another page puts it at that place.

## Fingers

The hand button at the end of the toolbar (and the switch in the pen settings)
sets "Draw with finger", and the choice is kept with the other tool settings.
With the pens a finger moves and zooms the page unless it is on. With the select and the text tool (and so for images, which are edited
with the select tool) a single finger always works on the page: it draws the
lasso, moves the selection, pulls the handles and places or edits text. A
second finger stops that and turns the two into a pinch that moves and zooms
the page; a finger that starts beside the page moves it as well.

## Selecting and moving

The Select tool draws a lasso; strokes and shapes with at least half of their
points inside are selected (`NoteEditor.inkInPolygon`). A tap without a drag
selects the ink under it, a tap beside it ends the selection, as does another
tool or Escape. A box shows the selection; dragging inside it moves it, and
the move stays on the page. A whole drag is one step of the history
(`MoveInk`; `NoteEditor.moveInk` merges the moves of a group), and the moved
ink keeps its place in the drawing order. A bar at the top shows the count and
has Delete (also the Delete key) and Clear. Undo and redo end the selection.
Only ink can be selected; text and images are not editable yet.

## Shapes

Holding the pen still for 0.35 s at the end of a stroke (it may wander 6 px)
turns the stroke into the nearest line, ellipse, rectangle or triangle
(`recognizeShape` in `inkflux_core`; the switch "Snap to shapes" in the pen
settings turns it off). The recognizer resamples the stroke, accepts a line if
it stays within 7 % of its chord, and otherwise fits an ellipse, a rectangle
(smallest box over all turns) and a triangle (three extreme points) and takes
the one with the smallest mean distance, if that is under 4.5 % of the
diagonal. Nearly round ellipses become circles, nearly equal rectangles
squares, angles within 4 degrees of an axis become exact. A tick of haptic
feedback tells that it snapped. Moving the pen on resizes the shape: the handle
nearest to the pen follows it (`dragShapeHandle`); lifting adds it as a
`ShapeElement` in one step. A stroke that looks like nothing stays a stroke.
A shape has no pressure and is drawn at its base width, so the shape gets the
mean width the stroke was drawn with (pressure and taper of a ballpoint or
fountain pen included; pencil and highlighter keep the pen width), and it
looks as wide as the stroke did.

The button "Color and width" of the selection bar changes colour and width of
the selected strokes and shapes afterwards (`NoteEditor.changeInk`; a slider
drag is one step). A highlighter keeps its transparency and its own range of
widths.

A single selected shape shows handles (the end points of a line, the vertices
of a triangle, the eight box handles of an ellipse and a rectangle, turned
with the shape). Dragging one reshapes it; the drag is one step
(`NoteEditor.reshapeInk`). A circle or square keeps its proportions at a
corner.

## Images

The image button of the toolbar asks for a file (`FileExchange.pickImage`),
makes it ready (`lib/editor/image_import.dart`) and places it on the page in
view, selected, with the select tool active. PNG, JPEG and WebP are embedded as
they are after a check of the header size (at most 100 million pixels, Section
9.2.3); other formats the engine can decode, and JPEGs with an EXIF
orientation, are stored as PNG (F37). The picture is scaled to at most 60% of
the page and keeps its proportions.

With the select tool a tap or a lasso selects images together with ink. A drag
inside the selection moves everything selected. When exactly one image is
selected it has eight handles: a corner scales it keeping the proportions, a
side stretches one axis. The bar offers Crop (the handles then cut the picture
and keep the scale of what stays visible, Section 9.4.5), Reset crop, Bring to
front, Send to back and Delete. Every drag is one undo step
(`NoteEditor.changeAssets` merges the steps of a group).

On save the `assets` array of a changed page is written again from the layers
(entries of the file keep their unknown keys), new asset files are added
without compression, and asset files that nothing refers to any more are
removed (F38). Images cannot be rotated (F39).

## Text

The Text tool (a button of the toolbar) places and edits text boxes
(Section 8). A tap puts a new box (one line high, 6 cm wide) at that place,
a drag makes a box of the dragged size, and a tap on an existing text edits
it. The text is edited in place: a field sits where the box is, is scaled
with the page and uses the fonts and the line height of the painted text
(`lib/editor/text_edit.dart`); the painted copy is hidden meanwhile
(`PageTileCache.hideText`). The colours and the three sizes of the toolbar
(10, 12 and 20 pt) are the style of new text, and while a text is edited they
apply to the selected characters, or to all of it if nothing is selected. A
bar above shows Bold, Italic, Underline, Strike-through, the font family
(sans serif, serif, monospace) and Delete and Done. Spans follow typing
(`adjustSpans`, F41).

The whole edit is one undo step, and an empty new text leaves nothing at all
in the history (`NoteEditor.cancelGroup`). A tap elsewhere, another tool,
Escape, undo or Done ends the edit; a box that is lower than its text grows
(F42).

With the select tool a text is selected by a tap or a lasso like ink and
images, moved with a drag, and, when it is the only thing selected, stretched
with the eight handles (it wraps again) or edited with the pencil button of
the bar. A text is saved in the `text_objects` array of its page; entries the
editor did not change are written back as they were, with all their keys.

## PDF

A PDF file can become a note, or its pages can be added to a note (Section
9.2.2 and 9.4.4, F43 to F45). The library shows a PDF as a plain file; tapping
it opens the import dialog of the design (title of the note, and whether the
PDF stays or is moved into the note, which deletes the file after a question).
A PDF that the import button picks goes through the same dialog, without the
choice of moving. In the editor, "Insert PDF pages" in the menu asks for a
PDF file and, after a question, adds one page for each PDF page after the
page in view (one undo step).

`lib/pdf/pdf_engine.dart` wraps PDFium (the `pdfrx` package): the number and
sizes of the pages, and pictures of pages. Files that do not start with
`%PDF-`, are encrypted, need a password or cannot be read are refused with a
message. `NoteEditor.addPdfPages` makes the pages; a note from a PDF is a new
empty note that gets the pages and loses its own page (`buildNoteFromPdf`),
so it is saved like any other note. The PDF file is embedded once and
referenced by every page.

`ImageStore` draws PDF pages on demand: when a page comes into view, in the
background, with a few kept at full size and small pictures for the
thumbnails. In the tests the PDF library is found in the build directory
(`.dart_tool/hooks_runner/shared/pdfium_dart`) or by the environment variable
`INKFLUX_PDFIUM`; without it the PDF tests are skipped.

## Laser pointer and fullscreen

The laser pointer is a tool (a button of the toolbar): wherever a pen, a
finger or the mouse is, the page shows a dot with a short fading tail. It
works on every page, also on one that cannot be edited, and writes nothing:
no change, no undo step. Its colour and size (6, 9 or 14 pixels) are those of
the toolbar. A mouse or a pen that hovers shows the dot as well; two fingers
move and zoom the page while the laser is chosen, as with the select tool.

Fullscreen (the button at the end of the app bar on wide screens, "Fullscreen"
in the menu, F11) hides the app bar, the toolbar of the wide layout and the page
strip. The tools float at the bottom as on a phone, a button at the top right,
Escape, F11 and the back button leave it. On Android and iOS the system bars
go too (immersive mode); a desktop window is not switched to the screen's
fullscreen, which would need a platform plugin.

## Toolbar

Round, icon-only tool buttons: Pen (the brush chosen last: Ballpoint,
Fountain or Pencil), Highlighter, Eraser, Select, Text, Laser pointer, and
Image (which adds a picture and is no tool); the selected one is filled with the
accent. Tapping the selected button opens the settings: brush, colour, width,
"Draw with finger". On wide screens the colours and three widths of the tool
are in the bar itself. On a phone the bar floats at the bottom; its colour
button opens a strip above it with the colours and widths and a button for
all settings. The last tool, the colour and width of each pen and "Draw with
finger" are kept in `tools.json` in the app support directory (written
atomically, read leniently) and come back at the next start.
The icons are the drawings of the design boards (SVG path data drawn by
`lib/ui/ink_icon.dart`); the fountain pen and pencil icons were added because
the boards only have one pen.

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

- Partial erasing (Section 7.6.1), selection, shapes, text, images, page
  templates when adding a page, dragging pages in the overview.
- Thumbnails of PDF files that are not notes (notes get one on save).
- Pen hover. The tilt and azimuth of a stylus are recorded in strokes (F47)
  but the width does not depend on them.
- Palm rejection beyond "finger does not draw".
- Watching the open file for changes by other programs; a conflict is found
  when saving.

## Page settings and thumbnails

- Menu "Page settings": kind (blank, ruled, grid, dots), paper color, pattern
  color and spacing, for this page or all pages, as one undo step
  (`NoteEditor.setBackground`). Unknown keys of the `background` object stay;
  a blank background drops the pattern keys. Page size is not changed.
- A save writes `thumbnail.png` (first page, 256 px) when the first page or
  the page order changed or the file has none. The editor screen draws it
  (`PageThumbnails.renderPng`); the library shows it on the file cards.

## Rotating ink

A selection of ink only (no pictures or text boxes, which cannot be turned)
shows a round handle above its top edge. Dragging it turns the ink around the
middle of the selection to any angle (with Shift held, in steps of 15
degrees); the selection
bar has buttons for quarter turns. One undo step per turn
(`NoteEditor.rotateInk`). Ellipses and rectangles get a new `rotation` (Section
7.9.6); strokes, lines and triangles get new points. The tilt and azimuth of
stroke samples turn with the stroke.


## Copy, cut, paste, duplicate

The selection bar (ink, pictures and text boxes alike) has Copy, Cut, Paste
and Duplicate; the keys are Ctrl+C, Ctrl+X, Ctrl+V and Ctrl+D, and the page
menu has Paste. The copy (`NoteEditor.copyClip`) holds the elements in the
drawing order of their page and is kept with the open note, so it can be
pasted on any page of it, also after the page it came from changed or was
deleted. A paste goes to the page in view, on its active layer, with new ids,
and is selected afterwards (`NoteEditor.pasteClip`, one undo step). It keeps
the position of the copy, except on the page the copy came from and for a
second paste on the same page: those move by 10 mm each time, so the copy does
not hide the original. A paste is moved back onto the page if it would
stick out and it fits. Duplicate is copy and paste on the same page in one
step. Pictures are placements of files of the note, so the copy is not meant
for another note, and it does not use the system clipboard.

Dragging a selection over another page shows a frame there; letting go moves
the selection to that page (a copy there, the original removed, one undo step
with the drag), keeping the grip point under the pen. A page that cannot be
changed is not a target.
