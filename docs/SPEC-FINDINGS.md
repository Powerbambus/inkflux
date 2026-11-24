# Spec findings

Findings from implementing ONF 0.5.0 (`docs/specs/SPECIFICATION.md`) in
`packages/onf_format`, working from the written spec only. Each entry names
the section, what is unclear, the reading chosen in the code (marked there
with `// SPEC-AMBIGUITY`), and a suggested spec fix.

## Checked and consistent

- All 15 zigzag and 8 plain varint vectors and all 6 malformed varint vectors
  of Appendix A behave as stated.
- All seven chunks of Appendix C (V1 to V7) decode to the described values
  and re-encode byte for byte. Their `chunk_length` values are correct.

## Findings

### F1. Compression ratio limit rejects legitimate files (Section 4.7)

The limit of 100:1 applies to "any single entry" with no minimum size. Valid
JSON with long repeated text compresses far better than 100:1, for example a
`title` or a text object `content` of 65535 or more repeated characters (the
spec allows 1048576 code points). Such a file is valid by Sections 8.3 and
12.6 but must be rejected by Section 4.7. The ratio of an entry with a
compressed size of 0 and a non-zero size is undefined.

- Chosen: reject an entry with a non-zero size and a compressed size of 0, or
  a ratio above 100:1, using the sizes in the central directory.
- Suggested fix: apply the ratio only to entries above a minimum uncompressed
  size (for example 1 MiB), or only to the total archive, and define the case
  of a compressed size of 0.

### F2. "Paths containing `..`" (Section 4.6)

It is unclear whether a file name such as `notes..v2.txt` counts as
containing `..`. Taken literally it does; the purpose (path traversal) only
requires a path segment equal to `..`.

- Chosen: reject only paths that have a segment exactly equal to `..`.
- Suggested fix: say "a path segment equal to `..`".

Related: Section 4.4 says unknown entries are silently ignored, Section 4.6
says an unsafe path in any entry rejects the archive. The code applies
Section 4.6 to unknown entries too. A sentence in Section 4.4 would settle it.

### F3. How to recognise a symbolic link or a multi-disk archive (Section 4.1)

The spec does not say how these are detected. A symbolic link exists only as a
convention of Unix-made archives (Unix mode bits in the external attributes);
archives made on other systems cannot be checked.

- Chosen: symbolic link if the entry was made on a Unix host (version made by
  high byte 3) and the file type bits are `S_IFLNK`. Multi-disk if the
  end-of-central-directory disk numbers or any entry's disk number are not 0.
  Encrypted if general purpose flag bit 0 or 6 is set or the method is 99.
- Suggested fix: state these criteria.

### F4. Scope of a missing `assets/` entry (Sections 4.2, 12.3.1)

Section 4.2 requires an explicit `assets/` directory entry. Section 12.3.1
lists the file-level conditions and does not include it. It is open whether
its absence is an error at all.

- Chosen: warning (recoverable); the file is read.
- Suggested fix: list it in Section 12.3.1, or make it a SHOULD.

### F5. Meaning of "page directory exists" (Sections 6.1.2, 12.3.1)

A page directory missing from the archive is a file-level error, a missing
`meta.json` or `strokes.bin` in an existing directory is a page-level error.
ZIP archives need no directory entries, so "exists" is undefined when only
file entries are present.

- Chosen: a directory exists if any entry (file or directory) has
  `pages/pNNNNN/` as prefix.
- Suggested fix: define existence this way.

### F6. Background fields that do not apply to the type (Section 6.3.1)

"A reader ignores" `top_margin` and `line_width` for other types, but it is not
said whether an invalid value (for example `top_margin: -5` on a `blank`
background) or invalid `foreground_color` / `spacing` on `blank` is still
malformed. It is also unclear whether such fields should survive a read and
write cycle.

- Chosen: fields that do not apply are neither validated nor kept.
- Suggested fix: say "ignores them without validating them".

### F7. `NO_PRESSURE` with pressure other than 255 (Sections 7.4.3, 7.5.4)

The writer rule is clear. There is no reader rule for a stroke that sets
`NO_PRESSURE` but stores other pressure values. It is not stated whether that
is malformed.

