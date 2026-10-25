// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../export/pdf_exporter.dart';
import '../exchange/file_exchange.dart';
import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import '../render/render_strings.dart';
import '../settings/settings_scope.dart';
import 'exchange_actions.dart';
import 'errors.dart';

/// Exports the note [entry] of the library as a PDF file.
Future<void> exportEntryAsPdf(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
) async {
  final read = await runStorageOp(
    context,
    () => library.storage.read(entry.path),
    name: entry.name,
  );
  if (read == null || !context.mounted) return;
  await exportNoteBytesAsPdf(
    context,
    bytes: read.bytes,
    fileName: '${displayNameOf(entry.name)}.pdf',
  );
}

/// Makes a PDF of the note in [bytes] and lets the user save it under
/// [fileName]. Shows the progress while the pages are written.
Future<void> exportNoteBytesAsPdf(
  BuildContext context, {
  required Uint8List bytes,
  required String fileName,
}) async {
  final exchange = ExchangeScope.of(context);
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final includePaper = SettingsScope.read(context).export.includePaper;

  final loaded = loadDocument(bytes);
  if (loaded is! LoadedDocument) {
    await showMessage(context, l10n.errorTitle, l10n.exportPdfFailed);
    return;
  }

  final progress = ValueNotifier<int>(0);
  final total = loaded.document.pageCount;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: _ProgressDialog(progress: progress, total: total),
      ),
    ),
  );

  Uint8List? pdf;
  try {
    pdf = await exportDocumentAsPdf(
      loaded.document,
      strings: RenderStrings(
        missingAsset: l10n.placeholderMissingAsset,
        unsupportedAsset: l10n.placeholderUnsupportedAsset,
        corruptAsset: l10n.placeholderCorruptAsset,
        pdfNotSupported: l10n.placeholderPdfNotSupported,
      ),
      unreadablePageTitle: l10n.exportPdfUnreadablePage,
      onProgress: (done, _) => progress.value = done,
      includePaper: includePaper,
    );
  } on Object {
    pdf = null;
  } finally {
    navigator.pop();
    progress.dispose();
  }

  if (!context.mounted) return;
  if (pdf == null) {
    await showMessage(context, l10n.errorTitle, l10n.exportPdfFailed);
    return;
  }
  try {
    final outcome = await exchange.saveCopy(fileName, pdf);
    if (outcome == ExportOutcome.saved) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.exportSaved)));
    }
  } on Exception {
    if (!context.mounted) return;
    await showMessage(context, l10n.errorTitle, l10n.exportFailed);
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.progress, required this.total});

  final ValueListenable<int> progress;
  final int total;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      key: const Key('export-pdf-progress'),
      title: Text(l10n.exportPdfTitle),
      content: ValueListenableBuilder<int>(
        valueListenable: progress,
        builder: (context, done, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(value: total == 0 ? null : done / total),
            const SizedBox(height: 12),
            Text(l10n.exportPdfProgress(done, total)),
          ],
        ),
      ),
    );
  }
}
