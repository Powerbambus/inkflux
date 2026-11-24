// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';

import '../library/new_note.dart';
import 'pdf_engine.dart';

/// The bytes of a new note with one page for each page of [pdf]: the page has
/// the size of the PDF page and the PDF page placed on all of it (spec Section
/// 9.3.2). The PDF file is embedded once. [pdf] was checked by [readPdf],
/// which made [info]. [paper] is the pattern below the PDF pages.
///
/// Made with the note editor: an empty note gets the pages, and its own page
/// goes, so the result is what any later edit and save would write.
Uint8List buildNoteFromPdf({
  required String title,
  required Uint8List pdf,
  required PdfInfo info,
  required DateTime now,
  Paper paper = Paper.blank,
}) {
  final empty = buildEmptyNote(
    title: title,
    paper: paper,
    size: PaperSize.a4,
    landscape: false,
    now: now,
  );
  final loaded = loadDocument(empty);
  if (loaded is! LoadedDocument) {
    throw StateError('a new note cannot be read');
  }
  final editor = NoteEditor(loaded.document, empty);
  try {
    editor.addPdfPages(
      pdf,
      info.pageSizes,
      now: now,
      background: editor.pages.first.content!.background,
    );
    editor.removePages([0]);
    final plan = editor.prepareSave(now: now);
    if (plan == null) throw StateError('the note has no changes');
    return plan.bytes;
  } finally {
    editor.dispose();
  }
}
