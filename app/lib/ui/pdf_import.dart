// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import '../library/new_note.dart';
import '../pdf/pdf_engine.dart';
import '../pdf/pdf_note.dart';
import '../theme/ink_tokens.dart';
import 'common.dart';
import 'errors.dart';

/// What the user chose in the PDF import dialog.
class PdfImportChoice {
  const PdfImportChoice({
    required this.title,
    required this.movePdf,
    required this.paper,
  });

  final String title;

  /// The paper pattern below the PDF pages.
  final Paper paper;

  /// The PDF file is deleted after the note was made (the user confirms).
  final bool movePdf;
}

/// The message for a PDF that cannot be used.
String pdfProblemText(AppLocalizations l10n, PdfProblem problem) =>
    switch (problem) {
      PdfProblem.notPdf => l10n.pdfNotAPdf,
      PdfProblem.encrypted => l10n.pdfEncrypted,
      PdfProblem.damaged => l10n.pdfDamaged,
    };

/// Reads [bytes] as a PDF, or tells the user why not.
Future<PdfInfo?> readPdfOrExplain(BuildContext context, Uint8List bytes) async {
  try {
    return await readPdf(bytes);
  } on PdfReadException catch (e) {
    if (!context.mounted) return null;
    final l10n = AppLocalizations.of(context);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.importPdfTitle),
        content: Text(pdfProblemText(l10n, e.problem)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
    return null;
  }
}

/// Asks how a PDF becomes a note (the design board "Import PDF"): the title,
/// and, if the PDF is a file of the library, whether it stays.
Future<PdfImportChoice?> showImportPdfDialog(
  BuildContext context, {
  required String fileName,
  required PdfInfo info,
  required int size,
  required String title,
  String? where,
  required bool canMove,
  Paper initialPaper = Paper.blank,
}) => showDialog<PdfImportChoice>(
  context: context,
  builder: (context) => _ImportPdfDialog(
    fileName: fileName,
    info: info,
    size: size,
    initialTitle: title,
    where: where,
    canMove: canMove,
    initialPaper: initialPaper,
  ),
);

class _ImportPdfDialog extends StatefulWidget {
  const _ImportPdfDialog({
    required this.fileName,
    required this.info,
    required this.size,
    required this.initialTitle,
    required this.where,
    required this.canMove,
    required this.initialPaper,
  });

  final Paper initialPaper;
  final String fileName;
  final PdfInfo info;
  final int size;
  final String initialTitle;
  final String? where;
  final bool canMove;

  @override
  State<_ImportPdfDialog> createState() => _ImportPdfDialogState();
}

