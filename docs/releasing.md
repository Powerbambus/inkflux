# Releasing

## Android signing key

Release APKs are signed with a key that stays outside the repository. Losing
it means users can no longer update, so keep a backup (for example in a
password manager).

Create the key once:

    keytool -genkey -v -keystore ~/keys/inkflux-release.jks -keyalg RSA \
      -keysize 4096 -validity 10000 -alias inkflux

For a local release build create `app/android/key.properties` (ignored by
git, like `*.jks` and `*.keystore`):

    storeFile=/absolute/path/to/inkflux-release.jks
    storePassword=...
    keyAlias=inkflux
    keyPassword=...

Without `key.properties` a release build is signed with the debug key and
Gradle prints a warning. Such an APK must never be published.

Check the signature of a built APK:

    apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk

The certificate fingerprint (SHA-256) of the release key is:

    5b0ebab8fd035c9dcdc76b2245f89cd8075c045c09d39c68a524f8bba6bb23cc

## F-Droid: PDFium from source

F-Droid does not accept prebuilt binaries downloaded during the build.
`pdfrx` downloads PDFium from github.com/bblanchon/pdfium-binaries, so the
F-Droid build must build it instead. `tool/pdfium/build_pdfium.sh` does that
(run from the repository root, once per CPU: arm, arm64, x64). It is taken from
the Saber app (MIT, see `tool/pdfium/LICENSE-pdfium-binaries.txt`).

Do not run it in a normal working tree: it overwrites the PDFium files in
`.dart_tool/hooks_runner/` that your local builds use. Run it in a fresh clone
or a Debian container.

It has not been run yet. Before submitting to F-Droid, build once in a clean
Debian container and check that the APK contains no downloaded PDFium.

On every `pdfrx` update check that `pdfium_dart` still skips its download
when the library file exists, and that the Chromium release in the script
matches the one in `pdfium_dart/hook/build.dart`.

## Licenses of the shipped libraries

The APK and the Linux bundle contain PDFium and the libraries built into it.
Their license texts are in `app/assets/licenses/pdfium.txt`. The app shows them
on its licenses page, and the Linux package carries them as
`PDFIUM_LICENSES.txt` together with `LICENSE` and `THIRD_PARTY_LICENSES.md`.

When `pdfrx` moves to another PDFium release, download the pdfium-binaries
archives of that release (one per platform that InkFlux ships) and build the
file again:

    python3 tool/pdfium/make_licenses.py app/assets/licenses/pdfium.txt \
      pdfium-android-arm64.tgz pdfium-linux-x64.tgz

The script only reads the archives. Add the archive of a new platform (for
example Windows) to the call when InkFlux ships for it. Then update the list of
libraries in `THIRD_PARTY_LICENSES.md`.

F-Droid signs its own builds, so the F-Droid and the GitHub APK have
different signatures. Users cannot update from one to the other without
uninstalling first. Say so in the README.

## Linux icons

The PNG icons of the Linux package (`app/linux/packaging/icons/`) and the
scalable `dev.heinestudios.inkflux.svg` next to them are made from
`app/assets/icon/icon-rounded.svg` by `tool/make_linux_icons.sh` (needs
`rsvg-convert`). Run it after you change that file and commit the result. On
Wayland the taskbar takes the icon from the `.desktop` file and the icon theme,
not from the window, so a package that is only unpacked shows a generic icon
until the entry and the icons are installed.
