// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../l10n/app_localizations.dart';
import '../render/background_renderer.dart';
import '../render/ink_renderer.dart' show toColor;
import '../theme/ink_tokens.dart';

/// Paper colors to choose from.
const paperSwatches = [
  InkColor(255, 255, 255, 255),
  InkColor(250, 245, 230, 255),
  InkColor(255, 249, 196, 255),
  InkColor(232, 240, 254, 255),
  InkColor(232, 245, 233, 255),
  InkColor(242, 242, 242, 255),
  InkColor(30, 30, 30, 255),
  InkColor(0, 0, 0, 255),
];

/// Pattern (lines, dots) colors to choose from.
const patternSwatches = [
  InkColor(0x14, 0x18, 0x2B, 255),
  InkColor(128, 128, 128, 255),
  InkColor(0x35, 0x48, 0xE8, 255),
  InkColor(46, 125, 50, 255),
  InkColor(255, 255, 255, 255),
];

/// Which pages a change of the background is for.
enum PageScope { thisPage, allPages, newPages }

/// Pattern spacing in coord units (1/100 mm) when the page had none.
int defaultSpacing(BackgroundKind kind) =>
    kind == BackgroundKind.ruled ? 800 : 500;

/// Changes the background of a page, or of all pages, as one undo step.
Future<void> showPageSettingsSheet(
  BuildContext context,
  NoteEditor editor,
  int pageIndex,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => PageSettingsSheet(editor: editor, pageIndex: pageIndex),
  );
}

class PageSettingsSheet extends StatefulWidget {
  const PageSettingsSheet({
    super.key,
    required this.editor,
    required this.pageIndex,
  });

  final NoteEditor editor;
  final int pageIndex;

  @override
  State<PageSettingsSheet> createState() => _PageSettingsSheetState();
}

class _PageSettingsSheetState extends State<PageSettingsSheet> {
  late PageBackground _draft;
  late final PageBackground _original;
  PageScope _scope = PageScope.thisPage;
  bool _spacingTouched = false;

  EditablePage get _page => widget.editor.pages[widget.pageIndex];

  @override
  void initState() {
    super.initState();
    _original = _page.content!.background;
    _draft = _original;
  }

  void _setKind(BackgroundKind kind) {
    setState(() {
      final patterned = kind != BackgroundKind.blank;
      _draft = PageBackground(
        kind: kind,
        surfaceColor: _draft.surfaceColor,
        patternColor:
            _draft.patternColor ??
            (patterned ? _defaultPattern(_draft.surfaceColor) : null),
        spacing: !patterned
            ? _draft.spacing
            : _spacingTouched || _original.kind == kind
            ? _draft.spacing ?? defaultSpacing(kind)
            : defaultSpacing(kind),
        topMargin: _draft.topMargin,
        lineWidth: _draft.lineWidth,
        sourceType: kind == _original.kind ? _original.sourceType : kind.name,
      );
    });
  }

  /// A pattern color that can be seen on [surface].
  static InkColor _defaultPattern(InkColor surface) {
    final dark = (surface.red + surface.green + surface.blue) < 3 * 110;
    return dark ? patternSwatches.last : patternSwatches.first;
  }

