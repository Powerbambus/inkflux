# Settings

This document lists every setting of InkFlux. It is kept in sync with the code
in `app/lib/settings/`: a setting that is added, renamed or removed changes this
file in the same commit.

## 1. Overview

There are two kinds of settings.

- **App settings** belong to the device, the account or the user. They are
  global, stored by the app, and never written into a note file.
- **Document settings** belong to one note and travel with it. They live in the
  `.onf` file and are read and written only through the format layer
  (`packages/onf_format`, `packages/inkflux_core`). The app does not invent
  fields for them.

Rule: **device, account or user = app setting; travels with the note = document
setting.**

Status values: **v1** is implemented, **later** is a field in the model and in
this document with no UI and no logic yet.

Ranges are enforced when the settings file is read: a wrong type or a value out
of range gives the default, so a damaged file never blocks the app.

## 2. App settings

Scope is "app" for every table in this section. Keys are the names in
`settings.json`, grouped as shown. Dart names are in
`app/lib/settings/settings_model.dart` and `app_settings.dart`.

### 2.1 Storage

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `storage_mode` | enum | `local`, `nextcloud` | not chosen until the first-run choice, then `local` | app | v1 (field and UI; the switch is a stub) | Where notes are stored. Changed only through a confirmation dialog. |
| `local_folder_path` | string | a folder path | the app directory (Android: app-private) | app | v1 | Folder of the local storage. |
| `nextcloud.server_url` | string | URL | empty | app | v1 (field and UI only) | Nextcloud server. |
| `nextcloud.username` | string | text | empty | app | v1 (field and UI only) | Nextcloud user name. |
| app password | secret | text | none | app | v1 (field and UI only) | **Not in `settings.json`.** Held by the credential store (secure storage). |
| `nextcloud.scope` | enum | `root`, `appFolder`, `selected` | `appFolder` | app | v1 | What is kept on the device: the whole Nextcloud, one folder, or chosen folders. See `docs/sync.md`, section 2. |
| `nextcloud.base_folder` | string | folder path on the server | `InkFlux` | app | v1 | The folder of scope `appFolder`. Blank means `InkFlux`. |
| `nextcloud.folders` | list of strings | paths on the server | empty | app | v1 | The folders of scope `selected`. |
| `watch_folder` | bool | `true`, `false` | `true` | app | v1 | Pick up changes made by other programs while the library is open. |
| `show_pdfs` | bool | `true`, `false` | `true` | app | v1 | List PDF files in the library as plain files. |
| `restore_tabs` | bool | `true`, `false` | `true` | app | v1 | Open the notes that were open at the last close again at start (the open tabs, see `docs/workspace.md`). The tab list itself is kept in `workspace.json`, not in `settings.json`. |
| `paper_colors` | map | note path to `auto`, `light`, `dark` | empty (every note `auto`) | app | v1 | How this app shows the paper of one note (per-note display choice, see section 4). |
| test connection | action | none | none | app | v1 (stub) | Checks server URL, user and password. |
| clear cache | action | none | none | app | v1 (stub, visible only in nextcloud mode) | Deletes the local copy of server notes. |

### 2.2 Sync (nextcloud mode only)

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `sync.mode` | enum | `automatic`, `manual` | `automatic` | app | v1 | When the app syncs. |
| `sync.conflict` | enum | `keepBoth`, `newerWins` | `keepBoth` | app | v1 (setting only, logic is a stub) | What happens when both sides changed a note. |
| `sync.wifi_only` | bool | `true`, `false` | `true` | app | later | Sync only on Wi-Fi. |
| `sync.interval_minutes` | int | 1 to 1440 | 15 | app | later | Minutes between automatic syncs. |

### 2.3 Appearance

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `appearance.theme` | enum | `system`, `light`, `dark` | `system` | app | v1 | Theme of the app. In dark mode the UI and the default paper are shown dark. |
| `appearance.language` | enum | `system`, `de`, `en` | `system` | app | later | Language of the UI. |
| `appearance.ui_scale` | double | 0.8 to 1.5 | 1.0 | app | later | Scale factor of the UI. |

### 2.4 Defaults for new notes

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `new_notes.paper` | enum | `followsTheme`, `light`, `dark`, `blank`, `grid`, `lined`, `dotted` | `followsTheme` | app | v1 | Paper of a new note. `followsTheme`, `light` and `dark` give blank paper with that color mode (`auto`, `light`, `dark`); `blank`, `grid`, `lined` and `dotted` give that pattern on paper that follows the theme. The dialog can still change everything per note. The pattern is also the start value of the paper choice when a note is made from a PDF. |
| `new_notes.format` | enum | `a4`, `a5`, `letter` | `a4` | app | v1 | Page size of a new note. |
| `new_notes.orientation` | enum | `portrait`, `landscape` | `portrait` | app | v1 | Orientation of the first page of a new note. |

