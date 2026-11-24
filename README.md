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
