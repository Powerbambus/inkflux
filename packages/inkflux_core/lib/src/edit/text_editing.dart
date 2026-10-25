// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Changing the content and the character styles of a text object (spec
/// Section 8.3.1). Positions are Unicode code points, as in the file.
library;

import '../elements.dart';

/// The longest content a text object may have (Section 8.3).
const maxTextLength = 1048576;

/// The most spans a text object may have (Section 8.3.1).
const maxTextSpans = 65535;

/// A change of style for a range or for a whole text. Null fields change
/// nothing.
final class TextStylePatch {
  const TextStylePatch({
    this.bold,
    this.italic,
    this.underline,
    this.strikethrough,
    this.color,
    this.fontSize,
    this.font,
  });

  final bool? bold;
  final bool? italic;
  final bool? underline;
  final bool? strikethrough;
  final InkColor? color;
  final int? fontSize;
  final FontRequest? font;
}

bool _sameOverride(TextStyleOverride a, TextStyleOverride b) =>
    a.bold == b.bold &&
    a.italic == b.italic &&
    a.underline == b.underline &&
    a.strikethrough == b.strikethrough &&
    a.color == b.color &&
    a.fontSize == b.fontSize &&
    a.font == b.font;

bool _isEmpty(TextStyleOverride o) =>
    o.bold == null &&
    o.italic == null &&
    o.underline == null &&
    o.strikethrough == null &&
    o.color == null &&
    o.fontSize == null &&
    o.font == null;

/// [o] without the entries that say what the default already says.
TextStyleOverride _trimmed(TextStyleOverride o, TextElement t) =>
    TextStyleOverride(
      bold: o.bold == t.bold ? null : o.bold,
      italic: o.italic == t.italic ? null : o.italic,
      underline: o.underline == false ? null : o.underline,
      strikethrough: o.strikethrough == false ? null : o.strikethrough,
      color: o.color == t.color ? null : o.color,
      fontSize: o.fontSize == t.fontSize ? null : o.fontSize,
      font: o.font == t.font ? null : o.font,
    );

TextStyleOverride _merged(TextStyleOverride base, TextStylePatch p) =>
    TextStyleOverride(
      bold: p.bold ?? base.bold,
      italic: p.italic ?? base.italic,
      underline: p.underline ?? base.underline,
      strikethrough: p.strikethrough ?? base.strikethrough,
      color: p.color ?? base.color,
      fontSize: p.fontSize ?? base.fontSize,
      font: p.font ?? base.font,
    );

/// Sorted, non-overlapping spans with no empty or equal neighbours; the
/// form the file needs (Section 8.3.1).
List<TextSpanRange> _normalized(
  List<TextSpanRange> spans,
  TextElement t,
  int length,
) {
  final out = <TextSpanRange>[];
  for (final s in [...spans]..sort((a, b) => a.start.compareTo(b.start))) {
    final start = s.start.clamp(0, length);
    final end = s.end.clamp(0, length);
    final style = _trimmed(s.style, t);
    if (end <= start || _isEmpty(style)) continue;
    if (out.isNotEmpty &&
        out.last.end == start &&
        _sameOverride(out.last.style, style)) {
      out[out.length - 1] = TextSpanRange(out.last.start, end, style);
    } else {
      out.add(TextSpanRange(start, end, style));
    }
  }
  return out;
}

