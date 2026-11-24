# Third-party licenses

Dependencies added by hand and the licenses of their packages. Versions are the
ones in `pubspec.lock`.

| Package | Used by | License | Why |
|---|---|---|---|
| [archive](https://pub.dev/packages/archive) 4.5.2 | `onf_format` | MIT | ZIP container (approved in the milestone 1 task) |
| [lints](https://pub.dev/packages/lints) 6.x | all packages (dev) | BSD-3-Clause | analysis rules |
| [test](https://pub.dev/packages/test) 1.31.1 | `onf_format`, `inkflux_core` (dev), `inkflux_storage` | BSD-3-Clause | unit tests; in `inkflux_storage` also the shared contract suite (`lib/testing.dart`) |
| [flutter_lints](https://pub.dev/packages/flutter_lints) 6.x | `app` (dev) | BSD-3-Clause | analysis rules |
| [intl](https://pub.dev/packages/intl) 0.20.x | `app` | BSD-3-Clause | required by `flutter gen-l10n` |
| [file_selector](https://pub.dev/packages/file_selector) 1.1.0 | `app` | BSD-3-Clause | system file dialog; its platform packages (`file_selector_android`, `_linux`, `_ios`, `_macos`, `_windows`, `_web`, `_platform_interface`) and `cross_file` have the same license (approved in the milestone 2 follow-up) |
| [path_provider](https://pub.dev/packages/path_provider) 2.1.6 | `app` | BSD-3-Clause | the app support and documents directories (settings file, default notes folder on Android); its platform packages (`path_provider_android`, `_linux`, `_foundation`, `_windows`, `_platform_interface`) and their helpers (`xdg_directories`, `jni`, `objective_c`, `platform` and others from the Dart and Flutter teams) have the same kind of license; the standard library has no way to ask the platform for these directories (milestone 4) |
| [pdfrx](https://pub.dev/packages/pdfrx) 2.10.1 | `app` | MIT | draws PDF pages and reads their number and size for the PDF import (approved for the PDF import). It brings `pdfrx_engine`, `pdfium_flutter` and `pdfium_dart` (MIT) and PDFium itself (Apache-2.0 and BSD-3-Clause, built binaries from pdfium-binaries), which is downloaded at build time. Its other new dependencies (`image`, `url_launcher`, `rxdart`, `synchronized`, `native_toolchain_c` and others) have MIT, BSD-3-Clause or Apache-2.0 licenses. Building needs a C toolchain, and on Windows Developer Mode |
| [pdf](https://pub.dev/packages/pdf) 3.13.1 | `app` | Apache-2.0 | writes the PDF file of the PDF export: pages, vector paths, blend modes and embedded images (approved for the PDF export). Apache-2.0 is compatible with AGPL-3.0-or-later (version 3 of the GPL family). It brings `barcode` 2.2.9 (Apache-2.0), `bidi` 2.0.13 (MIT), `path_parsing` 1.1.0 (MIT), `xml` 7.1.0 and `petitparser` 7.1.0 (MIT) and `qr` 3.0.2 (BSD-3-Clause); `image`, `archive`, `crypto`, `meta` and `vector_math` were already in the lock file. The packages ship no NOTICE file |
| [xml](https://pub.dev/packages/xml) 7.1.0 | `inkflux_webdav` | MIT | reads the XML answers (207 Multi-Status) of the Nextcloud WebDAV server (approved for the Nextcloud backend). Already in the lock file through `pdf`; it brings `petitparser` (MIT) |
| [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage) 11.2.0 | `app` | BSD-3-Clause | keystore for the Nextcloud app password (approved for the settings task). Only the `CredentialStore` interface and a stub use it so far; the implementation is written by the maintainer. Its platform packages (`flutter_secure_storage_darwin`, `_linux`, `_web`, `_windows`, `_platform_interface`) have the same license. Linux builds need libsecret (`libsecret-1-dev` or `libsecret-devel`) |
| flutter, flutter_localizations, flutter_test | `app` | BSD-3-Clause | Flutter SDK |
| [pdfium-binaries build script](https://github.com/bblanchon/pdfium-binaries) (via [Saber](https://github.com/saber-notes/saber), `tool/pdfium/build_pdfium.sh`) | F-Droid build only | MIT | builds PDFium from source for the F-Droid release instead of downloading prebuilt binaries; derived from pdfium-binaries (Copyright Benoit Blanchon, Adil Hanney); license text in `tool/pdfium/LICENSE-pdfium-binaries.txt` |

Transitive dependencies are not listed here; see `pubspec.lock`.

CI uses the GitHub Actions `actions/checkout` (MIT) and
`subosito/flutter-action` (MIT).
