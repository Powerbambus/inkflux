// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../exchange/file_exchange.dart';
import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import 'dialogs.dart';
import 'errors.dart';
import '../pdf/pdf_engine.dart';
import 'library_actions.dart';
import 'pdf_import.dart';

/// Picks one file and imports it into the current folder.
Future<void> importFlow(BuildContext context, LibraryController library) async {
  final exchange = ExchangeScope.of(context);
  final l10n = AppLocalizations.of(context);
  final PickedNote? picked;
  try {
    picked = await exchange.pickNote();
  } on Exception {
    if (!context.mounted) return;
    await showMessage(context, l10n.openFailedTitle, l10n.importReadFailed);
    return;
  }
  if (picked == null || !context.mounted) return;
  final bytes = await _read(context, picked.read);
  if (bytes == null || !context.mounted) return;
  if (looksLikePdf(bytes)) {
    // A PDF becomes a note.
    final host = Navigator.of(context).context;
    final path = await importPdfAsNote(
      host,
      library,
      name: picked.name,
      bytes: bytes,
    );
    if (path == null || !host.mounted) return;
    final created = await library.storage.stat(path);
    if (created != null && host.mounted) {
      await openEntry(host, library, created);
    }
    return;
  }
  await importBytes(context, library, name: picked.name, bytes: bytes);
}

/// Imports a file that came from outside and opens it ("open with").
Future<void> importIncoming(
  BuildContext context,
  LibraryController library,
  IncomingNote note,
) async {
  final bytes = await _read(context, note.read);
  if (bytes == null || !context.mounted) return;
  final path = await importBytes(
    context,
    library,
    name: note.name,
    bytes: bytes,
    announce: false,
  );
  if (path == null || !context.mounted) return;
  final entry = await library.storage.stat(path);
  if (entry == null || !context.mounted) return;
  await openEntry(context, library, entry);
}

Future<Uint8List?> _read(
  BuildContext context,
  Future<Uint8List> Function() read,
) async {
  try {
    return await read();
  } on Exception {
    if (!context.mounted) return null;
    final l10n = AppLocalizations.of(context);
    await showMessage(context, l10n.openFailedTitle, l10n.importReadFailed);
    return null;
  }
}

/// Validates [bytes] and copies them into the library.
///
/// A file that is not a readable ONF container is refused with a message
/// before anything is written. If the name is taken the user is asked for
/// another one (suggesting the next free name); an existing note is never
/// replaced. Returns the path of the new note, or null if nothing was
/// imported.
Future<StoragePath?> importBytes(
  BuildContext context,
  LibraryController library, {
  required String name,
  required Uint8List bytes,
  bool announce = true,
}) async {
  final l10n = AppLocalizations.of(context);
  try {
    library.validateImport(bytes);
  } on ImportInvalid catch (e) {
    await showMessage(
      context,
      l10n.importInvalidTitle,
      l10n.importInvalidBody(name, e.section, e.message),
    );
    return null;
  }

  final folder = library.folder;
  var fileName = importFileName(name);
  for (;;) {
    if (!context.mounted) return null;
    final entries = await runStorageOp(
      context,
      () => library.entriesOf(folder),
      name: name,
    );
    if (entries == null || !context.mounted) return null;
    if (!LibraryController.nameTaken(entries, fileName)) break;

    final shown = fileName.substring(0, fileName.length - noteExtension.length);
    final chosen = await showNameDialog(
      context,
      title: l10n.importExistsTitle(shown),
      label: l10n.importNameLabel,
      confirmLabel: l10n.importConfirm,
      initial: displayNameOf(uniqueName(entries, fileName)),
    );
    if (chosen == null) return null;
    fileName = fileNameForTitle(chosen);
  }

  if (!context.mounted) return null;
  final path = await runStorageOp(
    context,
    () => library.importNote(bytes, fileName, folder: folder),
    name: fileName,
  );
  if (path != null && announce && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(l10n.importDone(displayNameOf(path.name)))),
      );
  }
  return path;
}

/// A note file name without its extension.
String displayNameOf(String fileName) =>
    fileName.toLowerCase().endsWith(noteExtension)
    ? fileName.substring(0, fileName.length - noteExtension.length)
    : fileName;

/// Exports a copy of [entry] through the platform's dialog or share sheet.
Future<void> exportEntry(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
) async {
  final exchange = ExchangeScope.of(context);
  final l10n = AppLocalizations.of(context);
  final read = await runStorageOp(
    context,
    () => library.storage.read(entry.path),
    name: entry.name,
  );
  if (read == null || !context.mounted) return;
  try {
    final outcome = await exchange.saveCopy(entry.name, read.bytes);
    if (outcome == ExportOutcome.saved && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.exportSaved)));
    }
  } on Exception {
    if (!context.mounted) return;
    await showMessage(context, l10n.errorTitle, l10n.exportFailed);
  }
}

/// A dialog with a title, a text and a button that closes it.
Future<void> showMessage(BuildContext context, String title, String body) {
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
