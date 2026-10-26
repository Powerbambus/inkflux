# Sync (Nextcloud)

Status: the sync engine (`packages/inkflux_sync`), the WebDAV backend
(`packages/inkflux_webdav`) and the app wiring (section 5) are done. The backend
passes the shared storage contract against a fake Nextcloud server, **but has
not been run against a real Nextcloud yet** (section 7). Login Flow v2 is not
written: the app password is pasted into the settings.

## 1. Layers

| layer | package | knows about |
|---|---|---|
| editor, library | `app` | the cache folder only (a `LocalFolderStorage`) |
| sync engine | `inkflux_sync` | two `NoteStorage`s and an index; nothing about WebDAV |
| server backend | `inkflux_webdav` (`WebDavStorage`) | HTTP, ETags, Nextcloud URLs |

The app never waits for the network: it reads and writes the cache, and the
engine reconciles the cache with the server in the background.

## 2. Three scopes, one engine

What is kept on the device is chosen with `nextcloud.scope`. All three use the
same engine and the same WebDAV backend; only the root on the server and the
folders of a run differ.

| scope | server root | folders of a run | cache |
|---|---|---|---|
| `root` (whole Nextcloud) | the user's files | the root | mirrors everything |
| `appFolder` (InkFlux folder, default) | `nextcloud.base_folder` (blank: `InkFlux`) | the root | mirrors that folder |
| `selected` (specific folders) | the user's files | each folder of `nextcloud.folders` | the chosen folders at their server paths (`Work/Notes` stays `Work/Notes`) |

Files other than folders, `.onf` and `.pdf` are ignored on both sides.

Notes on `selected`:

- The folders are picked in a dialog that lists the server (`RemoteFolders`).
  A picked folder covers everything inside it; the list is cleaned (no
  duplicates, none inside another) before it is used.
- A chosen folder that was synced before and has vanished on the server stops
  the run with `NotFound`; the cache is kept. The engine remembers every folder
  it was asked to sync, not only the ones below the root.
- Each scope, and each choice of folders, has its own cache folder (the account
  id includes them). Changing them in Nextcloud mode needs **Apply and sync**,
  which runs the switch again. The old cache stays on disk.
- Settings files from before the scope existed: an empty `base_folder` becomes
  `root`, anything else `appFolder`.

`sync(folder: ..., recursive: false)` syncs a single folder, for the lazy
listing of a large server.

## 2b. Speed: what a run does and does not look at

Looking at a big server is the slow part, so a run avoids it (details in the
class comment of `SyncEngine`):

- **Unchanged subtrees are skipped.** Nextcloud changes the ETag of every
  folder above a changed file (`StorageCapabilities.folderTokensCoverSubtree`).
  After a subtree was synced without any problem and without any change on the
  server, its folder token is recorded. At the next run a folder with the same
  token is not listed on the server at all; the local side (cheap) is still
  compared, so local edits, new files and deletions are found and sent. A run
  with nothing new costs one `PROPFIND` of the root.
- **Safety of the skip.** Only the token seen *before* the listing is recorded,
  so a change made meanwhile shows up at the next run. A subtree that this run
  changed on the server (uploads, deletions) or in which something failed is
  not recorded and is checked once more. The check also covers a download that
  failed: the file is retried although the server did not change.
- **A full check** (no skipping) runs at the first sync of a cache, once a day,
  and on a long press of the sync button, as a net for servers whose folder
  tokens do not follow their content (some external storages).
- **Many files at once**: up to 4 requests to the server and 8 local calls run
  together (`LimitedStorage`).
- **Progress survives a kill**: the index is saved every few seconds during a
  run, not only at its end, so an app that Android stops in the background
  continues where it was. Folder tokens are recorded only when their subtree
  is complete.
- **The first sync does not block**: switching to Nextcloud opens the library
  at once and the sync runs in the background (the sync icon shows how many
  changes were made). The library refreshes when a run ends.
- **Triggers are throttled**: coming back to the app within 30 seconds of the
  last sync does nothing; going to the background always sends, and one more
  run follows a run that was already going. A failure of any kind ends as
  "failed" or "offline", never as an endless "syncing".

What the app cannot do: Android may stop the app in the background, and a timer
does not run then. Syncing while the app is closed needs a background job
(WorkManager), which is not implemented; it would need a new dependency.

