// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import '../theme/ink_tokens.dart';

/// Width from which the library uses the sidebar layout (tablet, desktop).
const wideLayoutBreakpoint = 840.0;

/// The small upper-case heading of the design (12 px, 600, letter-spaced).
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.72,
      color: context.ink.muted,
    ),
  );
}

/// A bordered surface with rounded corners.
class InkCard extends StatelessWidget {
  const InkCard({
    super.key,
    required this.child,
    this.radius = 14,
    this.padding,
    this.color,
    this.borderColor,
    this.borderWidth = 1,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? t.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? t.border, width: borderWidth),
      ),
      child: child,
    );
  }
}

/// The folder icon in its tinted square.
class FolderIcon extends StatelessWidget {
  const FolderIcon({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.tint(0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.folder_outlined, size: size / 2, color: t.accent),
    );
  }
}

/// A segmented control with the look of the design.
class InkSegmented<T> extends StatelessWidget {
  const InkSegmented({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.semanticLabel,
  });

  final T value;
  final List<(T value, String label)> options;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Semantics(
      label: semanticLabel,
      container: true,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: t.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            for (final (v, label) in options)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: v == value,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(v),
                    child: Container(
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: v == value ? t.surface : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: v == value
                            ? [
                                BoxShadow(
                                  color: t.text.withValues(alpha: 0.10),
                                  blurRadius: 2,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: v == value
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: v == value ? t.text : t.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A modal dialog shell with the title row and close button of the design.
class InkDialog extends StatelessWidget {
  const InkDialog({
    super.key,
    required this.title,
    required this.sections,
    this.actions = const [],
    this.maxWidth = 640,
  });

  final String title;

  /// The content between the title and the buttons.
  final List<Widget> sections;
  final List<Widget> actions;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    final l10n = AppLocalizations.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.22,
                        color: t.text,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                    color: t.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              ...sections,
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      actions[i],
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Today", "Yesterday", a weekday for the last days, else the date.
String formatWhen(
  AppLocalizations l10n,
  Locale locale,
  DateTime when,
  DateTime now,
) {
  final w = when.toLocal();
  final n = now.toLocal();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(w.year, w.month, w.day);
  final days = today.difference(day).inDays;
  if (days == 0) return l10n.dateToday;
  if (days == 1) return l10n.dateYesterday;
  final tag = locale.toLanguageTag();
  if (days > 1 && days < 7) return DateFormat.E(tag).format(w);
  return DateFormat.yMMMd(tag).format(w);
}

/// "6 notes" or "9 notes · 3 PDFs".
String countsText(AppLocalizations l10n, FolderCounts c) {
  final notes = l10n.notesCount(c.notes);
  return c.pdfs == 0 ? notes : l10n.notesAndPdfs(notes, l10n.pdfsCount(c.pdfs));
}

/// A file size as "412 MB".
String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return i == 0
      ? '$bytes B'
      : '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${units[i]}';
}
