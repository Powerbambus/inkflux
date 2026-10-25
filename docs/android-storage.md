# Android storage: a folder chosen by the user

Status: **proposal, nothing of this is implemented.** In milestone 4 the Android
build stores notes in the app-private directory only, through
`LocalFolderStorage` (plain `dart:io`). This document describes what a
user-chosen, persistent folder would need and recommends a way. Implementation
waits for approval.

## 1. Why the private directory is not enough

The app-private directory (`getApplicationDocumentsDirectory()`) works without
any permission and with `dart:io`, but

- other apps cannot see the files (no Syncthing, no Nextcloud app, no file
  manager, no backup by the user),
- the files are deleted when the app is uninstalled or its data is cleared.

The design board "Settings, local storage" shows the goal: a folder such as
`Documents/Uni` that the user picks and that other tools may sync.

## 2. How the Storage Access Framework (SAF) works

Since Android 10 (scoped storage) an app cannot open arbitrary paths below
`/storage/emulated/0`. The supported way to reach a shared folder is SAF:

1. The app starts `ACTION_OPEN_DOCUMENT_TREE`. The user picks a folder in the
   system picker.
2. The result is a **tree URI** (for example
   `content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FUni`).
3. The grant lasts only until the app process or the device restarts, unless
   the app calls `ContentResolver.takePersistableUriPermission(uri,
   READ | WRITE)`. A persisted grant survives restarts. The system keeps a
   limited number of them per app (128 up to Android 10, 512 from Android 11);
   the app must release grants it no longer needs.
4. Everything below the tree is a **document** with a provider-chosen document
   id, not a path. The app talks to the provider through `DocumentsContract` and
   `ContentResolver`: query the children of a document, create a document
   (name and MIME type), rename, move (API 24+), delete, open an input or output
   stream (modes `r`, `w`, `wt`, `wa`).
5. The user can revoke the grant at any time, and a provider can vanish (an
   unmounted SD card, a signed-out cloud provider). The app must handle both as
   `Unavailable` or `PermissionDenied` and ask for the folder again.

## 3. What breaks with `dart:io`

| Needed by `LocalFolderStorage` | On a SAF tree |
|---|---|
| `File(path)`, `Directory(path).list()` | There is no path. A content URI cannot be opened by `dart:io`. Every operation needs a platform call. |
| Atomic write: temp file, flush, rename over the target | `renameDocument` fails or auto-renames (`name (1)`) if the target exists; there is no replace-by-rename. Opening the target with `wt` truncates it first, so a crash or a failed write loses the old content. **Atomic replace is not available.** |
| Version token from modification time and size | `COLUMN_LAST_MODIFIED` and `COLUMN_SIZE` exist, but some providers report 0 or a coarse time. Tokens are weaker than on a local file system. |
| `Directory.watch()` (inotify) | Not available. A `ContentObserver` on the children URI exists, but many providers never notify, and changes by other apps are often missed. Refresh on app start, on resume and by hand. |
| Path escapes (`..`, links) | Not possible in the same way; the tree URI is the boundary. Names must still be validated, because providers differ in what they accept. |
| Speed | Each call is an inter-process call. Listing a folder with thousands of entries and one `stat` per entry is slow; results need caching and background execution. |
| Name rules | A provider may refuse or change names (reserved characters, case-insensitive collisions, virtual files of cloud providers). `StoragePath` already rejects the worst; the rest must be mapped to typed exceptions. |

Also: a `StoragePath` (`a/b/Note.onf`) has to be mapped to a document id by
listing children segment by segment. A small cache per folder is required.

## 4. Options

### A. Own platform channel, own Kotlin code

A `SafFolderStorage implements NoteStorage` with a Kotlin plugin inside the app
(`ContentResolver`, `DocumentsContract`, `DocumentFile`). Pigeon (BSD-3-Clause,
Flutter team, dev tool) could generate the channel code.

- Full control over atomicity workarounds, caching, error mapping, threading.
- No new third-party runtime dependency.
- Most work (roughly 400 to 600 lines of Kotlin plus tests on devices) and our
  own maintenance of provider quirks.

### B. A SAF-backed `NoteStorage` on top of existing packages (recommended)

Checked on pub.dev on 2026-10-25 (versions and licenses of that day; API
details still have to be confirmed in a spike):

