// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import '../ui/ink_icon.dart';
import 'tool_state.dart';

InkIconData iconOfTool(EditorTool tool) => switch (tool) {
  EditorTool.ballpoint => InkIcons.ballpoint,
  EditorTool.fountain => InkIcons.fountain,
  EditorTool.pencil => InkIcons.pencil,
  EditorTool.highlighter => InkIcons.highlighter,
  EditorTool.eraser => InkIcons.eraser,
  EditorTool.select => InkIcons.selectInk,
  EditorTool.text => InkIcons.text,
  EditorTool.laser => InkIcons.laser,
};

String nameOfBrush(AppLocalizations l10n, EditorTool tool) => switch (tool) {
  EditorTool.ballpoint => l10n.brushBallpoint,
  EditorTool.fountain => l10n.brushFountain,
  EditorTool.pencil => l10n.brushPencil,
  EditorTool.highlighter => l10n.toolMarker,
  EditorTool.eraser => l10n.toolEraser,
  EditorTool.select => l10n.toolSelect,
  EditorTool.text => l10n.toolText,
  EditorTool.laser => l10n.toolLaser,
};

/// The tools of the toolbar: the pen (with the brush chosen last), the
/// highlighter, the eraser and the selection.
enum _Slot { pen, highlighter, eraser, select, text, laser, image }

/// The tool buttons. Tapping the button of the tool that is already
/// selected opens its settings.
class ToolButtons extends StatelessWidget {
  const ToolButtons({
    super.key,
    required this.tools,
    required this.onSettings,
    this.onInsertImage,
    this.pill = false,
  });

  final ToolState tools;
  final Future<void> Function(EditorTool) onSettings;

  /// The image button adds an image; it does not select a tool.
  final VoidCallback? onInsertImage;

  /// The larger buttons of the floating toolbar.
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        Widget slot(_Slot s) {
          if (s == _Slot.image) {
            return ToolButton(
              key: const Key('tool-image'),
              size: pill ? 36 : 40,
              tooltip: l10n.toolImage,
              icon: InkIcons.image,
              selected: false,
              onTap: onInsertImage ?? () {},
            );
          }
          final (tool, label, key) = switch (s) {
            _Slot.pen => (tools.lastBrush, l10n.toolPen, 'tool-pen'),
            _Slot.highlighter => (
              EditorTool.highlighter,
              l10n.toolMarker,
              'tool-highlighter',
            ),
            _Slot.eraser => (EditorTool.eraser, l10n.toolEraser, 'tool-eraser'),
            _Slot.select => (EditorTool.select, l10n.toolSelect, 'tool-select'),
            _Slot.text => (EditorTool.text, l10n.toolText, 'tool-text'),
            _Slot.laser => (EditorTool.laser, l10n.toolLaser, 'tool-laser'),
            _Slot.image => throw StateError('handled above'),
          };
          final selected = s == _Slot.pen
              ? tools.tool.isBrush
              : tools.tool == tool;
          // The pen button names the brush, so the icon and the word agree.
          final text = s == _Slot.pen ? nameOfBrush(l10n, tool) : label;
          return ToolButton(
            key: Key(key),
            size: pill ? 36 : 40,
            tooltip: s == _Slot.pen ? '${l10n.toolPen}: $text' : text,
            icon: iconOfTool(tool),
            selected: selected,
            onTap: () {
              if (selected) {
                unawaited(onSettings(tool));
              } else {
                tools.tool = tool;
              }
            },
          );
        }

        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [for (final s in _Slot.values) slot(s)],
        );
      },
    );
  }
}

/// A round tool button: the selected tool is filled with the accent.
class ToolButton extends StatelessWidget {
  const ToolButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.size = 40,
  });

  final String tooltip;
  final InkIconData icon;
  final bool selected;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: selected,
        label: tooltip,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: size,
          child: Material(
            color: selected ? t.accent : Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Center(
                child: InkIcon(
                  icon,
                  size: 20,
                  color: selected ? t.onAccent : t.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Switches between the pen and the finger as the input that works on the
/// page. With the finger on, a finger draws with the pens (two fingers move
/// and zoom); the select and the text tool take a finger either way.
class FingerToggle extends StatelessWidget {
  const FingerToggle({super.key, required this.tools});

  final ToolState tools;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) => ToolButton(
        key: const Key('finger-toggle'),
        size: 40,
        tooltip: l10n.fingerDrawsLabel,
        icon: InkIcons.touch,
        selected: tools.fingerDraws,
        onTap: () => tools.fingerDraws = !tools.fingerDraws,
      ),
    );
  }
}