- Chosen: accepted with a warning; the stored values are kept.
- Suggested fix: state "readers ignore the stored values" or "malformed".

### F8. Reading other 0.x.y files (Sections 10.1, 10.2)

Section 10.2 lets a reader refuse MAJOR version `0` files and says it signals
an unsupported version event if it does. It does not say what a reader of
exactly 0.5.0 should do with a 0.4.0 or 0.6.0 file, which Section 10.7 shows
may differ in minor ways only. The reader cannot know.

- Chosen: read it, with a warning (section 10.2) in the issue list.
- Suggested fix: define the event for "same MAJOR 0, different MINOR".

### F9. Duplicate keys in a JSON object (Section 2.3.5)

RFC 8259 leaves the behaviour undefined. The spec says nothing. Two readers
can disagree (first or last wins), which matters for a security-relevant field
such as `hash`.

- Chosen: last key wins (library behaviour).
- Suggested fix: treat duplicate keys as malformed.

### F10. `mstime` range in binary versus JSON (Sections 5.5, 7.4.1)

In `strokes.bin` a `created_at` can be up to 2^64 - 1, in JSON up to
2^53 - 1. A binary value above 2^53 - 1 cannot be converted to JSON, and above
2^63 - 1 it does not fit a signed 64-bit integer. The spec does not say what a
reader does with it.

- Chosen: the value is read as a signed 64-bit Dart integer (values from 2^63
  read as negative); the writer rejects negative values.
- Suggested fix: limit the binary range to 2^53 - 1 as well.

### F11. Identifier format of text objects and assets (Sections 8.3, 9.3.2)

`id` is "unique" within the page, but its format, minimum length and character
set are not defined (the examples use `t00001`, `a00001`). An empty string
would be valid.

- Chosen: any string within the general 65535 code point limit.
- Suggested fix: define a pattern, as for `pages[].id`.

### F12. `crop` for unknown extensions (Sections 9.2.2, 9.3.2)

`crop` is "Only for image assets (`webp`, `png`, `jpg`)". For an unknown
extension (for example `gif`, which readers must show as a placeholder) it is
not said whether `crop` has to be validated. (For `pdf_page` the spec says that
a reader ignores it for every extension other than `pdf`.)

- Chosen: `crop` is validated only for `webp`, `png`, `jpg`. Nothing is
  validated or kept for unknown extensions.
- Suggested fix: state that `crop` is ignored for unknown extensions.

### F13. Value ranges of untyped integers (withdrawn)

Withdrawn: the spec now covers it. `pages[].order` must be exactly 1 to N
(Section 6.1.2), `created_at` of text objects and asset references has its
range in Sections 8.3 and 9.3.2, and the rules for span `start` and `end` are
in Section 8.3.1. The number stays so that other references remain valid.

### F14. Time strings (Section 6.1.2)

"A valid ISO 8601 UTC datetime string with millisecond precision" does not
say whether a leap second (`23:59:60.000Z`) or an impossible date such as
`2026-02-30` is valid.

- Chosen: only real calendar dates and times in exactly the form
  `YYYY-MM-DDThh:mm:ss.mmmZ`; no leap seconds.
- Suggested fix: restrict to the form of the example plus a real date.

### F15. A `strokes.bin` shorter than its header (Section 7.2)

Nothing is said about fewer than 8 bytes, before the magic can be compared.

- Chosen: malformed (page-level).
- Suggested fix: add the case to Section 7.3.2.

### F16. Duplicate `stroke_id` in skipped shape chunks (Section 7.3.2)

The uniqueness rule names "two chunks of type STROKE or SHAPE". A chunk with
tool type 4 is "parsed and checked like every other chunk", so it takes part.
A SHAPE chunk with a `shape_type` that the reader does not know is skipped, but
its `stroke_id` lies in the part of the header that the reader does not
otherwise interpret. It is not said whether such a chunk takes part in the
check.

- Chosen: skipped STROKE and SHAPE chunks take part in the check, provided the
  common header (16 bytes) is intact.
- Suggested fix: say so explicitly.

### F17. Pencil compositing and the path between samples (Sections 7.7, 7.7.4)