/// The spans of [oldContent] carried over to [newContent]: the first and last
/// characters that did not change keep their styles (moved if the length
/// changed), what was typed over gets the default style, and a span that
/// reached into the changed part is cut there.
List<TextSpanRange> adjustSpans(
  String oldContent,
  String newContent,
  List<TextSpanRange> spans,
) {
  if (spans.isEmpty) return const [];
  final a = oldContent.runes.toList();
  final b = newContent.runes.toList();
  var prefix = 0;
  while (prefix < a.length && prefix < b.length && a[prefix] == b[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < a.length - prefix &&
      suffix < b.length - prefix &&
      a[a.length - 1 - suffix] == b[b.length - 1 - suffix]) {
    suffix++;
  }
  final oldEnd = a.length - suffix;
  final delta = b.length - a.length;
  final out = <TextSpanRange>[];
  for (final s in spans) {
    // The part before the change.
    if (s.start < prefix) {
      out.add(TextSpanRange(s.start, s.end < prefix ? s.end : prefix, s.style));
    }
    // The part after the change, moved.
    if (s.end > oldEnd) {
      final start = s.start > oldEnd ? s.start : oldEnd;
      out.add(TextSpanRange(start + delta, s.end + delta, s.style));
    }
  }
  return out;
}

/// [t] with the new [content]; the spans follow (see [adjustSpans]).
TextElement withContent(TextElement t, String content) => t.copyWith(
  content: content,
  spans: adjustSpans(t.content, content, t.spans),
);

/// The style the character at [index] has, as overrides over the default.
TextStyleOverride _overrideAt(TextElement t, int index) {
  for (final s in t.spans) {
    if (s.start <= index && index < s.end) return s.style;
  }
  return const TextStyleOverride();
}

/// Whether every character in [start]..[end] has the property [test] says
/// (for the toggle buttons). False for an empty range.
bool rangeAll(
  TextElement t,
  int start,
  int end,
  bool Function(TextStyleOverride style, TextElement defaults) test,
) {
  if (end <= start) return false;
  for (var i = start; i < end; i++) {
    if (!test(_overrideAt(t, i), t)) return false;
  }
  return true;
}

/// [t] with [patch] applied to the characters [start] to [end].
TextElement styleRange(
  TextElement t,
  int start,
  int end,
  TextStylePatch patch,
) {
  final length = t.length;
  start = start.clamp(0, length);
  end = end.clamp(0, length);
  if (end <= start) return t;
  final cuts = <int>{0, length, start, end};
  for (final s in t.spans) {
    cuts
      ..add(s.start.clamp(0, length))
      ..add(s.end.clamp(0, length));
  }
  final sorted = cuts.toList()..sort();
  final pieces = <TextSpanRange>[];
  for (var i = 0; i < sorted.length - 1; i++) {
    final a = sorted[i];
    final b = sorted[i + 1];
    var style = const TextStyleOverride();
    for (final s in t.spans) {
      if (s.start <= a && b <= s.end) {
        style = s.style;
        break;
      }
    }
    if (a >= start && b <= end) style = _merged(style, patch);
    pieces.add(TextSpanRange(a, b, style));
  }
  return t.copyWith(spans: _normalized(pieces, t, length));
}

/// [t] with [patch] as the style of all of its characters: the defaults
/// change and the spans lose what they said about those properties.
/// Underline and strike-through have no default and become one span over the
/// whole content.
TextElement styleAll(TextElement t, TextStylePatch patch) {
  final spans = [
    for (final s in t.spans)
      TextSpanRange(
        s.start,
        s.end,
        TextStyleOverride(
          bold: patch.bold != null ? null : s.style.bold,
          italic: patch.italic != null ? null : s.style.italic,
          underline: s.style.underline,
          strikethrough: s.style.strikethrough,
          color: patch.color != null ? null : s.style.color,
          fontSize: patch.fontSize != null ? null : s.style.fontSize,
          font: patch.font != null ? null : s.style.font,
        ),
      ),
  ];
  final base = t.copyWith(
    bold: patch.bold,
    italic: patch.italic,
    color: patch.color,
    fontSize: patch.fontSize,
    font: patch.font,
    spans: const [],
  );
  var changed = base.copyWith(spans: _normalized(spans, base, t.length));
  if (patch.underline != null || patch.strikethrough != null) {
    changed = styleRange(
      changed,
      0,
      changed.length,
      TextStylePatch(
        underline: patch.underline,
        strikethrough: patch.strikethrough,
      ),
    );
  }
  return changed;
}

/// The text box of [t] must keep its spans valid for the new length: cut
/// them to [length] (used after a content change by other means).
List<TextSpanRange> spansWithin(TextElement t, int length) =>
    _normalized(t.spans, t, length);
