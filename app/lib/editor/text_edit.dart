// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../render/font_resolver.dart';
import '../theme/ink_tokens.dart';
import '../ui/ink_icon.dart';

/// The line height of text objects is 120% of the font size (Section 8.6.1).
const textLineHeight = 1.2;

/// The position in code points of the UTF-16 offset [offset] of [text].
int codePointIndex(String text, int offset) {
  final end = offset.clamp(0, text.length);
  var count = 0;
  var i = 0;
  while (i < end) {
    final unit = text.codeUnitAt(i);
    // A high surrogate and the low one after it are one code point.
    i += (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length) ? 2 : 1;
    count++;
  }
  return count;
}

/// The UTF-16 offset of the code point [index] of [text].
int utf16Offset(String text, int index) {
  var i = 0;
  var count = 0;
  while (i < text.length && count < index) {
    final unit = text.codeUnitAt(i);
    i += (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length) ? 2 : 1;
    count++;
  }
  return i;
}

TextStyle _style(
  FontRequest font,
  int size,
  InkColor color,
  bool bold,
  bool italic, {
  bool underline = false,
  bool strikethrough = false,
}) => TextStyle(
  color: Color(color.argb),
  fontSize: size.toDouble(),
  fontFamily: font.family,
  fontFamilyFallback: fallbackFamilies(font),
  fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
  fontStyle: italic ? FontStyle.italic : FontStyle.normal,
  height: textLineHeight,
  leadingDistribution: TextLeadingDistribution.even,
  decoration: TextDecoration.combine([
    if (underline) TextDecoration.underline,
    if (strikethrough) TextDecoration.lineThrough,
  ]),
  decorationColor: Color(color.argb),
);

/// The default style of [t], for the field that edits it.
TextStyle defaultTextStyle(TextElement t) =>
    _style(t.font, t.fontSize, t.color, t.bold, t.italic);

/// A text controller that shows the character styles of a text object while
/// it is edited, with the same fonts and line height as the painted page.
class SpanTextController extends TextEditingController {
  SpanTextController({required TextElement element})
    : _element = element,
      super(text: element.content);

  TextElement _element;

  /// The text object as it is now; its spans style the characters.
  TextElement get element => _element;
  set element(TextElement t) {
    _element = t;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final t = _element;
    final base = defaultTextStyle(t);
    // Until the element has caught up with a keystroke, the default style
    // is used for all of it.
    if (t.content != text || t.spans.isEmpty) {
      return TextSpan(style: base, text: text);
    }
    final runes = text.runes.toList();
    final cuts = <int>{0, runes.length};
    for (final s in t.spans) {
      cuts
        ..add(s.start.clamp(0, runes.length))
        ..add(s.end.clamp(0, runes.length));
    }
    final sorted = cuts.toList()..sort();
    final children = <TextSpan>[];
    for (var i = 0; i < sorted.length - 1; i++) {
      final a = sorted[i];
      final b = sorted[i + 1];
      TextStyleOverride? o;
      for (final s in t.spans) {
        if (s.start <= a && b <= s.end) {
          o = s.style;
          break;
        }
      }
      children.add(
        TextSpan(
          text: String.fromCharCodes(runes.sublist(a, b)),
          style: _style(
            o?.font ?? t.font,
            o?.fontSize ?? t.fontSize,
            o?.color ?? t.color,
            o?.bold ?? t.bold,
            o?.italic ?? t.italic,
            underline: o?.underline ?? false,
            strikethrough: o?.strikethrough ?? false,
          ),
        ),
      );
    }
    return TextSpan(style: base, children: children);
  }
}

/// The field that edits a text object in place: it sits where the box is on
/// the page and is scaled with the page, so that the text looks as it will.
class TextEditBox extends StatelessWidget {
  const TextEditBox({
    super.key,
    required this.element,
    required this.controller,
    required this.focusNode,
    required this.origin,
    required this.scale,
    required this.onChanged,
    required this.tapGroup,
    required this.onTapOutside,
  });

  /// The group of widgets that belong to the edit (this field, the bar and
  /// the toolbar): a tap outside of all of them ends the edit.
  final Object tapGroup;
  final VoidCallback onTapOutside;

  final TextElement element;
  final SpanTextController controller;
  final FocusNode focusNode;