### 2.5 Pen and input

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `input.only_pen_draws` | bool | `true`, `false` | `true` | app | v1 | Only the pen draws; fingers scroll and zoom (palm rejection). Sets the finger switch of the toolbar each time a note is opened; the switch changes it for the open note only. |
| `input.smoothing` | int | 0 to 10 | 5 | app | v1 (setting only, not yet applied) | Pen smoothing level. |
| `input.stylus_button` | enum | `none`, `eraser`, `undo` | `none` | app | later | Action of the stylus side button. The value set is provisional. |
| `input.detect_eraser_end` | bool | `true`, `false` | `true` | app | later | Treat the eraser end of a stylus as the eraser. |
| `input.pressure_sensitivity` | bool | `true`, `false` | `true` | app | later | Pressure changes line width. A curve is an open question. |

### 2.6 Gestures

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `gestures.zoom_min` | double | 0.1 to 1.0 | 0.5 | app | v1 | Smallest zoom, as a factor of the zoom that fits the page width. Read when a note is opened. |
| `gestures.zoom_max` | double | 2.0 to 16.0 | 8.0 | app | v1 | Largest zoom, as a factor of the page at its natural size. Read when a note is opened. |
| `gestures.two_finger_tap_undo` | bool | `true`, `false` | `false` | app | later | Two-finger tap undoes. |
| `gestures.three_finger_tap_redo` | bool | `true`, `false` | `false` | app | later | Three-finger tap redoes. |
| `gestures.page_swipe` | bool | `true`, `false` | `false` | app | later | Switch pages by swiping. |

### 2.7 Editor behavior

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `editor.autosave_seconds` | int | 1 to 60 | 5 | app | v1 | Delay between the last change and the automatic save. Read when a note is opened. |
| `editor.remember_tool` | bool | `true`, `false` | `true` | app | v1 | Restore the last tool, color and width at the next start. Off: `tools.json` is neither read nor written. |
| `editor.keep_screen_awake` | bool | `true`, `false` | `false` | app | later | Keep the screen on while writing. |

### 2.8 Export

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| `export.format` | enum | `pdf`, `png`, `onf` | `pdf` | app | v1 (setting only, not yet read) | Default export format. Only PDF exists so far. |
| `export.include_paper` | bool | `true`, `false` | `true` | app | v1 | Include the paper background in the export (applied to PDF). |
| `export.dpi` | int | 72 to 600 | 150 | app | later | Resolution of raster output. |

### 2.9 About

Not stored. Shows the app version, the supported ONF version (0.5.0), the
licenses and the link to the repository. Status: v1.

## 3. Document settings

These live in the `.onf` file (spec 0.5.0, Section 6). The app reads and writes
them through the format layer only.

| key | type | allowed values | default | scope | status | description |
|---|---|---|---|---|---|---|
| page `background` (`type`, `color`, `foreground_color`, `spacing`) | object | `blank`, `ruled`, `grid`, `dotted` and colors | written by the new-note builder: light paper | document | v1 | Paper of a page. The spec has no value "auto" (see section 6). |
| page `width`, `height` | int | 1 to 2147483647 coord units (1/100 mm) | from `new_notes.format` and `new_notes.orientation` | document | v1 | Page format. Orientation is not a field: it follows from width and height (Section 6). |
| page background scope | UI choice | this page, all pages, new pages | this page | document | v1 | The page settings sheet changes one page, all existing pages (new pages follow), or only pages added later. The default for new pages lasts while the note is open; it is not stored in the file (SPEC-FINDINGS F48). |
| page order and content | data | | | document | v1 | Content of the note, not a setting. |

## 4. Where each setting is persisted

| place | content |
|---|---|
| `settings.json` in the app support directory | All app settings of section 2, except the app password and the tool state. Written atomically (temporary file, flush, rename). |
| secure storage (credential store) | The Nextcloud app password only. Never in `settings.json`. |
| `tools.json` in the app support directory | Last tool, colors, widths, eraser mode and the finger switch (see section 5). |
| app cache | Per-note view state (zoom and scroll position), and the local copy of server notes in nextcloud mode. |
| the `.onf` file | Document settings of section 3 only. |

`paper_colors` is a display choice of this app for one note (the file always
stores its own colors), so it is in `settings.json`, keyed by the note path.

## 5. Not settings

These deliberately live elsewhere.

- **Tool bar state** (current tool, color, width, eraser mode, finger switch while editing):
  app state in `tools.json`, restored only if `editor.remember_tool` is on. It
  is not a document setting.
- **Per-note view state** (zoom, scroll position): cached in app storage, never
  written into the `.onf` file.
