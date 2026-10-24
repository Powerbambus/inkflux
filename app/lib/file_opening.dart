// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_selector/file_selector.dart' as selector;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'l10n/app_localizations.dart';
import 'viewer/viewer_screen.dart';

/// Reads the bytes of a file; replaced in tests.
typedef FileReader = Future<Uint8List> Function(String path);

Future<Uint8List> readFileFromDisk(String path) => File(path).readAsBytes();

/// Lets the user choose a file and returns its bytes, or null if they
/// cancelled. Replaced in tests.
typedef FilePicker = Future<Uint8List?> Function();

/// The system file dialog.
Future<Uint8List?> pickFileWithDialog() async {
  // Android knows no type for `.onf`, so a filter by extension would hide
  // every file there; all files are offered.
  final groups = defaultTargetPlatform == TargetPlatform.android
      ? const <selector.XTypeGroup>[]
      : const [
          selector.XTypeGroup(label: 'ONF', extensions: ['onf']),
        ];
  final file = await selector.openFile(acceptedTypeGroups: groups);
  return file?.readAsBytes();
}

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
Future<void> openBytes(
  BuildContext context,
  Future<Uint8List?> Function() read,
) async {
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
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => ViewerScreen(document: document),
        ),
      );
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
