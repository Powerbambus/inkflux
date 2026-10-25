// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';

import '../settings/app_settings.dart';

/// The paper pattern of a new note (the page background, spec Section 6.3).
enum Paper { blank, dots, grid, ruled }

/// A paper size in mm (portrait).
class PaperSize {
  const PaperSize(this.id, this.widthMm, this.heightMm);

  final String id;
  final double widthMm;
  final double heightMm;

  static const a3 = PaperSize('a3', 297, 420);
  static const a4 = PaperSize('a4', 210, 297);
  static const a5 = PaperSize('a5', 148, 210);
  static const a6 = PaperSize('a6', 105, 148);
  static const a7 = PaperSize('a7', 74, 105);
  static const letter = PaperSize('letter', 215.9, 279.4);
  static const legal = PaperSize('legal', 215.9, 355.6);

  /// The standard sizes of the new-note dialog (Appendix B of the spec).
  static const standard = [a3, a4, a5, a6, a7, letter, legal];

  /// A size of any width and height in mm.
  const PaperSize.custom(this.widthMm, this.heightMm) : id = 'custom';

  bool get isCustom => id == 'custom';
}

/// Page limits of the format: 1 to 2147483647 coord units; a page this large
/// is not useful, so the dialog allows 10 mm to 1000 mm.
const minPageMm = 10.0;
const maxPageMm = 1000.0;

int _coord(double mm) => (mm * 100).round();

/// Spacing of the patterns, in coord units (5 mm dots and grid, 8 mm lines).
const _dotSpacing = 500;
const _gridSpacing = 500;
const _ruledSpacing = 800;

/// Name of the program in the `generator` field of new files.
const generatorName = 'InkFlux 0.1.0';

/// The bytes of a valid ONF file with one empty page, written by the format
/// package.
///
/// The page stores its own colours (light paper); whether the paper is shown
/// light or dark is a display setting of the app, not part of the file.
/// [now] is the creation time.
Uint8List buildEmptyNote({
  required String title,
  required Paper paper,
  required PaperSize size,
  required bool landscape,
  required DateTime now,
}) {
  final w = _coord(landscape ? size.heightMm : size.widthMm);
  final h = _coord(landscape ? size.widthMm : size.heightMm);
  const surface = OnfColor(0xFFFFFFFF);
  const pattern = OnfColor(0x14182BFF);
  final background = switch (paper) {
    Paper.blank => const OnfBackground(type: 'blank', color: surface),
    Paper.dots => const OnfBackground(
      type: 'dotted',
      color: surface,
      foregroundColor: pattern,
      spacing: _dotSpacing,
    ),
    Paper.grid => const OnfBackground(
      type: 'grid',
      color: surface,
      foregroundColor: pattern,
      spacing: _gridSpacing,
    ),
    Paper.ruled => const OnfBackground(
      type: 'ruled',
      color: surface,
      foregroundColor: pattern,
      spacing: _ruledSpacing,
    ),
  };
  final utc = DateTime.fromMillisecondsSinceEpoch(
    now.millisecondsSinceEpoch,
    isUtc: true,
  );
  return writeOnf(
    OnfDocument(
      onfVersion: OnfDocument.supportedVersion,
      title: title,
      createdAt: utc,
      modifiedAt: utc,
      generator: generatorName,
      pages: [OnfPage(width: w, height: h, background: background)],
    ),
  );
}

/// What the new-note dialog starts with, from the defaults in the settings.
class NewNoteChoice {
  const NewNoteChoice({
    required this.paper,
    required this.size,
    required this.landscape,
    required this.paperColor,
  });

  final Paper paper;
  final PaperSize size;
  final bool landscape;
  final PaperColorMode paperColor;
}

/// `followsTheme`, `light` and `dark` give blank paper with that color mode;
/// a pattern gives that pattern on paper that follows the theme.
NewNoteChoice newNoteChoiceFor(NewNoteDefaults d) {
  final (paper, color) = switch (d.paper) {
    DefaultPaper.followsTheme => (Paper.blank, PaperColorMode.auto),
    DefaultPaper.light => (Paper.blank, PaperColorMode.light),
    DefaultPaper.dark => (Paper.blank, PaperColorMode.dark),
    DefaultPaper.blank => (Paper.blank, PaperColorMode.auto),
    DefaultPaper.grid => (Paper.grid, PaperColorMode.auto),
    DefaultPaper.lined => (Paper.ruled, PaperColorMode.auto),
    DefaultPaper.dotted => (Paper.dots, PaperColorMode.auto),
  };
  return NewNoteChoice(
    paper: paper,
    size: switch (d.format) {
      DefaultPageFormat.a4 => PaperSize.a4,
      DefaultPageFormat.a5 => PaperSize.a5,
      DefaultPageFormat.letter => PaperSize.letter,
    },
    landscape: d.orientation == DefaultOrientation.landscape,
    paperColor: color,
  );
}