## 2d. How fast changes travel

Two different things make syncing feel slow: how long a run takes (section 2b)
and how long it takes until a run happens at all. The second is handled by
these triggers (automatic mode only):

- **After a save**: every change the user makes in the library (a save, a new
  or moved or deleted file or folder) schedules a run 8 seconds after the last
  change, and at the latest 60 seconds after the first, so continuous drawing
  does not send the note at every autosave. A change that arrives while a run is
  going makes one more run after it.
- **Quick check**: while the app is in front, every 45 seconds one small request
  asks the server for the token of each synced folder. If it differs from the
  token the last run saw, a run starts. Otherwise nothing else is done. In the
  background the check is off (battery). The token of a run is the one it saw
  *at its start*, so a run that uploaded something is followed by exactly one
  more run, and then the tokens are equal again.
- **Opening a note** first asks the server for the token of that one file and
  downloads it if it is newer and the local copy is still the synced one. It
  waits at most 4 seconds and is silent when offline, so a note opens as it is
  without a connection. Conflicts are left to the normal sync.
- The 15-minute timer, the return to the app and the button remain.

**Why the app must not lag.** All sync work runs in the app's own thread, so a
run must cost almost nothing when little has changed:

- The cache is not scanned unless needed. The library tells the sync which
  paths the user changed (`CloudCacheStorage.onChanged`). A run passes them to
  the engine (`localChanges`); in a folder that is unchanged on the server only
  the folders on the way to a changed path are listed. After a start, a failed
  run or a run with problems the list is unknown and everything is looked at
  once; so it is at the daily full check and on a long press of the button.
  The promise behind it: everything the user changes goes through the library
  storage. Anything else (a file placed in the cache folder by hand) is found
  at the next full check.
- The index is written only when it changed (`SyncIndex.revision`; records that
  are set to the same value do not count), and at most every 10 seconds during
  a run. A run with nothing new writes nothing.
- The library is refreshed after a run only if the run brought something.
- Folder lookups in the index are O(1) (`childrenOf`); nothing goes through all
  records for each listing of the library.
- Still on the app's thread: reading the XML of a big listing and encoding the
  index. If the app still stutters during a large first sync, the next step is
  to run the engine in a separate isolate.

**The changes are kept across restarts.** The list of what the user changed is
saved in a small file (`<index>.local`, `LocalChangeJournal`) at every change.
At the start of a run the file says "unknown" and is only set to "known" again
when the run ends cleanly; so a run that is cut off (a kill, a crash) or fails
makes the next start look at the whole cache once. Without this every start of
the app scanned the whole cache: a profile of a cache of about 7,500 paths
showed 112 seconds for that scan, with 8 requests to the server and no change.
With it, a start after a clean session asks the server a handful of questions
and looks at no local folder.

**What a run costs** is measured: every run reports its duration, the number of
server requests by kind (`stat`, `list`, `read`, `write`, ...), local calls and
bytes (`SyncReport.stats`). The sync button shows the last one in its tooltip
("Last sync: 0.4 s, 1 server requests") and the debug log prints it. A run with
nothing new should be one request.

## 2e. The sync runs in a background isolate

A big sync keeps a thread busy for a long time (reading the XML of the server
listings, comparing thousands of files, encoding the index). On the thread of
the app that stopped the screen from updating: the profile log of a first sync
showed frames of 40–290 ms while drawing took 1 ms. So everything the sync does
runs in its own isolate:

- `SyncHost` (`inkflux_sync`) holds the engine, the index and the on-demand
  downloads. It takes commands and sends events, both as plain data, so that it
  can sit behind a port. `syncWorkerEntry` (`inkflux_webdav/lib/worker.dart`)
  builds it with the real folder and the WebDAV storage inside the isolate.
- `SyncClient` is the app's side. `sync`, `currentTokens`, `fetch`, `evict`,
  `deleteCloudOnly` and `refreshIfNewer` are commands. Failures keep their
  type: a `StorageException` is sent as `toWire()` and rebuilt, anything else
  becomes a `SyncHostError`.
- **The library never waits for the isolate** to list a folder. The client keeps
  a small copy of what the library needs (which PDF files are on the server
  only, which are downloaded); the host sends changes of it as `mirror`
  events, always before the answer of the command that caused them.