class _ImportPdfDialogState extends State<_ImportPdfDialog> {
  late final _title = TextEditingController(text: widget.initialTitle);
  bool _move = false;
  late Paper _paper = widget.initialPaper;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    Navigator.of(context)
        .pop(PdfImportChoice(title: title, movePdf: _move, paper: _paper));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final meta = [
      l10n.importPdfMeta(
        l10n.pagesCount(widget.info.pageCount),
        formatBytes(widget.size),
      ),
      if (widget.where != null) widget.where!,
    ].join(' · ');
    return Dialog(
      key: const Key('import-pdf-dialog'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.importPdfTitle,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.cancel,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, color: t.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: t.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: t.background,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.description_outlined,
                        color: t.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.fileName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            meta,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: t.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('import-pdf-title'),
                controller: _title,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: l10n.importPdfNoteTitle,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 16),
              Text(
                l10n.paperLabel.toUpperCase(),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: t.muted,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<Paper>(
                  key: const Key('import-pdf-paper'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: Paper.blank,
                      label: Text(l10n.paperBlank),
                    ),
                    ButtonSegment(
                      value: Paper.ruled,
                      label: Text(l10n.paperRuled),
                    ),
                    ButtonSegment(
                      value: Paper.grid,
                      label: Text(l10n.paperGrid),
                    ),
                    ButtonSegment(
                      value: Paper.dots,
                      label: Text(l10n.paperDots),
                    ),
                  ],
                  selected: {_paper},
                  onSelectionChanged: (s) => setState(() => _paper = s.single),
                ),
              ),
              if (widget.canMove) ...[
                const SizedBox(height: 16),
                Text(
                  l10n.importPdfSection.toUpperCase(),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                    color: t.muted,
                  ),
                ),
                const SizedBox(height: 8),
                _Choice(
                  key: const Key('import-pdf-keep'),
                  selected: !_move,
                  title: l10n.importPdfKeep,
                  body: l10n.importPdfKeepBody,
                  onTap: () => setState(() => _move = false),
                ),
                const SizedBox(height: 8),
                _Choice(
                  key: const Key('import-pdf-move'),
                  selected: _move,
                  title: l10n.importPdfMove,
                  body: l10n.importPdfMoveBody,
                  onTap: () => setState(() => _move = true),
                ),
              ],
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: t.accent.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, size: 18, color: t.textSecondary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l10n.importPdfInfo,
                        style: TextStyle(fontSize: 13, color: t.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.cancel),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    key: const Key('import-pdf-action'),
                    onPressed: _submit,
                    child: Text(l10n.importPdfAction),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.selected,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? t.accent.withValues(alpha: 0.08) : t.surface,
            border: Border.all(
              color: selected ? t.accent : t.border,
              width: selected ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected ? t.accent : t.borderStrong,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(body, style: TextStyle(fontSize: 13, color: t.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Makes a note from a PDF in the current folder of the library: the user
/// chooses the title (and whether a PDF of the library stays), the note is
/// written under a free name, and, if asked, the PDF is deleted after a
/// confirmation. Returns the path of the new note, or null.
///
/// [entry] is the PDF file in the library, if it is one; [name] and [bytes]
/// are the file as it is.
Future<StoragePath?> importPdfAsNote(
  BuildContext context,
  LibraryController library, {
  required String name,
  required Uint8List bytes,
  StorageEntry? entry,
}) async {
  final l10n = AppLocalizations.of(context);
  // The card that was tapped may be rebuilt while the import goes on; the
  // navigator stays.
  final host = Navigator.of(context).context;
  final info = await readPdfOrExplain(host, bytes);
  if (info == null || !host.mounted) return null;
  final stem = name.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
  final choice = await showImportPdfDialog(
    host,
    fileName: name,
    info: info,
    size: bytes.length,
    title: stem,
    where: entry == null ? null : _folderLabel(entry),
    canMove: entry != null,
    initialPaper: newNoteChoiceFor(library.settings.value.newNotes).paper,
  );
  if (choice == null || !host.mounted) return null;
  final Uint8List note;
  try {
    note = buildNoteFromPdf(
      title: choice.title,
      pdf: bytes,
      info: info,
      now: library.now(),
      paper: choice.paper,
    );
  } on Object {
    if (host.mounted) {
      await showDialog<void>(
        context: host,
        builder: (context) => AlertDialog(
          title: Text(l10n.importPdfTitle),
          content: Text(l10n.pdfDamaged),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.close),
            ),
          ],
        ),
      );
    }
    return null;
  }
  if (!host.mounted) return null;
  final path = await runStorageOp(context, () async {
    final entries = await library.entriesOf(library.folder);
    final fileName = uniqueName(entries, fileNameForTitle(choice.title));
    return library.importNote(note, fileName, folder: library.folder);
  }, name: choice.title);
  if (path == null || !host.mounted) return null;
  if (choice.movePdf && entry != null) {
    final ok = await showDialog<bool>(
      context: host,
      builder: (context) => AlertDialog(
        title: Text(l10n.importPdfDeleteTitle),
        content: Text(l10n.importPdfDeleteBody(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.importPdfDeleteAction),
          ),
        ],
      ),
    );
    if (ok == true && host.mounted) {
      await runStorageOp(host, () => library.delete(entry), name: name);
    }
  }
  return path;
}

String _folderLabel(StorageEntry entry) {
  final parent = entry.path.parent;
  return parent == null || parent.isRoot ? '/' : parent.value;
}
