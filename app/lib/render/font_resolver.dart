// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:inkflux_core/inkflux_core.dart';

/// Style list for a requested font: the family, then the generic family as
/// fallback (spec Section 8.4).
List<String> fallbackFamilies(FontRequest f) => [f.generic.cssName];

/// Finds out whether a requested font family is replaced as a whole
/// (spec Section 8.4.2).
///
// SPEC-AMBIGUITY: the Flutter text API does not say which font it chose. A
// family counts as available if text set in it measures differently from text
// set in a family that cannot exist. A family whose metrics equal those of the
// platform default is therefore reported as substituted, which can be a false
// alarm but never a silent substitution.
class FontResolver {
  static const _missing = '__inkflux_no_such_font__';
  static const _probes = ['Hamburgefonstiv 0123 mmmm', 'iiii WWWW ,.;: gjpqy'];

  final _cache = <String, bool>{};

  List<double> _measure(String family) => [
    for (final text in _probes)
      () {
        final builder = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 100))
          ..pushStyle(ui.TextStyle(fontFamily: family, fontSize: 100))
          ..addText(text);
        final p = builder.build()
          ..layout(const ui.ParagraphConstraints(width: double.infinity));
        final w = p.longestLine;
        p.dispose();
        return w;
      }(),
  ];

  late final List<double> _default = _measure(_missing);

  /// True if [font] is replaced by the platform's font for its generic family.
  bool isSubstituted(FontRequest font) {
    final name = font.family.trim();
    if (name.isEmpty) return true;
    // Asking for the generic family itself is not a substitution.
    if (GenericFamily.values.any((g) => g.cssName == name.toLowerCase())) {
      return false;
    }
    return _cache.putIfAbsent(name, () {
      final m = _measure(name);
      for (var i = 0; i < m.length; i++) {
        if ((m[i] - _default[i]).abs() > 1e-6) return false;
      }
      return true;
    });
  }

  /// One notice per substituted family used by any text of [doc].
  List<FontSubstitutionNotice> substitutionNotices(Document doc) {
    final seen = <String>{};
    final notices = <FontSubstitutionNotice>[];
    void check(FontRequest f, String pageId) {
      if (seen.contains(f.family) || !isSubstituted(f)) return;
      seen.add(f.family);
      notices.add(
        FontSubstitutionNotice(
          requested: f.family,
          used: f.generic.cssName,
          pageId: pageId,
        ),
      );
    }

    for (final page in doc.pages) {
      final content = page.content;
      if (content == null) continue;
      for (final layer in content.layers) {
        for (final t in layer.texts) {
          check(t.font, page.id);
          for (final s in t.spans) {
            if (s.style.font != null) check(s.style.font!, page.id);
          }
        }
      }
    }
    return notices;
  }
}
