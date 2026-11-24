# Contributing to InkFlux

Thank you for wanting to help. This page says how to contribute and what the
project expects.

## Before you start

- **Bugs:** open an issue with the steps to reproduce, the device and the
  version of InkFlux.
- **Features and larger changes:** open an issue first and say what you want to
  do. This saves you work on something that does not fit. The
  [roadmap](docs/ROADMAP.md) shows what is planned.
- **Small fixes** (typos, documentation, a clear bug) can go straight to a pull
  request.
- **Translations:** the app is in English and German. New languages need the
  English file `app/lib/l10n/app_en.arb` as the template.
- **Problems in the file format itself** belong to the format repository,
  <https://github.com/Powerbambus/open-notes-format>, not here.

## Contributor License Agreement

You need to sign the [Contributor License Agreement](CLA.md) before we can
accept a contribution. You keep your copyright. The agreement lets the
maintainer publish your work with InkFlux, also where the AGPL alone does not
fit (for example in an app store), and promises that InkFlux stays free
software.

To sign, write this sentence as a comment on your first pull request:

> I have read the CLA Document and I hereby sign the CLA

The maintainer then records your signature, and the check "CLA" on your pull
request turns green. Until then the check is red; this is normal for a first
contribution and can take a little while. Every author of a commit in the pull
request needs a signature. You sign once; it stays valid until the agreement
changes in a way that needs a new signature.

You sign once. If your employer or school has rights in your work, get their
permission first (see section 5 of the agreement).

## Rules of the project

- **Implement the format only from the written specification.** InkFlux is an
  independent implementation of the Open Note Format, and part of its purpose
  is to find out whether the specification is precise enough. Please do not
  copy or translate code from other implementations, in particular the
  reference implementation. If the specification is unclear, do not guess
  silently: choose the most defensible reading, mark the place in the code with
  `// SPEC-AMBIGUITY`, and describe the problem in your pull request. We will
  report it to the format repository.
- **Every source file starts with the license header:**

  ```dart
  // SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
  // SPDX-License-Identifier: AGPL-3.0-or-later
  ```

  `tool/check_spdx.sh` checks this for Dart files.
- **Language:** code, comments, commit messages and documentation are in
  English. Texts that the user sees go through localization (ARB files, English
  template, German translation); do not write them into the code.
- **Dependencies:** ask in an issue before you add one. We prefer few,
  well-maintained packages with permissive licenses. Each new dependency is
  listed with its license in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
- **User data must never be left half-written.** Files are written atomically:
  temporary file, flush, rename.
- **The document model does not mirror the file structure.** Format code lives
  in `packages/onf_format`, the document model in `packages/inkflux_core`, and
  the app in `app/`. See the [README](README.md) for the layout.

## Before you send a pull request

Run these in the repository root and make sure that they pass:

```bash
dart format .
dart analyze packages
(cd app && flutter analyze)
(cd packages/onf_format && dart test)
(cd packages/inkflux_core && dart test)
(cd packages/inkflux_storage && dart test)
(cd packages/inkflux_sync && dart test)
(cd packages/inkflux_webdav && dart test)
(cd app && flutter test)
```

The CI runs the same checks. Add tests for what you change.

## Pull requests

- One topic per pull request. Small, reviewable commits are better than one
  large one.
- Commit messages are short and in English, for example `Added page
  templates` or `Fixed #12: ...`.
- Describe what changed and why, and mention the issue if there is one.
- Do not push generated files or secrets (keys, passwords, `key.properties`).

The maintainer reviews pull requests when there is time. It can take a while,
and not every change will be accepted. If your pull request does not fit, we
will say why.

## Security problems

Please do not open a public issue for a security problem. Use GitHub's private
vulnerability reporting for this repository, or write to
support@heine-studios.de.

## License

By contributing you agree that your work is published under the
[AGPL-3.0-or-later](LICENSE) and under the terms of the
[Contributor License Agreement](CLA.md).
