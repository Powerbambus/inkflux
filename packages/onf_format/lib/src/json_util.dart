// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Strict JSON handling for ONF (spec Sections 2.3.5 and 12.6).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'issues.dart';

const _maxDepth = 32;
const _maxString = 65535;
const _maxContent = 1048576;
const _maxSafeInt = 9007199254740991;

/// Decodes and structurally checks a JSON file of an ONF archive.
///
/// [section] is used for violations that are not specific to a rule (Section
/// 12.3.1 scopes). Throws [PageFormatException] on any malformed condition.
Object? decodeJsonFile(Uint8List bytes, {bool isPageMeta = false}) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    throw PageFormatException(
      '2.3.5',
      'JSON file begins with a byte order mark',
    );
  }
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    throw PageFormatException('2.3.5', 'JSON file is not valid UTF-8');
  }
  final Object? value;
  try {
    // SPEC-AMBIGUITY: Section 2.3.5 does not mention duplicate object keys;
    // the last occurrence wins, as in dart:convert.
    value = jsonDecode(text);
  } on FormatException catch (e) {
    throw PageFormatException('2.3.5', 'invalid JSON: ${e.message}');
  }
  _walk(value, 1, const [], isPageMeta);
  return value;
}

void _walk(Object? v, int depth, List<String> path, bool isPageMeta) {
  if (depth > _maxDepth) {
    throw PageFormatException('12.6', 'JSON nesting deeper than $_maxDepth');
  }
  if (v is String) {
    final isContent =
        isPageMeta &&
        path.length == 3 &&
        path[0] == 'text_objects' &&
        path[1] == '[]' &&
        path[2] == 'content';
    checkJsonString(v, isContent ? _maxContent : _maxString);
  } else if (v is List) {
    final child = [...path, '[]'];
    for (final e in v) {
      _walk(e, depth + 1, child, isPageMeta);
    }
  } else if (v is Map) {
    for (final e in v.entries) {
      checkJsonString(e.key as String, _maxString);
      _walk(e.value, depth + 1, [...path, e.key as String], isPageMeta);
    }
  }
}

/// Checks one JSON string value: no unpaired surrogates, length limit.
void checkJsonString(String s, int maxCodePoints) {
  final units = s.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final u = units[i];
    if (u >= 0xD800 && u <= 0xDBFF) {
      if (i + 1 < units.length &&
          units[i + 1] >= 0xDC00 &&
          units[i + 1] <= 0xDFFF) {
        i++;
        continue;
      }
      throw PageFormatException('2.3.5', 'unpaired surrogate in JSON string');
    }
    if (u >= 0xDC00 && u <= 0xDFFF) {
      throw PageFormatException('2.3.5', 'unpaired surrogate in JSON string');
    }
  }
  if (s.runes.length > maxCodePoints) {
    throw PageFormatException(
      '12.6',
      'JSON string longer than $maxCodePoints code points',
    );
  }
}

/// Typed access to a JSON object that reports violations as malformed.
class JsonObj {
  JsonObj(this.map, this.context);

  final Map<String, Object?> map;

  /// Human-readable location, for example `meta.json background`.
  final String context;

  static JsonObj of(Object? v, String context) {
    if (v is! Map<String, Object?>) {
      throw PageFormatException('2.3.5', '$context is not a JSON object');
    }
    return JsonObj(v, context);
  }

  Never _bad(String section, String key, String what) =>
      throw PageFormatException(section, '$context: "$key" $what');

  bool has(String key) => map.containsKey(key);

  int reqInt(String key, {int? min, int? max, String section = '2.3.5'}) {
    if (!map.containsKey(key)) _bad(section, key, 'is missing');
    return _int(key, map[key], min, max, section);
  }

  int? optInt(String key, {int? min, int? max, String section = '2.3.5'}) {
    if (!map.containsKey(key)) return null;
    return _int(key, map[key], min, max, section);
  }

  int _int(String key, Object? v, int? min, int? max, String section) {
    if (v is! int) _bad(section, key, 'is not an integer');
    if (v > _maxSafeInt || v < -_maxSafeInt) {
      _bad('2.3.5', key, 'is outside the safe JSON integer range');
    }
    if ((min != null && v < min) || (max != null && v > max)) {
      _bad(section, key, 'is out of range: $v');
    }
    return v;
  }

  String reqString(String key, {String section = '2.3.5'}) {
    if (!map.containsKey(key)) _bad(section, key, 'is missing');
    return _string(key, map[key], section);
  }

  String? optString(String key, {String section = '2.3.5'}) {
    if (!map.containsKey(key)) return null;
    return _string(key, map[key], section);
  }

  String _string(String key, Object? v, String section) {
    if (v is! String) _bad(section, key, 'is not a string');
    return v;
  }

  bool reqBool(String key, {String section = '2.3.5'}) {
    if (!map.containsKey(key)) _bad(section, key, 'is missing');
    final v = map[key];
    if (v is! bool) _bad(section, key, 'is not a boolean');
    return v;
  }

  bool? optBool(String key, {String section = '2.3.5'}) {
    if (!map.containsKey(key)) return null;
    final v = map[key];
    if (v is! bool) _bad(section, key, 'is not a boolean');
    return v;
  }

  List<Object?> reqList(String key, {String section = '2.3.5'}) {
    if (!map.containsKey(key)) _bad(section, key, 'is missing');
    final v = map[key];
    if (v is! List<Object?>) _bad(section, key, 'is not an array');
    return v;
  }

  List<Object?>? optList(String key, {String section = '2.3.5'}) {
    if (!map.containsKey(key)) return null;
    return reqList(key, section: section);
  }

  JsonObj reqObj(String key, {String section = '2.3.5'}) {
    if (!map.containsKey(key)) _bad(section, key, 'is missing');
    final v = map[key];
    if (v is! Map<String, Object?>) _bad(section, key, 'is not an object');
    return JsonObj(v, '$context $key');
  }
}
