// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../file_opening.dart';
import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import 'dialogs.dart';
import 'errors.dart';
import 'pdf_import.dart';

enum EntryAction { rename, move, export, exportPdf, delete }

/// Opens a note in the editor or viewer. A PDF file is made into a note.
Future<void> openEntry(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
) async {
  if (entry.kind == EntryKind.pdf) {
    // A PDF file of the library becomes a note.
    final host = Navigator.of(context).context;
    final read = await runStorageOp(
      host,
      () => library.storage.read(entry.path),
      name: entry.name,
    );
    if (read == null || !host.mounted) return;
    final path = await importPdfAsNote(
      host,
      library,
      name: entry.name,
      bytes: read.bytes,
      entry: entry,
    );
    if (path == null || !host.mounted) return;
    final created = await library.storage.stat(path);
    if (created != null && host.mounted) {
      await openEntry(host, library, created);
    }
    return;
  }
  final read = await runStorageOp(
    context,
    () => library.storage.read(entry.path),
    name: entry.name,
  );
  if (read == null || !context.mounted) return;
  await openBytes(
    context,
    () async => read.bytes,
    storage: library.storage,
    path: entry.path,
    token: read.version,
  );
}

Future<void> renameEntry(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
) async {
  final l10n = AppLocalizations.of(context);
  final shown = displayName(entry);
  final name = await showNameDialog(
    context,
    title: l10n.renameTitle(shown),
    label: l10n.renameLabel,
    confirmLabel: l10n.rename,
    initial: entry.kind == EntryKind.pdf
        ? entry.name.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '')
        : shown,
  );
  if (name == null || !context.mounted) return;
  await runStorageOp(context, () => library.rename(entry, name), name: name);
}

Future<void> moveEntry(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
) async {
  final destination = await showFolderPicker(
    context,
    library: library,
    purpose: PickerPurpose.move,
    start: entry.path.parent ?? StoragePath.root,
    moving: entry,
  );
  if (destination == null || !context.mounted) return;
  await runMove(context, library, entry, destination);
}

/// Moves [entry] into [destination]; used by drag and drop.
Future<void> runMove(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
  StoragePath destination,
) async {
  await runStorageOp(
    context,
    () => library.move(entry, destination),
    name: entry.name,
  );
}

Future<void> deleteEntry(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
) async {
  var hasContent = false;
  if (entry.isFolder) {
    final counts = await library.storage
        .list(entry.path)
        .then((l) => l.isNotEmpty, onError: (_) => true);
    hasContent = counts;
  }
  if (!context.mounted) return;
  final ok = await confirmDelete(
    context,
    name: displayName(entry),
    entry: entry,
    folderHasContent: hasContent,
  );
  if (!ok || !context.mounted) return;
  await runStorageOp(context, () => library.delete(entry), name: entry.name);
}

Future<void> createFolderFlow(
  BuildContext context,
  LibraryController library,
) async {
  final l10n = AppLocalizations.of(context);
  final name = await showNameDialog(
    context,
    title: l10n.newFolderTitle,
    label: l10n.newFolderLabel,
    confirmLabel: l10n.create,
  );
  if (name == null || !context.mounted) return;
  await runStorageOp(context, () => library.createFolder(name), name: name);
}

/// The new-note dialog, the creation, and opening the new note.
Future<void> createNoteFlow(
  BuildContext context,
  LibraryController library,
) async {
  final request = await showNewNoteDialog(context, library: library);
  if (request == null || !context.mounted) return;
  final path = await runStorageOp(
    context,
    () => library.createNote(
      title: request.title,
      paper: request.paper,
      size: request.size,
      landscape: request.landscape,
      paperColor: request.paperColor,
      folder: request.folder,
    ),
    name: request.title,
  );
  if (path == null || !context.mounted) return;
  final entry = await library.storage.stat(path);
  if (entry == null || !context.mounted) return;
  await openEntry(context, library, entry);
}

/// Mouse users drag at once; touch users press and hold first.
bool get dragStartsImmediately => switch (defaultTargetPlatform) {
  TargetPlatform.linux ||
  TargetPlatform.windows ||
  TargetPlatform.macOS => true,
  _ => false,
};
