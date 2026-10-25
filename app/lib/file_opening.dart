// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import 'editor/editor_screen.dart';
import 'l10n/app_localizations.dart';
import 'viewer/viewer_screen.dart';

/// Reads the bytes of a file; replaced in tests.
typedef FileReader = Future<Uint8List> Function(String path);

Future<Uint8List> readFileFromDisk(String path) => File(path).readAsBytes();

/// Opens the ONF file at [path] in the viewer.
Future<void> openFile(
  BuildContext context,
  String path, {
  FileReader reader = readFileFromDisk,
}) => openBytes(context, () => reader(path));

/// Opens the file whose bytes [read] returns in the viewer; null means the
/// user cancelled.
///
/// A file-level error shows a message and opens nothing. A higher MAJOR
/// version asks for confirmation first (spec Section 10.3); declining opens
/// nothing.
///
/// With [storage], [path] and [token] (the version that [read] returned) the
/// note opens in the editor, as long as one of its pages can be edited;
/// otherwise, and without them, it opens in the read-only viewer. [replace]
/// puts the new screen in place of the current one.
Future<void> openBytes(
  BuildContext context,
  Future<Uint8List?> Function() read, {
  NoteStorage? storage,
  StoragePath? path,
  VersionToken? token,
  bool replace = false,
}) async {
  final navigator = Navigator.of(context);
  final l10n = AppLocalizations.of(context);
  final Uint8List? bytes;
  try {
    bytes = await read();
  } on Exception catch (e) {
    if (!context.mounted) return;
    await _message(context, l10n.openFailedTitle, l10n.openFailedIo('$e'));
    return;
  }
  if (bytes == null) return;
  final data = bytes;

  var outcome = loadDocument(bytes);
  if (outcome case final NeedsMajorVersionConfirmation needsConfirmation) {
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.newerVersionTitle),
        content: Text(
          l10n.newerVersionBody(
            needsConfirmation.fileVersion,
            supportedFormatVersion,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.openAnyway),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    outcome = loadDocument(bytes, confirmedNewerMajor: true);
  }

  switch (outcome) {
    case LoadedDocument(:final document):
      final canEdit =
          storage != null &&
          path != null &&
          token != null &&
          _hasEditablePage(document, data);
      final route = MaterialPageRoute<void>(
        builder: (_) => canEdit
            ? EditorScreen(
                document: document,
                bytes: data,
                storage: storage,
                path: path,
                token: token,
              )
            : ViewerScreen(document: document),
      );
      await (replace
          ? navigator.pushReplacement(route)
          : navigator.push(route));
    case LoadFailed(:final section, :final message):
      if (!context.mounted) return;
      await _message(
        context,
        l10n.openFailedTitle,
        l10n.openFailedFormat(section, message),
      );
    case NeedsMajorVersionConfirmation():
      // Not reachable: the second load is confirmed.
      break;
  }
}

Future<void> _message(BuildContext context, String title, String body) {
  final l10n = AppLocalizations.of(context);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    ),
  );
}

bool _hasEditablePage(Document document, Uint8List bytes) {
  final editor = NoteEditor(document, bytes);
  final editable = editor.hasEditablePages;
  editor.dispose();
  return editable;
}