- **Storage location**: derived from the file path of the note and the storage
  mode, not a separate setting.
- **No telemetry**: the app collects no analytics, crash reports or usage data,
  and there is no setting for it.

## 6. Open questions

1. **Paper value "auto" in ONF.** Spec 0.5.0 has no such value. A page
   background is a `type` plus a required `color` (Section 6.3). "Follows the
   theme" is therefore handled by the app: a note is written with light paper,
   and the app decides at display time whether to show it light or dark
   (`paper_colors`, `new_notes.paper`). If a file-level "auto" is wanted, it needs a
   spec change.
2. **Pen smoothing.** The setting exists, but the editor has no smoothing yet. The eraser mode (whole stroke or part of a stroke) is chosen in the toolbar while the eraser is selected and is not a setting. The partial eraser follows spec Section 7.6.1 and needs no file change.
3. **Stylus button actions, eraser-end detection and pressure curve.** The value
   set of `input.stylus_button` is provisional. Whether pressure needs a curve
   instead of on/off is undecided.
4. **PNG and `.onf` export.** `export.format` allows them and the settings screen offers them, but only PDF export exists, so nothing reads the value yet. `export.include_paper` is applied to the PDF export (off: no paper color and no pattern; pages of an imported PDF are unchanged).
5. **Per-note view state.** Zoom and scroll position per note are meant to be cached in app storage (never in the `.onf` file). That cache is not implemented in this task; nothing is stored yet.
6. **Zoom limits.** The reference of `gestures.zoom_min` (fit width) and
   `gestures.zoom_max` (natural size) is taken from the current viewport; the
   ranges are a first guess.
7. **Repository link.** About shows the placeholder URL
   `https://example.invalid/inkflux/source` until the real address is decided.
8. **Default pattern of new notes.** The new-note dialog used to start with dotted paper. With the default `followsTheme` it now starts with blank paper that follows the theme. Choose `dotted` to get the old start.
9. **Finger switch.** `input.only_pen_draws` decides at every open; the toolbar switch is no longer remembered between notes (its value in `tools.json` is ignored). Say if the switch should win instead.
10. **Storage mode in the settings file.** With `storage_mode: nextcloud` the
   app still opens the local folder, because the mode switch is a stub.


## 7. Stubs

**Done:** when `AppRoot` gets a `supportPath` (the real app does), the stubs
below are replaced by the implementations of `docs/sync.md`, section 5. The
stubs remain the default for tests and for an `AppRoot` without `supportPath`.
The text below describes the interfaces. Everything below was yours to write. Each stub throws `UnimplementedError`; the
settings screen catches it and shows "This is not available yet." The services
are bundled in `StorageServices` (`app/lib/settings/sync_interfaces.dart`) and
passed to `SettingsScreen` through `AppRoot.services`; pass your own
implementations there. Every stub carries a `// TODO(user)` comment.

| area | interface | stub class and method | file |
|---|---|---|---|
| credentials | `CredentialStore` | `StubCredentialStore.readAppPassword`, `.writeAppPassword`, `.deleteAppPassword` | `app/lib/settings/credential_store.dart` |
| connection test | `ConnectionTester` | `StubConnectionTester.test` | `app/lib/settings/sync_interfaces.dart` |
| sync conflicts | `ConflictResolver` | `StubConflictResolver.resolve` | `app/lib/settings/sync_interfaces.dart` |
| storage mode switch | `StorageModeSwitcher` | `StubStorageModeSwitcher.switchTo` | `app/lib/settings/sync_interfaces.dart` |
| cache handling | `CacheManager` | `StubCacheManager.clear` | `app/lib/settings/sync_interfaces.dart` |

What the UI does around the stubs (and nothing more):

- **Mode switch**: tapping the other storage card opens a confirmation dialog
  (`confirmStorageSwitch` in `app/lib/ui/nextcloud_settings.dart`). Only after
  the confirmation it calls `StorageModeSwitcher.switchTo`. The UI never writes
  `storage_mode` itself, so the saved mode changes only when your
  implementation does it.
- **App password**: the field in `NextcloudFields` hands the text to
  `CredentialStore.writeAppPassword` and clears the field if that call
  succeeds. The password is not kept in the settings or in widget state after
  that. `flutter_secure_storage` is a dependency for your implementation; the
  stub does not use it.
- **Test connection**: reads the password with `CredentialStore.readAppPassword`
  and calls `ConnectionTester.test`; the four `ConnectionResult` values map to
  messages.
- **Clear cache**: the button is visible only in nextcloud mode and calls
  `CacheManager.clear`.
- **Conflict behavior**: `sync.conflict` is only saved. `ConflictResolver` is
  not called anywhere yet; calling it belongs to your sync code.