- The password and the other settings are passed in the config (the keystore is a
  plugin and only works in the main isolate). A changed conflict setting is
  passed with every run.
- The isolate lives as long as the library is open and ends with it
  (`NextcloudService.stopSyncClient`). If it dies, running commands fail with a
  `SyncHostError` and the status shows "failed".
- The main isolate still does: the keystore, the small checks of the connection
  and the folder picker, and everything the library shows.

## 2c. PDF files are downloaded when they are opened

Notes are always downloaded (they are small, and they are what the app is
for). PDF files are not: the sync only records that they exist on the server
(name, size, time, token). Such a file is a *placeholder* in the sync index
(`SyncRecord.isPlaceholder`: a record without a local token).

- **In the library** (`CloudCacheStorage`, wrapped around the cache folder in
  Nextcloud mode) a placeholder is a normal PDF entry with
  `EntryAvailability.cloudOnly`; a PDF with a downloaded copy says
  `cachedCopy`. The card shows a cloud or a check mark. Notes show nothing.
- **Opening** a cloud-only PDF reads it through the storage, which downloads it
  first (a small dialog says so; offline it fails with the usual offline
  message and nothing changes). The copy then stays: it opens offline and the
  sync keeps it up to date.
- **Menu**: "Download for offline use" (cloud-only) and "Remove download"
  (downloaded). Removing deletes only the local copy; the file stays on the
  server. It refuses if the copy was changed here and is not on the server yet.
- **Deleting** a cloud-only PDF deletes it on the server (needs a connection);
  so does deleting a folder that contains some. Moving one, or a folder with
  some, downloads them first.
- **Safety**: a missing local file is only a deletion if the index has a local
  token for it. A placeholder, and a download that was removed on purpose, are
  never taken for a deletion. The path that is being fetched or removed is
  marked busy in the index, and the sync leaves it alone. A copy that is here
  but was not recorded (an interrupted download) is accepted by its size and
  not uploaded again.
- The sync runs and the code that downloads share one in-memory index
  (`CachedIndexStore`), so they cannot overwrite each other's records.
- Not done: a setting to turn this off, a size limit, "download this folder",
  and PDFs in the cache that were downloaded by an older version are simply
  treated as downloaded.

## 3. How a run decides (three-way)

The index holds, per path, the version tokens of both sides at the end of the
last sync. A side "changed" if its token differs from the record.

| cache | server | result |
|---|---|---|
| new | none | upload (create) |
| none | new | download |
| new | new | equal content: nothing; otherwise conflict |
| changed | unchanged | upload, only if the server token is still the recorded one |
| unchanged | changed | download, only if the cache token is still the one that was read |
| changed | changed | equal content: nothing; otherwise conflict |
| deleted | unchanged | delete on the server |
| unchanged | deleted | delete in the cache |
| deleted | changed | **change wins**: download |
| changed | deleted | **change wins**: upload |

A folder deleted on one side is deleted on the other after its content was
synced; if something is left (a changed file, an ignored file) it is restored.

**Conflicts.** `keepBoth` (default): the server version takes the original
name, the local version is saved as `Name (conflict 2026-10-26 12-30).onf` and
uploaded. `newerWins`: the later modification time wins; equal times fall back
to `keepBoth`. It is the only policy that discards a version, and only because
the user chose it.

**Safety properties** (all covered by tests):

- Every write carries the token that was read; a note that is edited while a
  run is in progress is not overwritten, the path is reported as a problem and
  retried at the next run.
- A failing path does not stop the others. `Offline` and `Unavailable` stop the
  run; the index is saved with what was done.
- Losing or corrupting the index never loses a note: with no records, files on
  both sides are compared by content and differing ones become conflict
  copies.
- Runs are serialized.

## 4. The index

`SyncIndex` is a JSON file (`FileSyncIndexStore`, written atomically) that must
live outside the cache folder, for example next to `settings.json`. Clear
cache = delete the cache folder and the index together.

## 5. App wiring

| piece | file |
|---|---|
| keystore for the app password | `app/lib/nextcloud/secure_credential_store.dart` |
| connection test, mode switch, clear cache, one sync run | `app/lib/nextcloud/nextcloud_service.dart` |
| schedule and state of the sync of the open library | `app/lib/nextcloud/sync_controller.dart` |
| sync icon in the library | `app/lib/ui/sync_button.dart` |

How it behaves:

