// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../theme/ink_tokens.dart';

/// Title and intro of a settings section.
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.intro});

  final String title;
  final String? intro;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.56,
            color: t.text,
          ),
        ),
        if (intro != null) ...[
          const SizedBox(height: 6),
          Text(
            intro!,
            style: TextStyle(fontSize: 15, height: 22 / 15, color: t.muted),
          ),
        ],
        const SizedBox(height: 26),
      ],
    );
  }
}

/// The frame of one setting: a title, an optional description and a control.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.title,
    this.description,
    this.control,
    this.below,
  });

  final String title;
  final String? description;

  /// Shown at the right of the title.
  final Widget? control;

  /// Shown under the title, using the full width.
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (description != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          description!,
                          style: TextStyle(fontSize: 13, color: t.muted),
                        ),
                      ),
                  ],
                ),
              ),
              if (control != null) ...[const SizedBox(width: 12), control!],
            ],
          ),
          if (below != null) ...[const SizedBox(height: 10), below!],
        ],
      ),
    );
  }
}

/// A bool setting.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          title,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
        subtitle: Text(
          description,
          style: TextStyle(fontSize: 13, color: t.muted),
        ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

/// A setting with a few values: segments for up to three, a menu for more.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.title,
    this.description,
    required this.value,
    required this.labels,
    required this.onChanged,
  });

  final String title;
  final String? description;
  final T value;

  /// The values in display order with their labels.
  final Map<T, String> labels;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    if (labels.length <= 3) {
      return SettingRow(
        title: title,
        description: description,
        below: SegmentedButton<T>(
          showSelectedIcon: false,
          segments: [
            for (final e in labels.entries)
              ButtonSegment(value: e.key, label: Text(e.value)),
          ],
          selected: {value},
          onSelectionChanged: change == null ? null : (s) => change(s.first),
        ),
      );
    }
    return SettingRow(
      title: title,
      description: description,
      control: DropdownButton<T>(
        value: value,
        onChanged: change == null ? null : (v) => v == null ? null : change(v),
        items: [
          for (final e in labels.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
      ),
    );
  }
}

/// A number setting in a range, changed with a slider. The value is saved
/// when the slider is released.
class SliderRow extends StatefulWidget {
  const SliderRow({
    super.key,
    required this.title,
    this.description,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.format,
    required this.onChanged,
  });

  final String title;
  final String? description;
  final double value;
  final double min;
  final double max;
  final int? divisions;

  /// The text shown for a value.
  final String Function(double) format;
  final ValueChanged<double>? onChanged;

  @override
  State<SliderRow> createState() => _SliderRowState();
}

class _SliderRowState extends State<SliderRow> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final shown = _dragging ?? widget.value;
    return SettingRow(
      title: widget.title,
      description: widget.description,
      control: Text(
        widget.format(shown),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      below: Slider(
        value: shown.clamp(widget.min, widget.max),
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        onChanged: widget.onChanged == null
            ? null
            : (v) => setState(() => _dragging = v),
        onChangeEnd: (v) {
          setState(() => _dragging = null);
          widget.onChanged?.call(v);
        },
      ),
    );
  }
}