  void _apply() {
    final editor = widget.editor;
    final targets = switch (_scope) {
      PageScope.thisPage => [widget.pageIndex],
      PageScope.allPages => [
        for (var i = 0; i < editor.pages.length; i++)
          if (editor.pages[i].isEditable) i,
      ],
      PageScope.newPages => const <int>[],
    };
    editor.setBackground(targets, _draft);
    // Pages added later follow a change of the whole document.
    if (_scope != PageScope.thisPage) editor.newPageBackground = _draft;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final page = _page;
    final editable = page.isEditable;
    final patterned = _draft.kind != BackgroundKind.blank;
    final spacing = (_draft.spacing ?? defaultSpacing(_draft.kind)) / 100;
    String mm(double v) =>
        v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
    final kinds = {
      BackgroundKind.blank: l10n.paperBlank,
      BackgroundKind.ruled: l10n.paperRuled,
      BackgroundKind.grid: l10n.paperGrid,
      BackgroundKind.dotted: l10n.paperDots,
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          key: const Key('page-settings-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                l10n.pageSettingsTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (!editable)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Text(
                  l10n.pageSettingsReadOnly,
                  style: TextStyle(color: t.textSecondary),
                ),
              ),
            const SizedBox(height: 12),
            Center(
              child: _Preview(page: page, background: _draft),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<BackgroundKind>(
                key: const Key('page-kind'),
                showSelectedIcon: false,
                segments: [
                  for (final e in kinds.entries)
                    ButtonSegment(value: e.key, label: Text(e.value)),
                ],
                selected: {_draft.kind},
                onSelectionChanged: editable ? (s) => _setKind(s.single) : null,
              ),
            ),
            const SizedBox(height: 16),
            _heading(context, l10n.pageSettingsPaperColor),
            _Swatches(
              keyPrefix: 'paper',
              colors: paperSwatches,
              selected: _draft.surfaceColor,
              enabled: editable,
              onSelected: (c) => setState(() {
                _draft = _draft.copyWith(surfaceColor: c);
              }),
            ),
            if (patterned) ...[
              const SizedBox(height: 12),
              _heading(context, l10n.pageSettingsPatternColor),
              _Swatches(
                keyPrefix: 'pattern',
                colors: patternSwatches,
                selected: _draft.patternColor,
                enabled: editable,
                onSelected: (c) => setState(() {
                  _draft = _draft.copyWith(patternColor: c);
                }),
              ),
              const SizedBox(height: 12),
              _heading(context, l10n.pageSettingsSpacing(mm(spacing))),
              Slider(
                key: const Key('page-spacing'),
                min: 3,
                max: 15,
                divisions: 24,
                value: spacing.clamp(3, 15),
                onChanged: editable
                    ? (v) => setState(() {
                        _spacingTouched = true;
                        _draft = _draft.copyWith(spacing: (v * 100).round());
                      })
                    : null,
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<PageScope>(
                key: const Key('page-scope'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: PageScope.thisPage,
                    label: Text(l10n.pageScopeThisPage),
                  ),
                  ButtonSegment(
                    value: PageScope.allPages,
                    label: Text(l10n.pageScopeAllPages),
                  ),
                  ButtonSegment(
                    value: PageScope.newPages,
                    label: Text(l10n.pageScopeNewPages),
                  ),
                ],
                selected: {_scope},
                onSelectionChanged: editable
                    ? (s) => setState(() => _scope = s.single)
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.cancel),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('page-apply'),
                  onPressed: editable ? _apply : null,
                  child: Text(l10n.pageSettingsApply),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
    child: Text(
      text,
      style: TextStyle(color: context.ink.textSecondary, fontSize: 13),
    ),
  );
}

class _Swatches extends StatelessWidget {
  const _Swatches({
    required this.keyPrefix,
    required this.colors,
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });

  final String keyPrefix;
  final List<InkColor> colors;
  final InkColor? selected;
  final bool enabled;
  final ValueChanged<InkColor> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final c in colors)
          Semantics(
            button: true,
            selected: c == selected,
            label: l10n.pageSettingsSwatch(_hex(c)),
            child: InkResponse(
              key: Key('$keyPrefix-${_hex(c)}'),
              onTap: enabled ? () => onSelected(c) : null,
              radius: 24,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: toColor(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: c == selected ? t.accent : t.border,
                    width: c == selected ? 3 : 1,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  static String _hex(InkColor c) =>
      '#${(c.argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// The page with the background as it would be.
class _Preview extends StatelessWidget {
  const _Preview({required this.page, required this.background});

  final EditablePage page;
  final PageBackground background;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    final w = page.width.toDouble();
    final h = page.height.toDouble();
    const maxSide = 150.0;
    final scale = maxSide / (w > h ? w : h);
    return Container(
      decoration: BoxDecoration(border: Border.all(color: t.border)),
      child: CustomPaint(
        key: const Key('page-preview'),
        size: Size(w * scale, h * scale),
        painter: _PreviewPainter(page.width, page.height, background, scale),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.width, this.height, this.background, this.scale);

  final int width;
  final int height;
  final PageBackground background;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..scale(scale);
    paintBackground(canvas, background, width, height, 1 / scale);
  }

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.background != background ||
      old.width != width ||
      old.height != height ||
      old.scale != scale;
}