Section 7.7 lets a reader draw straight or smoothed paths and requires one
composite per stroke for tools with a fixed opacity. The pencil has a varying
opacity and is outside that rule, but nothing says how its overlapping parts
combine: a pencil stroke that crosses itself, or segments of different
opacity that meet at a joint, can be composited once or several times.

- Chosen: straight segments; opacity per segment from the mean pressure of
  its two samples, rounded to 1/32; segments of equal opacity form one path
  (composited once), runs meet with butt ends.
- Suggested fix: say whether overlaps are composited once per stroke or per
  segment, and whether opacity is per sample or per segment.

### F18. NO_PRESSURE with the fountain pen (Sections 7.5.4, 7.7.3)

Section 7.5.4 says a stroke with `NO_PRESSURE` SHOULD be drawn "at a fixed
width determined by `base_width`". For a fountain pen the width also depends
on the taper (Section 7.7.3.1), which is independent of pressure.

- Chosen: pressure counts as 255 (width `base_width`), and the taper still
  applies.
- Suggested fix: state whether the taper applies to a stroke without
  pressure.

### F19. Highlighter blending against an undefined backdrop (Sections 6.3.2, 7.7.5)

The highlighter multiplies with everything beneath it, the page background
included. A background `color` with an alpha below `FF` is composited over a
backdrop that the spec leaves to the host, so the result of the multiply is
not defined for such pages. The spec also does not say whether the alpha of
the highlighter colour is applied before or after the multiply.

- Chosen: a white backdrop; the colour is multiplied with its alpha as
  source opacity (the W3C compositing formula with a source alpha).
- Suggested fix: define the backdrop for the multiply (for example white),
  or state that multiply is evaluated against the composited result.

### F20. Text metrics: position in the line box and size units (Sections 8.4.3, 8.6.1)

Section 8.6.1 fixes the line height at 120% of the largest font size but not
where the glyphs sit in it (how the extra 20% is split above and below), so
two readers put the same text at different heights. Section 8.4.3 converts
coord units to points, which are a device-dependent unit on screens. Whether
`bold` may be synthesised for a family without a bold face is not stated.

- Chosen: the extra leading is split evenly; the font size in coord units is
  used directly in page coordinates (the same physical size); bold is weight
  700 of the resolved family and the engine decides about synthesis.
- Suggested fix: define the baseline position inside the line box and say
  that the conversion to points is only for explanation.

### F21. Font substitution cannot be observed on every platform (Section 8.4.2)

The reader MUST signal a substitution, including a platform alias that maps
the requested family to another one. A toolkit often hides which family was
chosen: Flutter text layout reports nothing about it. An alias such as
Helvetica to Nimbus Sans cannot be told from the font itself.

- Chosen: a family counts as available if text set in it measures differently
  from text set in a family that cannot exist. A family that falls back to
  the platform default is reported; an alias to a font of different metrics is
  not seen, and a font with the metrics of the default is reported although
  it is the requested one. The notice names the generic family as the used
  font, not the concrete family.
