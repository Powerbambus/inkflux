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
  returns. In manual mode only the sync button syncs. Changes that the sync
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