  /// The top left corner of the box on the screen.
  final Offset origin;

  /// Screen pixels per coord unit.
  final double scale;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Positioned(
      left: origin.dx,
      top: origin.dy,
      child: TapRegion(
        groupId: tapGroup,
        onTapOutside: (_) => onTapOutside(),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: element.width.toDouble(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: t.accent, width: 1.5 / scale),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: element.height.toDouble(),
                ),
                child: TextField(
                  key: const Key('text-field'),
                  controller: controller,
                  focusNode: focusNode,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  style: defaultTextStyle(element),
                  cursorColor: t.accent,
                  cursorWidth: 2 / scale,
                  strutStyle: StrutStyle(
                    fontSize: element.fontSize.toDouble(),
                    height: textLineHeight,
                    leadingDistribution: TextLeadingDistribution.even,
                  ),
                  decoration: const InputDecoration.collapsed(hintText: null),
                  scrollPhysics: const NeverScrollableScrollPhysics(),
                  onChanged: onChanged,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the bar above a text that is being edited shows and does.
class TextEditBar extends StatelessWidget {
  const TextEditBar({
    super.key,
    required this.tapGroup,
    required this.bold,
    required this.italic,
    required this.underline,
    required this.strikethrough,
    required this.family,
    required this.onBold,
    required this.onItalic,
    required this.onUnderline,
    required this.onStrikethrough,
    required this.onFamily,
    required this.onDelete,
    required this.onDone,
    required this.labels,
  });

  final Object tapGroup;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;
  final GenericFamily family;
  final VoidCallback onBold;
  final VoidCallback onItalic;
  final VoidCallback onUnderline;
  final VoidCallback onStrikethrough;
  final VoidCallback onFamily;
  final VoidCallback onDelete;
  final VoidCallback onDone;
  final TextEditLabels labels;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    Widget letter(
      String key,
      String tooltip,
      String glyph,
      bool active,
      VoidCallback onTap, {
      TextStyle? style,
    }) => Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: active,
        label: tooltip,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: 40,
          child: Material(
            color: active ? t.accent : Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key(key),
              onTap: onTap,
              child: Center(
                child: Text(
                  glyph,
                  style: (style ?? const TextStyle()).copyWith(
                    fontSize: 17,
                    color: active ? t.onAccent : t.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return TapRegion(
      groupId: tapGroup,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width - 16,
        ),
        child: Material(
          key: const Key('text-bar'),
          color: t.surface,
          elevation: 4,
          shape: StadiumBorder(side: BorderSide(color: t.border)),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  letter(
                    'text-bold',
                    labels.bold,
                    'B',
                    bold,
                    onBold,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  letter(
                    'text-italic',
                    labels.italic,
                    'I',
                    italic,
                    onItalic,
                    style: const TextStyle(fontStyle: FontStyle.italic),
                  ),
                  letter(
                    'text-underline',
                    labels.underline,
                    'U',
                    underline,
                    onUnderline,
                    style: const TextStyle(
                      decoration: TextDecoration.underline,
                    ),
                  ),
                  letter(
                    'text-strike',
                    labels.strikethrough,
                    'S',
                    strikethrough,
                    onStrikethrough,
                    style: const TextStyle(
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                  letter(
                    'text-family',
                    labels.family(family),
                    'Aa',
                    false,
                    onFamily,
                    style: TextStyle(
                      fontFamily: family.cssName,
                      fontFamilyFallback: [family.cssName],
                    ),
                  ),
                  IconButton(
                    key: const Key('text-delete'),
                    tooltip: labels.delete,
                    onPressed: onDelete,
                    icon: InkIcon(InkIcons.trash, color: t.danger),
                  ),
                  IconButton(
                    key: const Key('text-done'),
                    tooltip: labels.done,
                    onPressed: onDone,
                    icon: InkIcon(InkIcons.check, color: t.accent),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The words of [TextEditBar].
class TextEditLabels {
  const TextEditLabels({
    required this.bold,
    required this.italic,
    required this.underline,
    required this.strikethrough,
    required this.family,
    required this.delete,
    required this.done,
  });

  final String bold;
  final String italic;
  final String underline;
  final String strikethrough;

  /// The tooltip of the font button, with the family it would switch to.
  final String Function(GenericFamily current) family;
  final String delete;
  final String done;
}