/// Whole stroke or part of a stroke, shown while the eraser is selected.
class EraserModeToggle extends StatelessWidget {
  const EraserModeToggle({super.key, required this.tools});

  final ToolState tools;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        if (tools.tool != EditorTool.eraser) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: SegmentedButton<EraserMode>(
            key: const Key('eraser-mode'),
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: [
              ButtonSegment(
                value: EraserMode.wholeStroke,
                icon: const Icon(Icons.timeline, size: 18),
                tooltip: l10n.eraserWholeStroke,
              ),
              ButtonSegment(
                value: EraserMode.partialStroke,
                icon: const Icon(Icons.content_cut, size: 18),
                tooltip: l10n.eraserPartialStroke,
              ),
            ],
            selected: {tools.eraserMode},
            onSelectionChanged: (s) => tools.eraserMode = s.first,
          ),
        );
      },
    );
  }
}

/// Colour swatches of the selected tool, for the wide toolbar.
class ColorSwatches extends StatelessWidget {
  const ColorSwatches({
    super.key,
    required this.tools,
    this.size = 24,
    this.spacing = 8,
  });

  final ToolState tools;
  final double size;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final tool = tools.styleTool;
        final current = tools.colorOf(tool);
        if (current == null) return const SizedBox.shrink();
        final palette = tool == EditorTool.highlighter
            ? highlighterPalette
            : penPalette;
        return _Dimmed(
          active: tools.styleActive,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: spacing,
            children: [
              for (final c in palette)
                Semantics(
                  button: true,
                  selected: c == current,
                  label: l10n.penColorLabel,
                  child: GestureDetector(
                    key: Key('swatch-${c.argb.toRadixString(16)}'),
                    onTap: () => tools.setColor(tool, c),
                    child: Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        color: Color(c.withAlpha(255).argb),
                        shape: BoxShape.circle,
                        border: c == current
                            ? Border.all(color: t.surface, width: 2)
                            : null,
                        boxShadow: c == current
                            ? [BoxShadow(color: t.accent, spreadRadius: 2)]
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Content that stays in place but is dimmed and ignores touches when the
/// selected tool has nothing to change in it.
class _Dimmed extends StatelessWidget {
  const _Dimmed({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    excluding: !active,
    child: IgnorePointer(
      ignoring: !active,
      child: AnimatedOpacity(
        opacity: active ? 1 : 0.35,
        duration: const Duration(milliseconds: 120),
        child: child,
      ),
    ),
  );
}

/// Three widths of the selected tool, for the wide toolbar.
class WidthPresets extends StatelessWidget {
  const WidthPresets({super.key, required this.tools});

  final ToolState tools;

  static List<int> presetsOf(EditorTool tool) => switch (tool) {
    EditorTool.highlighter => const [300, 450, 650],
    // Small annotation, body text, heading (Section 8.4.3).
    EditorTool.text => const [353, 423, 706],
    // Dot sizes of the laser pointer in logical pixels.
    EditorTool.laser => const [6, 9, 14],
    _ => const [30, 60, 110],
  };

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final tool = tools.styleTool;
        final width = tools.widthOf(tool);
        if (width == null) return const SizedBox.shrink();
        final presets = presetsOf(tool);
        var nearest = 0;
        for (var i = 1; i < presets.length; i++) {
          if ((presets[i] - width).abs() < (presets[nearest] - width).abs()) {
            nearest = i;
          }
        }
        return _Dimmed(
          active: tools.styleActive,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < presets.length; i++)
                InkWell(
                  key: Key('width-$i'),
                  customBorder: const CircleBorder(),
                  onTap: () => tools.setWidth(tool, presets[i]),
                  child: Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == nearest
                          ? t.accent.withValues(alpha: 0.12)
                          : null,
                      shape: BoxShape.circle,
                    ),
                    child: Container(
                      width: 5.0 + i * 4.5,
                      height: 5.0 + i * 4.5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i == nearest ? t.accent : t.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The colour of the selected tool as one button that opens the settings,
/// for the narrow toolbar.
class ColorButton extends StatelessWidget {
  const ColorButton({super.key, required this.tools, required this.onTap});

  final ToolState tools;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final color = tools.colorOf(tools.styleTool);
        if (color == null) return const SizedBox(width: 8);
        return _Dimmed(
          active: tools.styleActive,
          child: Tooltip(
            message: l10n.penSettingsTitle,
            child: InkWell(
              key: const Key('color-button'),
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: Color(color.withAlpha(255).argb),
                      shape: BoxShape.circle,
                      border: Border.all(color: t.surface, width: 2),
                      boxShadow: [
                        BoxShadow(color: t.borderStrong, spreadRadius: 1.5),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Settings of the selected tool: brush, colour, width, and whether a finger
/// draws.
Future<void> showPenSettings(
  BuildContext context,
  ToolState tools,
  EditorTool tool,
) async {
  if (tool == EditorTool.eraser ||
      tool == EditorTool.select ||
      tool == EditorTool.text ||
      tool == EditorTool.laser) {
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => PenSettingsSheet(tools: tools),
  );
}

class PenSettingsSheet extends StatelessWidget {
  const PenSettingsSheet({super.key, required this.tools});

  final ToolState tools;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: ListenableBuilder(
          listenable: tools,
          builder: (context, _) {
            final tool = tools.tool;
            final highlighter = tool == EditorTool.highlighter;
            final palette = highlighter ? highlighterPalette : penPalette;
            final range = highlighter ? highlighterWidthRange : penWidthRange;
            final width = tools.widthOf(tool) ?? range.min;
            final color = tools.colorOf(tool);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.penSettingsTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (tool.isBrush) ...[
                  const SizedBox(height: 16),
                  _SectionLabel(l10n.brushLabel),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final b in brushes)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _BrushButton(
                              key: Key('brush-${b.name}'),
                              icon: iconOfTool(b),
                              label: nameOfBrush(l10n, b),
                              selected: b == tool,
                              onTap: () => tools.tool = b,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                _SectionLabel(l10n.penColorLabel),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final c in palette)
                      Semantics(
                        button: true,
                        selected: c == color,
                        label: l10n.penColorLabel,
                        child: GestureDetector(
                          key: Key('color-${c.argb.toRadixString(16)}'),
                          onTap: () => tools.setColor(tool, c),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              // The swatch shows the hue; the stroke itself
                              // is drawn with the alpha.
                              color: Color(c.withAlpha(255).argb),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: c == color ? t.accent : t.border,
                                width: c == color ? 3 : 1,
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
                    _SectionLabel(l10n.penWidthLabel),
                    const Spacer(),
                    Text(l10n.penWidthValue((width / 100).toStringAsFixed(1))),
                  ],
                ),
                Slider(
                  key: const Key('width-slider'),
                  min: range.min.toDouble(),
                  max: range.max.toDouble(),
                  value: width.clamp(range.min, range.max).toDouble(),
                  onChanged: (v) => tools.setWidth(tool, v.round()),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.fingerDrawsLabel),
                  subtitle: Text(l10n.fingerDrawsHint),
                  value: tools.fingerDraws,
                  onChanged: (v) => tools.fingerDraws = v,
                ),
                SwitchListTile(
                  key: const Key('shape-snap-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.shapeSnapLabel),
                  subtitle: Text(l10n.shapeSnapHint),
                  value: tools.shapeSnap,
                  onChanged: (v) => tools.shapeSnap = v,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: context.ink.muted,
    ),
  );
}

class _BrushButton extends StatelessWidget {
  const _BrushButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final InkIconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    final fg = selected ? t.accent : t.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 72,
          decoration: BoxDecoration(
            color: selected ? t.accent.withValues(alpha: 0.12) : t.surface,
            border: Border.all(
              color: selected ? t.accent : t.border,
              width: selected ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              InkIcon(icon, color: fg),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
