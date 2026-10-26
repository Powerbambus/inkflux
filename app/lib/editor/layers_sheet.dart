// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import '../ui/ink_icon.dart';

/// The layers of one page: which one new content goes to, and their order.
Future<void> showLayersSheet(
  BuildContext context,
  NoteEditor editor,
  int pageIndex,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => LayersSheet(editor: editor, pageIndex: pageIndex),
  );
}

class LayersSheet extends StatefulWidget {
  const LayersSheet({super.key, required this.editor, required this.pageIndex});

  final NoteEditor editor;
  final int pageIndex;

  @override
  State<LayersSheet> createState() => _LayersSheetState();
}

class _LayersSheetState extends State<LayersSheet> {
  late final StreamSubscription<int> _layers;
  late final StreamSubscription<EditChange> _changes;
  late final StreamSubscription<void> _structure;

  EditablePage get _page => widget.editor.pages[widget.pageIndex];

  @override
  void initState() {
    super.initState();
    void refresh() {
      if (mounted) setState(() {});
    }

    _layers = widget.editor.layerView.listen((_) => refresh());
    _changes = widget.editor.changes.listen((_) => refresh());
    // Undo can remove the page.
    _structure = widget.editor.structure.listen((_) {
      if (!mounted) return;
      if (widget.pageIndex >= widget.editor.pages.length) {
        Navigator.of(context).maybePop();
      } else {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    unawaited(_layers.cancel());
    unawaited(_changes.cancel());
    unawaited(_structure.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final editor = widget.editor;
    final page = _page;
    final editable = page.isEditable;
    final active = page.activeLayerNumber;
    final numbers = page.layerNumbers.reversed.toList();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          key: const Key('layers-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                l10n.layersTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                editable ? l10n.layersHint : l10n.layersReadOnly,
                style: TextStyle(color: t.textSecondary),
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < numbers.length; i++)
              _row(
                context,
                numbers[i],
                isActive: numbers[i] == active,
                canUp: editable && i > 0 && _exists(numbers[i]),
                canDown:
                    editable && i < numbers.length - 1 && _exists(numbers[i]),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('layer-add-above'),
                  onPressed: editable
                      ? () => editor.addLayer(widget.pageIndex, above: true)
                      : null,
                  icon: InkIcon(InkIcons.plus, size: 18, color: t.text),
                  label: Text(l10n.layerAddAbove),
                ),
                OutlinedButton.icon(
                  key: const Key('layer-add-below'),
                  onPressed: editable
                      ? () => editor.addLayer(widget.pageIndex, above: false)
                      : null,
                  icon: InkIcon(InkIcons.plus, size: 18, color: t.text),
                  label: Text(l10n.layerAddBelow),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Whether the layer holds something (an empty active layer is only a
  /// number and cannot be swapped).
  bool _exists(int number) => _page.layers.any((l) => l.number == number);

  Widget _row(
    BuildContext context,
    int number, {
    required bool isActive,
    required bool canUp,
    required bool canDown,
  }) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final layer = _page.layers.where((l) => l.number == number).firstOrNull;
    final subtitle = layer == null || _isEmpty(layer)
        ? l10n.layerEmpty
        : l10n.layerContents(
            layer.ink.length,
            layer.texts.length,
            layer.assets.length,
          );
    return ListTile(
      key: Key('layer-$number'),
      selected: isActive,
      selectedColor: t.accent,
      leading: InkIcon(
        isActive ? InkIcons.check : InkIcons.layers,
        color: isActive ? t.accent : t.textSecondary,
      ),
      title: Text(
        isActive
            ? '${l10n.layerNumberLabel(number)} · ${l10n.layerActive}'
            : l10n.layerNumberLabel(number),
      ),
      subtitle: Text(subtitle),
      onTap: _page.isEditable
          ? () => widget.editor.setActiveLayer(widget.pageIndex, number)
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('layer-up-$number'),
            tooltip: l10n.layerMoveUp,
            onPressed: canUp
                ? () => widget.editor.moveLayer(
                    widget.pageIndex,
                    number,
                    up: true,
                  )
                : null,
            icon: InkIcon(InkIcons.chevronUp, color: canUp ? t.text : t.subtle),
          ),
          IconButton(
            key: Key('layer-down-$number'),
            tooltip: l10n.layerMoveDown,
            onPressed: canDown
                ? () => widget.editor.moveLayer(
                    widget.pageIndex,
                    number,
                    up: false,
                  )
                : null,
            icon: InkIcon(
              InkIcons.chevronDown,
              color: canDown ? t.text : t.subtle,
            ),
          ),
        ],
      ),
    );
  }

  bool _isEmpty(EditableLayer l) =>
      l.ink.isEmpty && l.texts.isEmpty && l.assets.isEmpty;
}