| Package | License | Version | Publisher | What it gives |
|---|---|---|---|---|
| [`saf_util`](https://pub.dev/packages/saf_util) | BSD-3-Clause | 3.1.1 | flutter-cavalry.com (verified) | list, stat, exists, child, mkdirp, rename, moveTo, copyTo, delete, check and release persisted permissions |
| [`saf_stream`](https://pub.dev/packages/saf_stream) | BSD-3-Clause | 4.0.3 | flutter-cavalry.com (verified) | read and write document bytes and streams, copy between SAF and local files; Android API 21+ |
| [`file_selector_android`](https://pub.dev/packages/file_selector_android) | BSD-3-Clause | 0.5.2+11 | flutter.dev | already in the project through `file_selector`; has a directory picker, but whether it persists the grant is to be confirmed |

Both `saf_*` packages are Android-only, which is what is needed. `saf_util`
lists persisted-permission helpers; whether it also offers the directory picker
with persisting (so that `file_selector_android` is not needed for that) has to
be checked.

Not recommended:

| Package | License | Why not |
|---|---|---|
| [`docman`](https://pub.dev/packages/docman) | MIT | 1.2.0, last published about 21 months ago; no rename (the page says it was removed because of SAF issues, "use copy and delete"), which we need for renaming notes. |
| [`shared_storage`](https://pub.dev/packages/shared_storage) | MIT | Discontinued on pub.dev (0.8.1, about two years old). |

### C. A private working copy that is synced with the SAF folder

Keep the app-private directory as the real storage and copy changes to and from
the SAF folder. It would make atomic writes and watching easy, but it doubles
the data, needs conflict handling between the copy and the folder, and is
essentially the Nextcloud cache design (milestone 7) without a server. Too much
for what the user asked ("normal files in a folder you pick").

### D. "All files access" (`MANAGE_EXTERNAL_STORAGE`)

With this permission `dart:io` works on real paths again, and `LocalFolderStorage`
would work unchanged (including watching). Google Play restricts the permission
to a short list of app categories and rejects apps that merely want to store
documents. It is acceptable only for a build outside Google Play (F-Droid,
direct download). Worth keeping in mind as a cheap option for such a build, not
as the main path.

### E. Stay with the private directory

What milestone 4 does. Sync to other devices would come with Nextcloud mode.

## 5. Recommendation

Implement **B**, behind the existing interface, in two steps, so that nothing
above `NoteStorage` changes:

1. **`SafFolderStorage`** in a new library of `inkflux_storage` (or a small
   Flutter package `inkflux_storage_android`, because `saf_util` needs Flutter;
   `inkflux_storage` itself must stay free of Flutter). It takes a tree URI,
   maps `StoragePath` to documents with a per-folder cache, and maps provider
   failures to the typed exceptions.
   - **Write without atomic replace**: write a temporary document
     (`.name.inkflux-tmp`) in the same folder and flush it. If the target
     exists: rename the target to `.name.inkflux-bak`, rename the temporary
     document to the target name, delete the backup. A crash between the steps
     leaves a complete temporary or backup document, which a recovery pass at
     start restores. The window in which the name is missing is real and is
     documented, not hidden. Expected token and create-only checks are done
     right before the first step, as in `LocalFolderStorage`.
   - **Tokens** from last-modified time and size, as locally. If a provider
     reports no modification time, the token falls back to size only and the
     capabilities say so.
   - **Watching**: `supportsWatch` is false for the first version. The library
     refreshes on app start, on resume, and on a manual pull-to-refresh. A
     `ContentObserver` can be added later where a provider supports it.
2. **Folder choice in the UI**: on Android "Change folder" starts the system
   tree picker, persists the grant, stores the tree URI in the app settings,
   and handles a lost grant by asking again.

Capabilities need one addition for this to be honest: a flag such as
`supportsAtomicReplace` (false for SAF). The contract suite then skips the
"readers never see a mix of two versions" test for such a backend instead of
failing, and the UI does not promise crash safety it cannot give.

Risks and how they are limited:

- The two packages come from one small publisher: pin the versions, keep them
  behind our interface, and keep option A as the fallback.
- Provider differences: a device test matrix with at least the internal
  "Documents" provider, an SD card, and the Nextcloud app's document provider;
  Google Drive's virtual files are refused with a clear message.
- Behaviour that only shows on devices: run the shared contract suite as an
  integration test on an emulator and on one real device before the backend is
  offered to users.

## 6. Questions for you

1. Is B acceptable, including the weaker write guarantee described above, or do
   you prefer to wait for a backend that is fully atomic (not possible on SAF)?
2. May `saf_util` and `saf_stream` (both BSD-3-Clause) be added when the
   implementation starts?
3. Should a build outside Google Play use option D (all files access) as a
   simpler alternative?

## 7. Export and "open with" on Android (milestone 5a)

The notes stay in the app-private directory. Single files move in and out
like this:

- **Import**: the system file dialog (`file_selector`, already a dependency)
  picks one file. Android offers no file type for `.onf`, so the dialog shows
  all files and the app checks the content (a readable ONF container) before
  anything is copied.
- **Open with**: an `ACTION_VIEW` intent filter on the `.onf` extension. The
  spec registers no media type (it only names the extension), so the filter
  matches `pathPattern` for `content:` and `file:` URIs, with the MIME types
  `*/*` and `application/octet-stream`. A file manager that hands out a
  `content:` URI without the file name in its path (some do) is not matched;
  that is a limit of intent filters. A small platform channel in
  `MainActivity.kt` copies the file into the cache and passes it to Dart,
  which imports it (with the name-collision question) and opens it.
- **Export**: none of the existing dependencies offers a "Save as" dialog on
  Android (`file_selector_android` has open and directory pickers only). As a
  temporary stand-in the same channel opens the **system share sheet** with
  the note as a file (a cache copy, deleted after a day, shared through a
  `FileProvider`). The user can pick "Save to Files", a cloud app, or send it
  elsewhere. The app cannot see what the user chose.

Smallest options for a real "Save as" dialog (none implemented, to be
decided):

| Option | License | Notes |
|---|---|---|
| Extend the existing channel with `ACTION_CREATE_DOCUMENT` | none (own Kotlin) | about 40 lines plus a result handler; no new dependency; we keep control; Android only, as the channel already is |
| [`flutter_file_dialog`](https://pub.dev/packages/flutter_file_dialog) 3.3.3 (kineapps.com) | BSD-3-Clause | "Save a file to a selected location"; the page shows a save from a file path; Android and iOS |
| [`file_saver`](https://pub.dev/packages/file_saver) 0.7.0 (hassanansari.dev) | BSD-3-Clause | all platforms; its Android "Save as" appears to use a document URI; its other modes write to fixed folders |
