// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import 'editor_viewport.dart';
import 'tool_state.dart';

/// Colour and width of the selected ink, changed afterwards.
Future<void> showSelectionStyle(
  BuildContext context,
  EditorViewportState viewport,
  ValueNotifier<SelectionInfo> info,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _SelectionStyleSheet(viewport: viewport, info: info),
  );
}

class _SelectionStyleSheet extends StatelessWidget {
  const _SelectionStyleSheet({required this.viewport, required this.info});

  final EditorViewportState viewport;
  final ValueNotifier<SelectionInfo> info;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: ValueListenableBuilder<SelectionInfo>(
          valueListenable: info,
          builder: (context, info, _) {
            if (!info.ink) return const SizedBox.shrink();
            final palette = info.highlighterOnly
                ? highlighterPalette
                : penPalette;
            final range = info.highlighterOnly
                ? highlighterWidthRange
                : penWidthRange;
            final width = info.width;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.selectionStyleTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                Text(l10n.penColorLabel),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final c in palette)
                      Semantics(
                        button: true,
                        selected: c == info.color,
                        label: l10n.penColorLabel,
                        child: GestureDetector(
                          key: Key('style-color-${c.argb.toRadixString(16)}'),
                          onTap: () => viewport.restyleSelection(color: c),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Color(c.withAlpha(255).argb),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: c == info.color ? t.accent : t.border,
                                width: c == info.color ? 3 : 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text(l10n.penWidthLabel),
                    const Spacer(),
                    if (width != null)
                      Text(
                        l10n.penWidthValue((width / 100).toStringAsFixed(1)),
                      ),
                  ],
                ),
                Slider(
                  key: const Key('style-width-slider'),
                  min: range.min.toDouble(),
                  max: range.max.toDouble(),
                  // Different widths: the slider starts in the middle.
                  value: (width ?? (range.min + range.max) ~/ 2)
                      .clamp(range.min, range.max)
                      .toDouble(),
                  onChangeStart: (_) => viewport.beginStyleDrag(),
                  onChanged: (v) => viewport.restyleSelection(width: v.round()),
                  onChangeEnd: (_) => viewport.endStyleDrag(),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
