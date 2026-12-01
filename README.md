# InkFlux

InkFlux is a handwritten-notes app for students and professionals who want to
own their data. It is made by Heine Studios and is an independent
implementation of the
[Open Note Format](https://github.com/Powerbambus/open-notes-format) (ONF,
spec version 0.5.0).

Your notes are plain `.onf` files in a folder you choose. There is no account
and no telemetry.

## Features

- Pens: fountain pen, pencil and highlighter, plus an eraser (whole stroke or
  part of a stroke), a selection tool, text boxes and a laser pointer
- Pressure-sensitive input with stylus support; automatic detection of drawn
  shapes
- Paper: blank, dots, grid and ruled, with layers and images
- Import a PDF and write on it; export a note as PDF
- Several notes open at once in tabs, with page thumbnails and a page overview
- Optional Nextcloud sync
- Light and dark mode, in English and German

## Platforms

Android and Linux. Windows is planned.

## Install on Android

Download `inkflux-vX.Y.Z-android.apk` from the
[releases page](https://github.com/Powerbambus/inkflux/releases) and open it on
your device. The first time, Android asks you to allow installing apps from
your browser or file manager.

The APK is signed with the InkFlux release key. You can check it with
`apksigner verify --print-certs inkflux-vX.Y.Z-android.apk`; the SHA-256
fingerprint of the certificate is
`5b0ebab8fd035c9dcdc76b2245f89cd8075c045c09d39c68a524f8bba6bb23cc`.

To update, install the newer APK over the old one. Your notes are not touched.

Your notes live in the app's private folder. Uninstalling InkFlux deletes them,
so turn on Nextcloud sync or export your notes first. This matters if you ever
switch between this APK and a build from another source (for example F-Droid,
once InkFlux is available there): the builds are signed with different keys, so
Android does not allow updating from one to the other without uninstalling.

## Install on Linux

Download `inkflux-vX.Y.Z-linux-x64.tar.gz` from the
[releases page](https://github.com/Powerbambus/inkflux/releases), then:

```bash
tar xzf inkflux-vX.Y.Z-linux-x64.tar.gz
cd inkflux
./install.sh
```

This installs InkFlux for your user under `~/.local` (no root rights needed)
and adds it to your application menu. It needs GTK 3 and libsecret at run time
(Debian and Ubuntu: `libgtk-3-0 libsecret-1-0`; Fedora: `gtk3 libsecret`).

To update, unpack the new archive and run `./install.sh` again. Your notes and
settings are not touched. Restart InkFlux afterwards if it was running.

To remove InkFlux, run `./install.sh --uninstall` from the unpacked folder.
Your notes and settings stay where they are. Set `PREFIX=/usr/local` (with
`sudo`) for both commands if you want a system-wide installation.

## Privacy

InkFlux collects nothing and sends nothing anywhere except to the Nextcloud
server that you set up yourself. The Nextcloud app password is kept in the
system keystore, never in a settings file or a note.
See [PRIVACY.md](PRIVACY.md) for details.

## Build

You need the Flutter version pinned in
[`.github/workflows/ci.yml`](.github/workflows/ci.yml) (currently 3.47.8).

```bash
flutter pub get
cd app
flutter run
```

On Linux you also need a C toolchain and the development packages for GTK 3
and libsecret (Fedora: `gtk3-devel libsecret-devel`; Debian and Ubuntu:
`libgtk-3-dev libsecret-1-dev`). The PDF library builds native code.

## Test

```bash
dart analyze packages
(cd packages/onf_format && dart test)
(cd packages/inkflux_core && dart test)
(cd packages/inkflux_storage && dart test)
(cd packages/inkflux_sync && dart test)
(cd packages/inkflux_webdav && dart test)
(cd app && flutter analyze && flutter test)
```

## Repository layout

| Folder | Content |
|---|---|
| `packages/onf_format` | The file format: container, manifest, JSON, strokes (pure Dart) |
| `packages/inkflux_core` | Document model and undo/redo |
| `packages/inkflux_storage` | Storage layer (local folder, Nextcloud) |
| `packages/inkflux_sync` | Sync engine |
| `packages/inkflux_webdav` | WebDAV client for Nextcloud |
| `app` | The Flutter app |
| `docs` | Design notes, roadmap, `SPEC-FINDINGS.md` (places where the spec was unclear), and `specs/`, a local copy of the format spec so this repository can be worked on without the spec repository |

## Contributing

Bug reports, translations and pull requests are welcome. Read
[CONTRIBUTING.md](CONTRIBUTING.md) first; code contributions need a signed
[Contributor License Agreement](CLA.md).

## License

AGPL-3.0-or-later, see [LICENSE](LICENSE). Third-party packages and their
licenses are listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md). The
licenses of the libraries inside the app, including PDFium, are shown on the
licenses page of the app and are part of the release packages.

The name InkFlux and the logo are not covered by the AGPL, see
[TRADEMARKS.md](TRADEMARKS.md). Nextcloud is a trademark of Nextcloud GmbH.
InkFlux is an independent project and is not affiliated with Nextcloud.