- Suggested fix: state the required event for toolkits that cannot name the
  resolved family (for example "report the requested family and the generic
  family").

### F22. Image crop sampling and decoder orientation (Sections 9.2.3, 9.4.3, 9.4.5)

The region and the scaling to the placement are defined, the resampling is
not, so the edge pixels of a crop and the sharpness of a scaled image differ
between readers. Readers that use a platform decoder cannot always switch off
EXIF orientation, which Section 9.2.3 requires.

- Chosen: the engine's medium-quality filter; orientation not verified.
- Suggested fix: say that the filter is implementation-defined, and give a
  reference image with an orientation tag as a test file.

### F23. Which pattern lines at the edges are drawn (Section 6.3.2)

"No line is drawn at a Y coordinate less than `top_margin`" and lines are
drawn "across the full page" do not say whether a line at exactly
`top_margin`, or at exactly the page width or height, is drawn. It is also
open how a pattern denser than a physical pixel is handled.

- Chosen: lines and dots at `top_margin` and at the page edges are drawn; a
  pattern with a spacing below one physical pixel is skipped.
- Suggested fix: use "at least" and "at most" wording, and state the
  minimum.

### F24. Size of the placeholder of an unreadable page (Section 12.3.1)

A page-level error requires a placeholder "in place of the page", but when
`meta.json` is unreadable the page size is not known.

- Chosen: A4 portrait.
- Suggested fix: name a size for the placeholder.

### F25. Precedence of asset events (Sections 9.2.2, 9.2.3, 9.3.2)

One asset reference can be of an unsupported format, missing and corrupt at
the same time (for example `.gif` with a wrong hash and no file). The spec
signals each event separately and does not say which one the reader reports,
or whether the hash of a file with an unsupported extension is checked.

- Chosen: the first of: unsupported extension, missing file, hash mismatch,
  wrong magic number, damaged header, size limit, crop outside the image.
- Suggested fix: state the order, or say that one event is enough.

### F26. Detecting an encrypted PDF (Section 9.2.3)

"A PDF that is encrypted MUST NOT be embedded; a reader that finds an
encrypted PDF treats the asset as corrupt" without saying how to detect it
without a full PDF parser, which a reader that cannot render PDF does not
have.

- Chosen: a `/Encrypt` entry anywhere in the file (can also match text inside
  a stream).
- Suggested fix: name the test, for example the `/Encrypt` key of the trailer
  dictionary.

### F27. Clipping to the page versus to the text box (Sections 6.5, 8.6.5)

Content outside the page SHOULD be clipped; text MUST be clipped to its box.
A text box that extends beyond the page has two clip rules.

- Chosen: everything is clipped to the page, text also to its box.
- Suggested fix: say that the page clip applies to all objects.

### F28. Line breaking at the box width (Section 8.6.3)

The Unicode line breaking rules are required, but trailing spaces and where a
break falls when a word is exactly as wide as the box are not stated.
Toolkits differ in whether trailing spaces count towards the width. The
engine's paragraph layout is used, which implements UAX #14 and breaks an
overlong word; the rule "between grapheme clusters" is not verified for every
script.

- Suggested fix: say that trailing white space does not count towards the
  line width, and give a test with an overlong word.

### F29. The default highlighter alpha is a writer rule (Section 7.7.5)

The `0x66` in Section 7.7.5 is a recommendation for writers; a reader always
uses the stored alpha. This is consistent, but easy to misread as a default
that a reader applies.

- Chosen: the stored alpha is used.
- Suggested fix: none needed; optionally mark the sentence as writer-only.

### F30. A thumbnail after an edit (Sections 4.3, 7.6)

`thumbnail.png` is optional and shows the first page. The spec does not say
what a writer must do with an existing thumbnail when it changes that page.
A stale one shows ink the user has since erased, which Section 7.6 forbids
keeping "in any form"; a missing one is allowed.

- Chosen: a save that changes the first page or the page order writes a new
  `thumbnail.png` (longest side 256 px, drawn by the app); if none can be
  drawn (for example a PDF page that is not rendered yet) the old one is
  removed. A save that changes only other pages keeps the thumbnail. A change
  of the background counts as a change of the page.
- Suggested fix: say that a writer that changes the first page MUST update or
  remove the thumbnail, and cite Section 7.6 as the reason.

### F31. Which layer new ink goes to (Sections 3.4, 7.6)

Ink is ordered per layer, and Section 7.6 tells a writer to append to "a layer".
The spec has no notion of an active layer, so it does not say which layer a
new stroke joins when a page has several.

- Chosen: the highest layer of the page (layer 1 if there is none), so that new
  ink is drawn above everything, including text and images of lower layers.
  This is the default when the user has chosen no active layer (see F46).
- Suggested fix: say that the choice is the application's, and that the top
  layer is the usual one.

### F32. Editing a file that holds data the reader skips (Sections 10.5, 7.6.1)

Section 10.5 tells a *reader* to skip unknown keys, chunk types and tool types.
It says nothing about a *writer* that edits such a file: may it drop the
unknown data, must it keep it? Dropping silently loses data of a newer
producer; keeping it conflicts with "erased data is removed" only for ink the
user erased, not for chunks nobody touched.

- Chosen: an edit rewrites only the `strokes.bin` of pages whose ink changed,
  and copies every other entry and every JSON key as it was. A page whose
  `strokes.bin` contained something the reader skipped (unknown chunk or
  shape type, removed tool type 4, unusable samples) is read-only, so nothing
  is lost.
- Suggested fix: add a rule for writers, for example "A writer SHOULD preserve
  unknown JSON keys and unknown archive entries it does not change, and MUST
  NOT silently drop unknown chunks of a page it rewrites", or the opposite
  with a note that dropping is allowed.

### F33. Assets after pages are deleted (Sections 7.6, 9.2.3)

Section 7.6 forbids keeping deleted objects "in any form", and Section 9.2.3
allows unreferenced files in `assets/`. A deleted page that placed an image
leaves that image in the archive unless the writer removes it. The spec does
not say that a writer must.

- Chosen: an asset is removed when only deleted pages used it and no remaining
  page uses it. If a deleted page's `meta.json` could not be understood, all
  assets stay, because it is unknown what it used.
- Suggested fix: say that a writer that deletes a page SHOULD remove assets
  that no page refers to any more.

### F34. A page that is added to an existing note (Section 6.2)

The spec defines the fields of a page but no default size or background for a
new page.

- Chosen: a new page copies size and background of the page before it (A4
  portrait, blank white if that page cannot be read).
- Suggested fix: none needed; optionally mention that the choice is the
  application's.

### F35. Which layer a new image goes to (Sections 3.4, 9.4.1)

Same gap as F31: the spec has no active layer, and Section 9.4.1 draws the
assets of a layer below its text and ink.

- Chosen: a new image goes to the top layer of the page, at the end of that
  layer's asset order. Ink on that layer, old and new, is drawn above it, so a
  picture can be written on, but it cannot hide ink of its own layer. This is
  the default when the user has chosen no active layer (see F46).
- Suggested fix: as for F31; optionally say that a writer may place an image
  on a new layer above all others if it should cover existing ink.

### F36. The id of an asset placement (Section 9.3.2)

The spec requires an `id` that is unique on the page and gives no format.

- Chosen: `a` and five digits (`a00001`), the smallest one not used on the page.
- Suggested fix: none needed; the examples in the spec show this form.

### F37. Orientation of pictures that are added (Section 9.2.3)

A writer must apply EXIF orientation to the pixels and a reader must ignore
it. The spec does not say how a writer finds out whether the platform decoder
already applied the orientation.

- Chosen: a JPEG with an EXIF orientation other than 1 is decoded with the
  engine's decoder and stored again as PNG, so that the file holds the pixels
  as the user saw them in the app. Whether the engine applies the orientation
  is not checked; if it does not, a sideways photo stays sideways, as the
  user saw it. Other formats are embedded as they are.
- Suggested fix: none; perhaps a note that the pixels a writer stores are
  those it shows.

### F38. Assets that the user deleted (Sections 7.6, 9.2.3)

Section 9.2.3 says readers ignore unreferenced files in `assets/`; nothing
says what a writer does with them. Section 7.6.1 says erased ink must not stay
in the file, and a deleted picture is the same kind of content.

- Chosen: an asset file that pages referenced (when the file was opened or in
  this session) and that no page refers to after a change is removed on save.
  Files that were already unreferenced when the file was opened are left
  alone. If a page could not be read, nothing is removed, because it may use
  the file.
- Suggested fix: say that a writer SHOULD remove assets that no placement
  refers to after the user deleted the last one (see F33).

### F39. Rotating a picture (Sections 9.3.2, 9.2.3)

An asset reference has no rotation. A picture can only be turned by writing
new pixels, which is a different asset with another hash.

- Chosen: the editor does not rotate pictures. It moves, resizes (also
  stretching one axis, Section 9.4.3), crops (Section 9.4.5) and changes the
  order of pictures.
- Suggested fix: none for 0.5.0; a `rotation` field would be needed for
  non-destructive turning.

### F40. The font of a new text object (Sections 8.3, 8.4.1)

`font_family` is required and may be any name; the spec does not say what a
writer puts there when the user has not chosen a particular font.

- Chosen: the generic family itself (`sans-serif`, `serif`, `monospace`) is
  written as `font_family`, with the same value as `generic_family`. A reader
  does not have to substitute anything for it (the reader of this app counts
  a generic name as no substitution).
- Suggested fix: say that a writer without a font choice may use a generic
  family name as `font_family`.

### F41. How styles follow edits of the content (Section 8.3.1)

The spec defines spans for a given content but not what happens to them when
the user types.

- Chosen: the first and the last characters that an edit did not change keep
  their styles (moved if the length changed); what was typed or pasted gets
  the default style of the text object; a span that reached into the changed
  part is cut there; spans that become empty are dropped; neighbouring spans
  with the same style are merged, and entries that say what the default says
  are left out. The style buttons act on the selected characters, or on the
  whole text if nothing is selected (the defaults change then and the spans
  lose that property). Positions are counted in Unicode code points, not
  UTF-16 units.
- Suggested fix: none needed; it is the application's choice.

### F42. The height of a text box (Sections 8.3, 8.6.5)

The spec clips text at the box and says nothing about boxes that grow.

- Chosen: while a text is edited it is shown in full; when the edit ends, a
  box that is lower than its text (at 120% line height, Section 8.6.1) is
  made as high as the text needs, up to the end of the page. Nothing is
  cut off by the app, so the content is always visible; a box the user made
  smaller afterwards clips as the spec says.
- Suggested fix: none needed.

### F43. PDF pages in a note (Sections 9.3.2, 9.4.4)

The spec shows how a placement of a PDF page is stored but not how a writer
makes a note from a PDF.

- Chosen: a PDF becomes one note page for each PDF page. The note page has the
  size of the visible area of the PDF page (CropBox intersected with the
  MediaBox, rotation applied; read with PDFium) in coord units, rounded from
  points (1 pt is 35.28 coord units), a blank white background, and one
  placement at 0, 0 with the size of the page. All placements share one file,
  which is stored once. Adding the pages to an existing note works the same,
  each page with the size of its PDF page.
- Suggested fix: none needed; optionally describe this as the usual way.

### F44. Encrypted PDFs (Section 9.2.3)

A writer must not embed an encrypted PDF. The spec does not say how a writer
finds out. Section 9.4.4 says that a PDF that requires a password is handled as
corrupt; it is not said whether a PDF that opens without a password but has an
owner password counts as encrypted.

- Chosen: the importer opens the file with PDFium without a password and
  refuses it if the library says it is encrypted or needs a password (also
  when it could be opened with an empty user password). The reader of the
  model, which does not parse PDF, looks for `/Encrypt` in the file.
- Suggested fix: say whether a PDF that opens without a password but has an
  owner password counts as encrypted.

### F45. Drawing PDF pages (Section 9.4.4)

Section 9.4.4 defines which annotations are drawn and says that the page is
drawn on opaque white and scaled to the placement.

- Chosen: PDFium draws the page on white with its own rule for annotations
  (the ones with an appearance; links and pop-ups are not drawn), without
  form-filling. The Hidden and NoView flags and the use of `/AS` for states
  are left to the library and are not checked against the rule of the spec.
  A page is drawn at about 200 dpi (400 to 2400 pixels wide) and scaled by the
  engine, so a page that is zoomed in a lot is soft. At most ten pages at
  full size and 300 small ones for the thumbnails are kept in memory; a page
  that is not drawn yet shows white paper.
- Suggested fix: none; a conformance test file with annotations of each kind
  would show where a library differs.

## Implementation notes (not spec findings)

- ZIP64 reading is delegated to the `archive` package. Writing of ZIP64 (more
  than 4 GiB or 65535 entries) is not exercised by any test.
- Assets are held in memory as `Uint8List`; large PDFs are not streamed.
- Unknown JSON keys and unknown chunks are dropped on read, so a rewritten
  file does not contain them.
- The writer always stamps `onf_version` 0.5.0 and numbers pages `p00001` up
  in display order.
- Assets are checked for presence and SHA-256 only; magic number, decoded size
  and crop-versus-image checks (Section 9.2.3, 9.4.5) belong to decoding and
  are not done yet.
- The code assumes 64-bit integers (Dart VM); it is not meant for the web
  (JavaScript) target.
- Tool type `4` ink (ONF 0.3.x line eraser) is dropped by the format reader
  (Section 7.4.2 says skip it), and unknown JSON keys and chunk types are
  dropped too. The document model of `inkflux_core` keeps everything the
  format reader returns, but a later writer cannot restore what the reader
  already dropped; that needs the format layer to keep unknown data.
- The viewer draws circles and ellipses as cubic curves. On the Impeller
  OpenGL ES backend on Linux, `drawCircle`, `drawOval`, an oval path and
  conic arcs were drawn as filled boxes at the zoom of the viewer; this is a
  renderer problem, not a spec finding.
- The viewer decodes images with the engine's decoder after checking the
  header size (Section 9.2.3), so the limit is applied before decoding.
- The editor saves with `patchOnf` (or `restructureOnf` when pages were added, removed or moved): the original archive is copied entry by
  entry, only `modified_at` and the `strokes.bin` of changed pages differ, and
  the result is read back with the reader before it is written. A changed
  `strokes.bin` is always stored uncompressed and the manifest is deflated
  (Section 11.5), whatever the old entries used.
- Pictures are added, moved, resized, cropped, reordered and deleted in the
  editor (F35 to F39); the file's asset entries keep their unknown keys, and
  a changed `meta.json` is deflated.
- The eraser has two modes. One deletes whole strokes and shapes (Section
  7.6). The other erases part of a stroke (Section 7.6.1): the remaining samples
  form new strokes at the position of the original in the ink order, and a
  shape that is touched is deleted as a whole.
- New highlighter strokes use the colour alpha `0x66` recommended by Section
  7.7.5; the other pens are opaque. Strokes are written with a timestamp per
  sample, no tilt, and `NO_PRESSURE` for the mouse and for pointers that
  report no pressure range.

### F46. Choosing, adding and reordering layers (Sections 3.4, 5.6, 7.6)

Section 5.6 says there is no layer table and that a layer exists exactly when
an object refers to it. It does not say how an application offers layers to a
user, so three things are left open: how the user chooses the layer new
content goes to (F31, F35), how a new layer gets its number, and how layers
change order.

- Chosen: the editor has an active layer per page. It is view state, not in
  the file. New ink, text and images go to it. Without a choice it is the top
  layer. A new layer is only a number until something is put on it; an empty
  layer is never written, so it is gone after saving and reopening.
- Chosen: a new layer above (below) the active one gets the middle of the
  free numbers up to its next neighbour (or to 65535, or to 0). If no number
  is free between two layers, all layers are renumbered at evenly spaced
  numbers; this is one undo step and keeps the order.
- Chosen: moving a layer up or down swaps the numbers of the two layers, so
  each keeps its content and the objects trade places in painter's order.
- Not done: moving objects between layers, deleting a layer as such, and
  hiding a layer (the spec has nothing to store a name or a visibility flag).
- Suggested fix: add a note to Section 5.6 that a writer may renumber the
  layers of a page, that only the order matters, and that an empty layer
  cannot be stored.

### F47. Direction of tilt and azimuth (Section 7.5.1)

The spec says the azimuth is where "the pen tip points" (0 = top of the page,
clockwise) and that a positive `tilt_x` means the pen "tilts toward the
right". A pen's tip is on the page, so "tip points" and "tilts toward" can be
opposite directions, and the spec does not say how `tilt_x`, `tilt_y` and
`azimuth` relate when a pen has both.

- Chosen: all three describe the direction the pen leans to (its upper end
  moves that way). From Flutter's `tilt` and `orientation` the editor stores
  `tilt_x = atan(tan(tilt) * sin(azimuth))`,
  `tilt_y = atan(-tan(tilt) * cos(azimuth))`, `azimuth = orientation`. Turning
  ink turns the azimuth by the same angle and the tilt as a vector.
- Suggested fix: state which end of the pen the direction is for, and give the
  formula that ties `tilt_x`/`tilt_y` to the azimuth (or say they are
  independent measurements).


### F48. No document-level default background (Sections 5, 6.3)

The spec defines a background only per page. A reader or writer cannot tell
that "pages added later should look like this" is a property of the document,
so a new page can only copy a page that exists. The app offers "new pages
only" in the page settings; the choice is kept in the editor while the note
is open and is lost when it is closed.

- Chosen: not stored in the file; new pages copy the model page when nothing
  was chosen.
- Suggested fix: an optional `default_background` object in the manifest with
  the shape of a page `background`, used by writers for pages they add. Readers
  would ignore it.
