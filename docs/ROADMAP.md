# Roadmap

Direction (from the maintainer): InkFlux is a product of Heine Studios for
students and professionals who want to own their data. First release goes to
F-Droid and GitHub; app stores may follow. Platforms: Android, Linux, Windows.
Sync is Nextcloud only for now, with more backends planned. The S Pen is the
test stylus, but other styluses must work. No AI features for now.

Status is from a read of the code on 2026-11-01, updated on 2026-11-30 for
section 0. Nothing here is verified on a device unless said so.

## 0. Before the first public beta (v0.1)

Must be done; each item blocks the release. Windows is not part of v0.1.

1. **Release signing.** `app/android/app/build.gradle.kts` signs release builds
   with the debug key. Add a signing config read from `key.properties` (not in
   the repo) and document it. F-Droid signs its own builds, GitHub APKs need
   yours. **Done** (`docs/releasing.md`; the release workflow signs with the
   release key and refuses a debug-signed APK).
2. **F-Droid build check.** F-Droid builds from source and rejects prebuilt
   binaries fetched at build time. `pdfrx` downloads PDFium binaries during the
   build (see `THIRD_PARTY_LICENSES.md`). Find out early whether this passes
   their policy; if not, PDF support needs another route (a build recipe that
   compiles PDFium, or a different package). Also pin the Flutter version.
   **Partly done:** PDFium builds from source for arm64 and the APK uses it
   (`docs/releasing.md`). The Flutter version is pinned. The F-Droid recipe
   and the merge request are open.
3. **Source URL.** `app/lib/ui/about_screen.dart` still points to
   `example.invalid`. AGPL needs a reachable source. **Done.**
4. **README.** What it is, features, build, test, licence, link to the spec.
   **Done** for Linux; the Android install notes and screenshots are open.
5. **Metadata.** `metainfo.xml` (Linux), fastlane-style `metadata/` (F-Droid:
   title, short and long description in English and German, screenshots,
   changelog), privacy statement ("no telemetry, no accounts, password in the
   keystore"). **Done** except the screenshots.
6. **Release CI.** On a tag: signed APK, Linux bundle (tar or AppImage or
   Flatpak), later the Windows build. `ci.yml` only checks and tests.
   **Done** for the APK and the Linux tar.gz with `install.sh`.
7. **Dead settings.** Done: the smoothing slider and the export format choice
   are hidden until the features exist (model keys stay).
8. **Data-safety tests on a device.** Kill during a save, full disk, sync
   conflict across two devices, large note, tab restore after a kill.
9. **Spec findings.** Send F1 to F48 to the spec author.
10. **Docs.** Fix the stale "Not done" list in `docs/editor.md`.

## 1. Windows

There is no `app/windows/` folder. Needed: `flutter create --platforms=windows`,
then check `pdfrx` (Developer Mode noted in the licence table),
`flutter_secure_storage`, `file_selector`, the file association for `.onf`,
pen input through Windows Ink (pressure, eraser end, barrel button, tilt),
an installer (MSIX or Inno Setup, or a zip for the GitHub release), and a
Windows CI job. Test with a real pen device before calling it supported.

## 2. Stylus support beyond the S Pen

Input is tested with one device. Before widening the claim:

- Log what Flutter reports for other pens: Wacom (Windows, Linux), Surface Pen,
  Lenovo/Huawei/Xiaomi pens, Pixel/Android generic. Check `PointerDeviceKind`,
  `buttons`, `pressure`, `tilt`, `orientation`, inverted end.
- Make the barrel button action a setting (`input.stylus_button`, already in the
  model): erase, undo, select, none. Today it is fixed to erase.
- Auto-disable finger drawing when a stylus is detected (a setting, default on).
- Pressure curve (`input.pressure_sensitivity` is on/off only) for pens with a
  different range.
- Pen latency test (the camera test of the input spike was never done).
- Pen smoothing: implement, and keep it off the stored data (store the smoothed
  samples; the file format has no smoothing field).

## 3. Own-your-data features

These follow directly from the positioning and are cheap compared with the
competitors' features.

- **Export:** PNG (page or selection), PDF (exists), whole note as `.onf`,
  folder export. Opens the question of "export everything" in one action.
- **Sync backends:** keep `inkflux_storage` as the seam. Next candidates: plain
  WebDAV (already half there in `inkflux_webdav`), a local folder that
  Syncthing handles (works today with the local storage mode, just document
  it), S3-compatible. Optional client-side encryption of notes on the server
  needs a spec decision (the file format has no encryption; it would be a
  wrapper, not a format change).
- **Trash** in the library (also a safety net against accidental delete and
  sync conflicts).
- **Open and import:** `.onf` file association on all three platforms, share
  target on Android.

## 4. Daily-use features students and professionals expect

Ordered by how often they are used.

1. Library **search by title**; later search inside typed text boxes.
2. **Favourites or pinned** notes, and more sort orders.
3. **Zoom and pan locks**, remember zoom and scroll per note.
4. **Page templates** when adding a page, more paper patterns (Cornell,
   music staves) via the existing background types only.
5. **Cross-note paste** (the shared clipboard exists but pastes only into its
   source note).
6. **Hyperlinks and page bookmarks / outline** for long notes.
7. Shortcuts on desktop: Ctrl+C, V, X, A, D and tool keys (today only Z, Y,
   Delete, Esc, F11 and the tab keys).
8. Audio recording tied to strokes is a differentiator in student apps, but the
   format has no field for it. Do not start without a spec proposal.

## 5. Format and spec work

- Rotation of images and text (F39): the spec has no field. Either propose one
  or document the limitation in the user docs.
- Auto paper colour (settings open question 1) needs a spec decision.
- Keep a living list of which Full Reader and Conforming Writer requirements
  are covered by which tests, so the answer to "is the spec precise enough" is
  a table, not a feeling.

## 6. Later

- macOS, iOS, stores (Play, Microsoft Store).
- Handwriting recognition, if the no-AI position changes (an on-device model
  keeps the data promise).
- More languages beyond English and German.

## Suggested order

1. Section 0, items 1 to 3 and 7 (small, unblock everything else).
2. Section 2 (stylus), because input quality is what users judge first.
3. Section 0, rest, then tag v0.1 on GitHub and submit to F-Droid.
4. Section 1 (Windows) and section 3 (export, trash).
5. Section 4.
