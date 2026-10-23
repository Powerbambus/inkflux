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

### F12. `crop` and `pdf_page` for unknown extensions (Sections 9.2.2, 9.3.2)

`crop` is "only for image assets" and `pdf_page` "REQUIRED if `extension` is
`pdf`". For an unknown extension (for example `gif`, which readers must show
as placeholder) it is not said whether `crop` has to be validated.

- Chosen: `crop` is validated only for `webp`, `png`, `jpg`; `pdf_page` only
  for `pdf`. Nothing is validated or kept for unknown extensions.
- Suggested fix: state that the fields are ignored for unknown extensions.

### F13. Value ranges of untyped integers (Sections 2.3.5, 6.1.2, 8.3.1)

Section 2.3.5 bounds JSON integers by "the range of their target type", but
`pages[].order`, span `start` and `end`, and `created_at` of text objects have
no target type. 

- Chosen: any integer in the safe JSON range (-2^53 + 1 to 2^53 - 1) for
  `order`, which must then match 1 to N; `start` at least 0 and `end` at
  least 1 (and not above the content length); `created_at` at least 0.
- Suggested fix: name the target type of each field.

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

### F16. Duplicate `stroke_id` in skipped chunks (Section 7.3.2)

The uniqueness rule names "two chunks of type STROKE or SHAPE". A chunk that
the reader skips (tool type 4, unknown shape type) is still such a chunk, but
an unknown shape type's `stroke_id` lies in the part of the header that the
reader does not otherwise interpret.

- Chosen: skipped STROKE and SHAPE chunks take part in the check, provided
  the common header (16 bytes) is intact.
- Suggested fix: say so explicitly.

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