- In Nextcloud mode the library shows the **cache folder**
  (`<app support>/nextcloud/<account id>`), an ordinary `LocalFolderStorage`.
  The account id is a hash of server, user and folder on the server, so another
  account never mixes with a cache. The sync index is `<account id>.index.json`
  next to it.
- **The scope** is chosen with three radio rows in the Nextcloud card, in the
  settings and on the first-run screen (section 2).
- **Switching to Nextcloud** checks the connection (`status.php`, then the
  user's files with the password), creates the folder on the server, runs a
  first sync, and only then changes the mode and reopens the library. Any
  failure leaves the mode as it was and shows a message.
- **Switching to the device** sends the last changes (best effort) and keeps the
  cache. The local notes folder is never touched by Nextcloud mode.
- **Clear cache** syncs first and refuses to delete anything if that does not
  finish cleanly, because the cache can hold the only copy of recent edits.
- **When it syncs** (automatic mode): at the start, every
  `sync.interval_minutes`, when the app goes to the background and when it
  returns (section 2b). In manual mode only the sync button syncs. Changes that the sync
  writes into the cache show up in the library through the folder watcher.
- **Conflict setting** `sync.conflict` is passed to the engine as its policy.
- Changing server, user, scope or folders while in Nextcloud mode points the
  next sync at another cache than the one on screen. **Apply and sync** (shown
  in Nextcloud mode) runs the switch again and opens the new cache.
- The Android release build has the INTERNET permission and allows https only;
  the debug build also allows plain http, for a test server on the local
  network.

## 6. The WebDAV backend

`WebDavStorage.nextcloud(server:, username:, appPassword:, baseFolder:)` builds
the root URL `<server>/remote.php/dav/files/<user>/<baseFolder>`. `ensureRoot()`
creates the base folder (app folder mode) with `MKCOL`. Only `dart:io` and the
`xml` package are used.

| interface call | request |
|---|---|
| `list`, `stat` | `PROPFIND` depth 1 and 0 (type, size, time, ETag) |
| `read` | `GET`; the token is the `OC-ETag` header |
| `write` | one `PUT`; `If-Match: "<token>"` to replace, `If-None-Match: *` to create. A 412 becomes `StorageConflict` (with the current token) or `AlreadyExists` |
| `createFolder` | `MKCOL` |
| `move` | `MOVE` with `Overwrite: F`, so nothing is replaced |
| `deleteFile`, `deleteFolder` | `DELETE` after a check of what is at the path |

Failure mapping: no connection, timeout or TLS error is `Offline`; 401 and 403
are `PermissionDenied`; 507 and 413 are `NoSpace`; 5xx, 429, 423 and redirects
are `Unavailable`. A 409 (parent missing) is `NotFound`, or `InvalidPath` if the
nearest existing ancestor is a file.

Worth knowing:

- Nextcloud's web server appends `-gzip` to the ETag of a compressed answer.
  Tokens are normalized (no quotes, no `W/`, no `-gzip`), otherwise a token
  from a `GET` would never match the one from a `PROPFIND`.
- `read`, `deleteFile` and `deleteFolder` must tell a file from a folder
  (`InvalidPath`). `deleteFile` and `deleteFolder` look first (one extra
  request, not atomic); `read` needs no extra request.
- `watch` is unsupported: the server cannot push. The sync engine asks.
- The test server (`test/support/fake_webdav_server.dart`) models SabreDAV from
  its documented behavior. Status codes for edge cases (a `GET` on a folder, a
  `PUT` onto a folder, a `MKCOL` below a file) are the least certain part; the
  client accepts the plausible alternatives (405 and 501, 404 and 409).

## 7. Not done yet

1. **Run the contract suite against a real Nextcloud** (a throwaway container
   and test user), and fix the fake server where it differs. This is the most
   important next step.
2. **Login flow v2**, so the user does not paste an app password.
3. **Library title** at the root still says "On this device" in Nextcloud mode.
4. **Moves**: a rename is now seen as a deletion plus a new file (correct, but
   it uploads the file again). Detecting moves by content would avoid that.
5. **Folder tokens**: the engine lists every folder on both sides. Nextcloud
   folder ETags change when anything below changes; using them to skip
   unchanged subtrees needs a capability the interface does not have yet.
6. **Large files**: no chunked upload for very large PDFs; one `PUT` per file.
